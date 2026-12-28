# Read-only USB inspection and matched Release procedure

[Handoff](maintainer-handoff.md) · [TestFlight results](hardware-validation-2026-12-25.md) · [Earlier local builds](hardware-validation-2026-12-05.md)

**[Local comparison completed](hardware-validation-2026-12-25.md#matched-local-release-results).**
The stock build hit the same interface denial as TestFlight build 3.
Only the local variant with the class exception read Pink's 3.7 label.
[Internal TestFlight build 4](hardware-validation-2026-12-25.md#testflight-build-4-on-pink)
later passed with that exception. The procedure below is for read-only
reproduction, not approval for another run or for installation.

## Hybrid interface prototype

**Scope:** `prototype/accessoryaccess-iousblib`, based on `24d22c1`. Investigate
whether the sandbox permits interface access **without** adding
`AppleUSBHostFrameworkInterfaceClient`. This differs from the old CLI (no
AccessoryAccess claim) and the matched Release pair below (IOUSBHost for both
layers). Do not apply the B override here.

- [App](../Sources/GuliKitUpdater/App.swift): retain the model prompt,
  AccessoryAccess claim, device lifetime, serial gate, capacity check, version
  probe, strict baseline and fresh-session rules. Recheck that the original
  controller is still the sole selected NS58 after the claim and before
  publishing results. A second candidate clears the selection.
- [Transport](../Sources/USBTransport/USBTransport.m): use the claimed
  `IOUSBHostDevice` for configuration as before. Look only at direct
  IOService children of that device. Wait for interface 3 publication, then
  use one plug-in query for `IOUSBInterfaceInterface942` and one ordinary
  open. No global lookup, second device open, seize, retry or fallback.
  Follow [Apple’s plug-in example](https://developer.apple.com/library/archive/documentation/DeviceDrivers/Conceptual/USBBook/USBDeviceInterfaces/USBDevInterfaces.html)
  for separate plug-in and interface references.
- Match `33fa:ff02`, configuration 1, interface 3/alternate 0, class
  `08/06/50`, and exactly two 64-byte bulk endpoints, IN `0x82` and OUT `0x02`.
  Use discovered pipe references, not addresses. Only READ CAPACITY
  and READ(10) command wrappers go OUT. The former expects 8 bytes, the
  latter 23 × 4,096 bytes in the app. Require a matching 13-byte success
  status with zero residue after each. Close on transfer or response error.
- No reset or firmware writes, even via the transport API. The SDK’s
  `WritePipeTO` takes size by value, unlike the previous OUT byte-count check.
  Command submission alone is not an acknowledgement. A future writer needs
  a separate decision about transfer assurance and independent validation.
  FatFs, both planners and the main-branch control remain unchanged.

### Offline checkpoint (December 27, 2026)

Arm64 macOS 27.3 (26C62), Xcode 27.3 (27C47), Swift 6.4.4. The tested
revision introduced the hybrid suite; locate it with
`git log --diff-filter=A -- Tests/USBTransportTests/IOUSBLibTransportTests.swift`.
From the root, with pinned packages cached:

```sh
swift build --disable-automatic-resolution
swift test --disable-automatic-resolution --filter IOUSBLibTransportTests
swift test --disable-automatic-resolution
swift run --skip-build gulikit releases --json
```

- Seven [hybrid tests](../Tests/USBTransportTests/IOUSBLibTransportTests.swift)
  inject a [mock plug-in](../Tests/USBTransportTestSupport/USBTransportTestSupport.m)
  just before QueryInterface. They exercise the real query UUID, failed
  opens, endpoint order, profile mismatches, exact wrappers, timeouts at
  all six stages, malformed replies, cleanup, and reset/write refusal.
  No device discovery, real plug-in creation or sandbox decision is simulated.
- 191 tests total, seven skipped without [private inputs](../CONTRIBUTING.md#saved-files-and-optional-checks);
  191 passed with them. Eleven bundled catalog entries. Separate
  [FatFs capture replay](fatfs-copy-prototype.md#ns58-evidence) matched both
  original buffers on both fills; two negative baselines rejected.
- Local Apple Development NativeUpdater Debug and Release 0.1.0 (2) passed
  strict signature checks. Both used [stock entitlements](../Config/GuliKitUpdater.entitlements):
  Claim USB Accessory, standard USB and sandbox present; no temporary
  exception. Binary imports include plug-in creation and IOUSBHostDevice,
  not IOUSBHostInterface or IOUSBHostPipe. No launch, install, controller,
  provisioning change or distribution. The installed beta is separate.

**Next, only with approval:** one fresh, single-NS58 inspection in the
verified local Release. Record handoff, exclusive claim, interface publication,
plug-in/query/open result, endpoint validation, both reads, label, baseline and
whether ownership holds. Stop at first failure or after inspection. No reset,
reinstall, fallback or retry. A pass would establish a development-signed
read path on that Mac, not write safety, TestFlight access or App Review.

## Matched Release comparison

Historical IOUSBHost control and treatment, **not** the hybrid branch.

Use the same source revision, Mac, Apple Development identity and profile,
bundle ID, Release optimization, hardened runtime and instrumentation.
Keep the stock Release target unchanged. Put the products in separate
private folders outside the checkout and synced storage.

| Local arm | Actual signed permissions |
| --- | --- |
| A (control) | [Stock Release](../Config/GuliKitUpdater.entitlements): sandbox, standard USB and Claim USB Accessory; no temporary class exception. |
| B (treatment) | A plus only `com.apple.security.temporary-exception.iokit-user-client-class` with the one-element array `AppleUSBHostFrameworkInterfaceClient`. |

Build the **NativeUpdater** scheme in **Release**, not the Debug helper.
The [Debug entitlement file](../Config/GuliKitUpdater-Debug.entitlements)
currently supplies this single extra key; verify that difference before
using it as a local signing override. Check both final signatures, compare
all signed entitlement keys and values, embedded profiles and executable
code excluding signatures. Record commit, Xcode, actual build number and a
local fingerprint per arm. Do not install over the beta or upload either arm.

With the owner's agreement, test A then B, **one ordinary inspection per
fresh physical attachment**. Same Pink NS58, cable, adapter, port and
handoff. If macOS assigns the app directly as in the Pink observations,
record that separately from a verified Mac-first mount. Pick the same
procedure for both arms in advance. Do not cycle ownership to force a match.
If initial states differ, keep the observations but mark the pair inconclusive.

### Local pair preflight

December 25, 2026 (Mac clock), commit `b199d99`, macOS 27.3 (26C62),
Xcode 27.3 (27C47), arm64. **Both local Release apps are 0.1.0 (2)**,
not TestFlight 2 or 3. This preflight preceded the two physical inspections.

- Strict signature verification passed on both. Same Apple Development leaf
  certificate, designated requirement, hardened runtime, byte-identical
  embedded profile with Claim USB Accessory, and identical resources.
  Disposable copies of the executables compared byte-for-byte equal after
  signature removal. Neither staged app was stripped.
- Eight signed permissions/identity fields matched, including Claim, sandbox,
  standard USB and development `get-task-allow`. B added only the named class
  exception. This isolates the local signing change, not all differences
  between development and TestFlight. All 173 Swift tests passed with
  [private fixtures](../CONTRIBUTING.md#saved-files-and-optional-checks).
- Reproduction with an authorized, already provisioned Mac: from the repo
  root choose a fresh private folder outside synced storage. Let the target
  select development signing. Forcing a workspace-wide signing identity also
  tried to sign ZIPFoundation's resource bundle and failed. No provisioning
  updates, archive or distribution required.

```sh
(
  set -eu
  pair=$(mktemp -d)
  printf 'Temporary build folder: %s\n' "$pair"
  for arm in A B; do
    set --
    if [ "$arm" = B ]; then
      set -- CODE_SIGN_ENTITLEMENTS=Config/GuliKitUpdater-Debug.entitlements
    fi
    xcodebuild -project GuliKitUpdater.xcodeproj -scheme NativeUpdater \
      -configuration Release -destination 'platform=macOS,arch=arm64' \
      -derivedDataPath "$pair/DD" -disableAutomaticPackageResolution \
      -skipPackageUpdates "$@" build
    ditto "$pair/DD/Build/Products/Release/GuliKit Updater.app" \
      "$pair/$arm/GuliKit Updater.app"
    codesign --verify --strict --deep "$pair/$arm/GuliKit Updater.app"
  done
)
```

Use the **A** and **B** copies only; the shared build output changes on
the second invocation. The commands stage and check signatures, not the
full comparison above. Recheck fingerprints and permissions before use.

## Before attaching anything

1. Record the macOS version/build, app version **and build**, signing channel,
   physical unit alias (Pink), build arm (A or B), cable/adapter/port and whether the Mac is
   unlocked. Use a known NS58, not NS59. If checking normal console input,
   do so separately in normal mode; record whether buttons and sticks work.
2. Verify the exact signed app against its local build record. All copies
   share a name and bundle ID; the version alone cannot identify an arm.
3. Quit other copies and repro apps normally **only when idle**. Start a
   local log stream before launching the chosen copy. Check the actual
   running path; opening by app name alone can select a different copy.

Set `app` to the exact absolute path of the chosen local bundle first:

```sh
: "${app:?Set the verified local arm path first}"
plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"
codesign --verify --strict "$app"
codesign -dv --verbose=4 "$app"
codesign -d --entitlements - --xml "$app" | plutil -p -
```

**Stop before attaching** if identity, path, signature, CDHash or permissions
differ from the intended arm. Keep signing details private. For historical
comparison, the installed beta was `/Applications/GuliKit Updater.app`,
`net.qays.ControllerFirmwareUtility`, 0.1.0 (3), TestFlight Beta Distribution
without the class exception. [Build 4](fatfs-copy-prototype.md#installed-build-4)
replaced it at the same path with the exception. Neither is the local Release control.

Start this stream **before launch**. Keep the terminal output privately;
the live kernel denial did not appear in the later historical query.

```sh
/usr/bin/log stream --style compact --level info \
  --predicate 'subsystem == "net.qays.ControllerFirmwareUtility" OR (process == "GuliKit Updater" AND senderImagePath CONTAINS[c] "IOUSBHost") OR (subsystem == "com.apple.sandbox.reporting" AND (eventMessage CONTAINS[c] "GuliKit Updater" OR eventMessage CONTAINS[c] "AppleUSBHostFrameworkInterfaceClient")) OR (process == "sandboxd" AND eventMessage CONTAINS[c] "RemovableVolumes" AND eventMessage CONTAINS[c] "GuliKit Updater")'
```

With the stream running and launch authorized, open the exact verified
bundle before connecting the controller. Check the running path and wait
for listener registration with zero candidates:

```sh
ps -Aww -o pid=,comm= | awk '/\/Contents\/MacOS\/GuliKit Updater$/ {print}'
```

**Stop unless there is one matching process** and its path is
`$app/Contents/MacOS/GuliKit Updater` for the copy checked above. Correlate
the PID named in the kernel message with the app PID and compare the
worker thread to the IOUSBHost failure. A path alone isn't proof of
signing. Don't publish process listings.

Keep the stream running until the observation is over; stop with Control-C.
This covers `updater`, `usb-inspection` and `accessory-events` on the December
prototype. The older pre-FatFs app uses `com.qayshp.GuliKitUpdater`.
The on-screen log alone may omit the configuration and endpoint events.
Missing events are **unknown**, not proof that a step was skipped. For
example, a valid capacity response and status imply the command went out,
but the successful command wrapper's OUT byte count isn't separately logged.
Record inferred success as such; don't invent a measured byte count.

## One inspection per arm

1. Keep the Mac awake and unlocked. Keep only the target controller connected
   for this test. With a data cable attached, press rear **OFF**, then hold
   **Setting** (gear), press **Home**, and release Setting.
2. For a Mac-first run, choose **Gulikit → Use with this Mac** if needed.
   Wait for the small updater volume (often **NO NAME**) to appear in Finder.
   Do not identify it by name alone, copy files, repair it or eject it. If it
   never appears, stop and record **native initialization not established**.
   For a planned direct run, skip the mount step and record mount unknown.
3. Choose **Gulikit → Use with GuliKit Updater** unless already assigned.
   With exactly one expected candidate and no firmware selected, check the
   printed rear label. If prompted, select **NS58 — Elves 2** only when
   it matches. Click **Inspect Controller** once.
   If the app blocks the session or identity is uncertain, stop. Don't change
   the serial check or clear saved recovery state.
4. Record claim, configuration selected vs. skipped, interface/pipe open,
   READ CAPACITY command and response, root label and strict baseline. Save
   **Help → Copy Support Summary** immediately; a detach clears the active
   version and baseline. Paste privately before copying again. After success,
   leave the controller untouched for 30 seconds to catch a delayed disconnect.
   This is an observation window, not proof of permanent stability.
5. Copy **Help → Diagnostics… → Copy Support Summary** before quitting. Record any
   detach and whether the original physical USB entry was still present.
   Stop after this attempt. No reset, release/reclaim cycle, firmware
   selection, install, or retry. Don't keep clicking if the session is blocked.
   If the inspection fails, preserve its diagnostics before quitting normally
   when idle. The next approved attempt needs a fresh physical USB instance;
   a logical reconnect to the same one or a relaunch is not a fresh session.

“Read-only” means the **app sends no storage writes**. The claim can remove
the Finder volume, the app may configure USB, and macOS can do filesystem
bookkeeping while mounting. This is not passive packet capture.

## How to interpret a run

| Last reliable observation | What to investigate next |
| --- | --- |
| No native volume, no candidate, or no exclusive claim | Check update mode, cable, system assignment, listener and actual signed app. This does not test interface access. |
| Profile mismatch | Record which check refused it; do not override the guard. Compare a second unit separately, without writing. |
| `SET_CONFIGURATION` failed (`0xe00002d8`) | Record the handoff and whether configuration 1 survived. Interface creation was not tested. |
| Claim succeeded, `IOUSBHostInterface` creation failed (`0xe00002c9`) | Inspect any matching sandbox denial; compare the controlled Release pair below. This error alone is not a denial message. |
| Interface opened, command timed out or overran | Record direction, command phase, bytes and status. Check timing and ownership; this is not the earlier interface-open failure. |
| Read passed; label or baseline unsupported | Valid observation, not permission to install. A 3.7 label alone isn't the full baseline. |
| Read passed; disconnect followed | Physical entry still present suggests ownership loss. Entry absent means USB disappeared, not why. Keep both results. |
| Read passed and held | That specific build and handoff worked once. If no exception was present, it disproves a blanket “always required” assertion for this path. It does not validate writes. |

If A gets the named denial and B opens interface 3 under matched conditions,
that supports the remedy for this local path, even if a later read fails.
Record capacity, label, baseline and stability separately. If both open, focus
on the handoff or differences between local and distributed signing. If both
fail, compare the first failed stage before interpreting the result. A mismatch
in initial state, or a failure before either reaches interface open, makes
the comparison inconclusive. One pair cannot establish a reliability rate.

## Distribution options

- **Internal TestFlight:** the standard Release export retained [Claim USB
  Accessory](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.accessory-access.usb).
  That allows an exclusive claim; it is not proof of access to the storage
  interface. [Build 4's installed signature](fatfs-copy-prototype.md#installed-build-4)
  also retained the class exception, and the installed app opened the
  interface on Pink before and after a same-version reinstall.
- **Mac App Store:** stock Release omits the [temporary IOKit exception](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/AppSandboxTemporaryExceptionEntitlements.html).
  The internal override permits one class, `AppleUSBHostFrameworkInterfaceClient`,
  not one vendor or device. Apple's [submission guidance](https://developer.apple.com/help/app-store-connect/reference/app-uploads/app-sandbox-information/)
  asks how to assess it, why it is needed, the function and each value, and
  our own Feedback ID if working around a missing sandbox feature. [DTS's
  general caution](https://developer.apple.com/forums/thread/709333?answerId=721146022)
  is not a class-specific rejection. No confirmed Store approval for this
  exact exception was found in the December 27, 2026 review.
- **Direct download or Homebrew:** [Developer ID distribution](https://developer.apple.com/macos/distribution)
  allows a different sandbox policy. A future, separately approved experiment
  would still need to verify Claim provisioning and actual hardware access
  in the signed, [notarized](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
  app. A [Homebrew cask](https://docs.brew.sh/Supply-Chain-Security) packages
  the app; it grants no USB privileges.

**Relevant precedents, not approvals.** [KPODBridge 1.1.0](https://github.com/mikeg-dal/KPODBridge/blob/v1.1.0/README.md)
documents the same class and [ships via Developer ID](https://github.com/mikeg-dal/KPODBridge/releases/tag/v1.1.0).
A [macOS 27 VM developer](https://developer.apple.com/forums/thread/851767)
reported the same interface failure and workaround in a helper. They later
kept AccessoryAccess for the claim but used IOUSBLib for interface I/O.
[Apple DTS](https://developer.apple.com/forums/thread/857720) suggests filing
a duplicate of **FB25324561**. That is someone else's report, not ours.
With separate approval, use our [single-app A/B evidence](hardware-validation-2026-12-25.md#matched-local-release-results)
in a report. See the [separate interface experiment](#hybrid-interface-prototype)
above. Keep the tested path as the control; no Apple report was sent as
part of this experiment.

## Run record

Use one record per physical attachment. Preserve original logs privately;
publish a redacted summary, not full logs, profile files, serial numbers,
registry IDs, local paths or firmware. Keep time zones explicit.

```text
Date/time and time zone; macOS build:
App version/build, signing channel, source revision if known:
Claim / sandbox / USB / class exception (yes, no, unknown):
Unit alias and physical label; same cable/adapter/port as control?:
Fresh attachment? Mac-first mount observed?:
Live sandbox denial and class? Matched app PID/thread? Volume prompt and outcome?:
Claim → configuration (selected/skipped/unknown) → interface/pipe results:
Capacity command OUT / data IN / status; exact failure code and byte count:
Root label; strict baseline result; observation duration:
Detach? Physical entry present/absent/unknown? Time relative to last step:
Normal-mode input checked separately?:
Actions actually taken, retries/resets/writes (expected none):
Evidence still missing; single next question:
```
