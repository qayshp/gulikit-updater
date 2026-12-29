# Contributing to GuliKit Updater

Start with [current work and priorities](docs/maintainer-handoff.md).
These rules apply to people and automation. No chat history, specific editor,
AI service, private machine, Apple account or controller is needed to review
the repository. Compiling the app and package **does** require a Mac.

## Establish a baseline

Use Git and a Mac running macOS 27 with full Xcode and the macOS 27 SDK
selected. [Package.swift](Package.swift) uses Swift tools 6.2 and Apple
frameworks. The recorded environment was arm64; don't assume another
architecture was tested. First resolution may need HTTPS access to
[ZIPFoundation 0.9.20](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.20).
Keep [SwiftPM](Package.resolved) and [Xcode](GuliKitUpdater.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved)
pins consistent. No signing, GUI, vendor site or controller is needed here.

Run from the repository root. Stop at the first unexpected error:

```sh
git status --short --branch
git log -1 --oneline
xcodebuild -version
swift --version
swift build
swift test
swift run gulikit releases --json
```

Expect zero failed tests; **read the skipped lines** as well as totals.
Expect 11 bundled entries at the [recorded checkpoint](docs/maintainer-handoff.md),
not current release claims. `gulikit` is the CLI; the similarly named
SwiftPM GUI executable isn't the signed app. If you have only Linux or
Windows, review source, docs and saved evidence; don't claim an app build.
The [ES snapshot guide](docs/es-updater-snapshot-request.md) is an optional
device-owner workflow, not a prerequisite.

## Choose a check

For a focused test use `swift test --filter FirmwareCatalogTests` or
substitute the suite/target below. Match tests to the change; a build
alone is not a UI or hardware test.

| Area | Start here | Minimum relevant evidence |
| --- | --- | --- |
| Version lookup | [FirmwareCatalog](Sources/FirmwareCatalog) · [catalog guide](docs/firmware-version-checking.md) | `FirmwareCatalogTests`; verify model **and component**, stale/partial results, no new install eligibility. |
| File import or mirror | [FirmwareDownload](Sources/FirmwareDownload) | `FirmwareDownloadTests`; positive and negative inputs, pin and rejection behavior. |
| Profile, state, images | [NS58Core](Sources/NS58Core) · [CLI](Sources/GuliKitCLI/main.swift) | `NS58CoreTests`; include refusal, stale attachment and no-retry cases. |
| USB or lifecycle | [App](Sources/GuliKitUpdater/App.swift) · [USBTransport](Sources/USBTransport/USBTransport.m) | `USBTransportTests` and `AccessoryReproCoreTests` cover response/reset policy and control state. Report real I/O separately. |
| FatFs planner | [FatFs guide](docs/fatfs-copy-prototype.md) | `FatImageLabTests` for RAM operations, parity and failure paths; separate capture replay for successful full preparation. |
| App presentation | [App sources](Sources/GuliKitUpdater) | Compile the native target. Verify intended controls in the actual GUI when authorized; note any untested flows. |
| Archived hybrid | [Isolated reproduction](research/README.md#reproduce-the-hybrid-without-changing-your-checkout) | Seven mock tests at the pinned revision. A zero-test filter on ordinary main does not count. |
| Saved snapshots and research data | [Offline tools](research/README.md#saved-volume-prefixes) | Python 3.9+ on macOS/Linux: `python3 -B -m unittest discover -s research` and `python3 -B research/check_inventory.py`. No device or private files needed. |

### Saved files and optional checks

Use regular files, not symlinks, device nodes or an updater volume.
Replace the example paths. `inspect-image` needs a contiguous prefix from
sector zero including the root (28,672 bytes); `plan` needs at least 94,208
bytes and a strict baseline. The CLI uses the **original** planner
and prints proposed writes, never sends them.

```sh
.build/debug/gulikit verify /path/to/NS58_Elves2_V3.7.zip
.build/debug/gulikit inspect-image --image /path/to/saved.img
.build/debug/gulikit plan --image /path/to/baseline.img --firmware /path/to/NS58_Elves2_V3.7.bin
```

Seven tests depend on optional private inputs. Supply only variables for
files you actually have (an empty string isn't "missing"):

```sh
NS58_TEST_FIRMWARE=/path/to/NS58_Elves2_V3.7.bin \
NS58_TEST_ARCHIVE=/path/to/NS58_Elves2_V3.7.zip \
NS58_TEST_LINUX_ROOT=/path/to/linux-root-final.bin swift test
```

- Obtain the matching **NS58** ZIP and extracted BIN from the
  [official page](https://www.gulikit.com/newsinfo/1071651.html) through
  normal browser verification. Four tests need the BIN. Two use the ZIP:
  one enforces the archive digest, the other verifies the imported BIN.
  For both to pass use the original ZIP. Check the [pins](README.md#firmware-sources)
  with `shasum -a 256`; a repack may pass `verify` without being the original ZIP.
- The seventh needs the BIN **and** the private July 26 Linux final LBA 3
  (4,096 bytes, SHA-256
  `503ca28ff5b1c2799abdb8fcee50d53fc8b0b505306dd68b563099be50fb92fd`).
  This checks the original planner; it doesn't replay USB.
- For private inputs ask the maintainer through an agreed private channel
  for the minimum approved fixture by name and digest, or ask them to run
  the check and return a redacted result. Raw traces contain firmware and
  may identify devices. If unavailable, report the gap. Don't publish or
  re-create them through another install. Historical BINs, packet captures,
  logs, provisioning profiles and signing keys are not checkout dependencies.

## Native builds and permissions

For a compile-only Xcode check use `scripts/build-app.sh --unsigned`
with a **fresh** `GULIKIT_DERIVED_DATA` path outside synced folders. For
example, in a shell where the build variable isn't already in use:

```sh
GULIKIT_DERIVED_DATA="$(mktemp -d)" scripts/build-app.sh --unsigned
```

For an authorized signed build, open `GuliKitUpdater.xcodeproj`, use the
shared **NativeUpdater** scheme and the **GuliKitUpdater** target. In Xcode
Settings → Accounts and Signing & Capabilities, use an authorized team,
registered development Mac, certificate and profile for the app ID with
[Claim USB Accessory](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.accessory-access.usb).
Don't commit a personal team or change the project's identity to make it build.
An authorized independent fork needs its own identity and provisioning;
that is not an equivalent test of the distributed build.

The [build helper](scripts/build-app.sh) prints the Debug app path. Without
`--unsigned` it requests provisioning updates; `DEVELOPMENT_TEAM` overrides
the team, **not** the bundle ID. Never replace a running app. Don't launch
as part of offline validation: launch starts a listener and metadata checks.
Use the [signed-app preflight](docs/usb-inspection-plan.md#before-attaching-anything)
for the actual beta. Archive, export, upload, tester changes and publication
are separate, explicitly authorized operations.

## Safety and definition of done

- Agree on the exact device, operation and stop condition with its owner
  before any hardware test. Assignment, claim, reset and install are
  different actions. Never retry automatically, weaken
  [identity checks](docs/model-identification.md), or treat a new catalog
  entry as write support. Preserve the [transport constraints](docs/controller-update-methods.md).
- Keep sensitive inputs and outputs outside the checkout; ignore patterns
  are incomplete. Review staged paths and diffs. Publish only redacted
  results. The [base ES report](docs/es-updater-snapshot-request.md) permits
  a specific optional verified 64 KiB prefix, not general disk or log uploads.
- Keep changes scoped. Include relevant tests and documentation in the
  same change or PR. State tested revision/environment, skipped checks,
  limitations and remaining decision. Update usage in the README, methods
  and reasons in the relevant guide, and significant changes to state or
  direction in the [handoff](docs/maintainer-handoff.md). Link the issue or
  PR if one exists. Don't duplicate a task tracker.
- For hardware results use the [run record](docs/usb-inspection-plan.md#run-record).
  Preserve the first failure, dated negative results and evidence limits;
  link a superseding record. Check changed links/anchors in the target
  branch, example commands where safe, and `git diff --check` before review.

## Milestone review

Based on the [portable handoff standard](https://gist.github.com/qayshp/0238dd40b2e951c3fa985c6e8af80c61/93c3e27cf8ace05f9883520d63aca439ef65f54a).
These steps stand alone; the gist and any particular coding tool are optional.

Periodically, or when changing the default branch, distribution channel
or write profile, compare the handoff to Git refs, issue/PR/release state,
source, tests and signed artifacts. Verify the public baseline without
private inputs. Recheck relevant references, report anything inaccessible
and summarize private findings without publishing evidence files. Have
someone starting from README alone identify the next test, its prerequisites
and stop condition. Fix gaps and leave one dated continuation point.

- Inventory worktrees, stashes, untracked and ignored project files and
  adjacent experiments. Distinguish commits reachable in history from code
  actually built. Keep private files local and link a safe substitute.
- Compare source, installed bundle and distribution records separately.
  Record the date, revision, environment and whether each check was run,
  reviewed only or blocked. Include schedules and release triggers if added.
- Check public author/committer metadata, artifacts, issue attachments,
  external integrations and logs. Respect deliberate public attribution;
  flag unexpected exposure privately. Don't rewrite history or change access
  without explicit approval.
- Ask a fresh reader to reproduce the safe baseline without chat context,
  find unresolved decisions and distinguish completed failures from the
  next useful test. Fix specific gaps. Routine changes need only the
  relevant part of this process.
