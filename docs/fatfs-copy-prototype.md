# Can an embedded FAT library replace the handwritten filesystem writer?

**Yes for preparing the file, not for driving USB directly.** In offline
replay, Elm-Chan FatFs created and reopened the verified V3.7 file on a
reconstructed NS58 disk. The final state matched the Windows and Linux
captures except for timestamps. The intermediate writes matched neither
host's command sequence. Do not flash a saved image.

The GUI keeps those intermediate writes in RAM. Both [local Debug](hardware-validation-2026-12-05.md)
and [internal TestFlight build 4](hardware-validation-2026-12-25.md#testflight-build-4-on-pink)
delivered the two checked buffers to an NS58. See the
[maintainer handoff](maintainer-handoff.md) for the build differences.

## What runs

Read [the planner](../Sources/FatImageLab/NS58FatFsPlanner.swift) for byte
parity, [the transaction](../Sources/FatImageLab/NS58InstallTransaction.swift)
for ordering, [the virtual harness](../Sources/GuliKitUpdater/NS58VirtualDiagnostics.swift)
for fault injection and [the C adapter](../Sources/CFatFsPrototype/MemoryDisk.c)
for in-memory I/O. These are different layers.

The standalone SwiftPM product `fatfs-copy-probe` takes a saved volume image, imports an exact known NS58 V3.7 BIN/ZIP or downloads the existing hash-pinned mirror package, reads the root volume label, creates a new file, writes it, closes it, unmounts and remounts the RAM disk read-only, and reads the file back by name. The FAT library performs allocation, long and short name creation, directory updates and mirroring. The C module has no file-descriptor or USB backend.

The NS58 GUI also uses FatFs, with the original planner retained as a fail-closed check. FatFs operates on the same 23 sectors the app already reads under the exclusive claim. No uncaptured bytes are synthesized. After FatFs verifies the file in RAM, the app applies the original planner's creation, modification and access dates/times to the new short directory entry. FatFs normally clears the last-access date at close. The app rejects **any** remaining byte mismatch in the image or write buffers before the first USB write; it does not fall back to the original writer. It then sends the existing two writes from the FatFs result: 13 sectors from LBA 10, followed by three from LBA 1. The ordinary `gulikit plan` command still runs the original planner offline.

This uses [FatFs R0.16](https://elm-chan.org/fsw/ff/) plus both [upstream patches](https://elm-chan.org/fsw/ff/patches.html); the first is important for NS58's unusually small volume. See [exact upstream hashes, license and configuration](../Sources/CFatFsPrototype/PROVENANCE.md). FAT12/16/32 and sectors of 512, 1024, 2048 or 4096 bytes are enabled. This probe expects the volume boot record at offset zero, not a partition table; exFAT and formatting are disabled. Physical bounds are enforced separately: NS58 declares 123 sectors but only exposes 119. A short ES owner snapshot, for example, is not a full writable image.

## Reproduce without a controller

Run from the repository root using the project's macOS/Swift toolchain:

```sh
swift build --product fatfs-copy-probe
swift test --filter FatImageLabTests
```

The above checks require no firmware. See the [fixture matrix](../CONTRIBUTING.md#saved-files-and-optional-checks)
for the full suite. Those Swift tests alone do not demonstrate an end-to-end
successful replay on the NS58 layout.

For an optional demo with GNU mtools and a verified firmware file, use
the following commands to **create a new ordinary file** in a new temporary directory. It is not necessary to mount anything, run as root, or have private captures. mtools is a test tool, not an app dependency.

```sh
lab=$(mktemp -d) &&
  mformat -C -i "$lab/blank.img" -f 1440 -v FATDEMO :: &&
  swift run fatfs-copy-probe --image "$lab/blank.img" --firmware "/path/to/NS58_Elves2_V3.7.zip" --output "$lab/result.img" &&
  mdir -i "$lab/result.img" ::
```

Substitute your [official package](https://www.gulikit.com/newsinfo/1071651.html)
above. The resulting image contains firmware; keep it private. To explicitly
request a network download instead, replace the `--firmware` flag and its
argument with `--download-supported`. The optional automatic download is **not from GuliKit**: it reuses the application's reviewed TousLesDrivers mirror, which verifies both the ZIP and extracted BIN against pinned SHA-256s. The local import also verifies the member digest. Firmware is not bundled. There is no claim to download arbitrary models or bypass the manufacturer's browser download flow.

The source image is never overwritten. Without `--output`, the probe prints results and discards the RAM copy. The optional output must be a **new** `.img` on internal non-removable storage; it is only published after verification. The CLI limits saved inputs to 128 MiB. A `WRITE` in the trace is a FatFs callback to memory, not a USB command. Only the canonical NS58 firmware is accepted by this CLI; the library tests also use synthetic data.

With the probe's special `--compare-ns58-plan` mode any published output
is just the 23-sector planning window, not an updated copy of a larger disk.

## NS58 evidence

Both [comparison](../scripts/compare-fatfs-capture.py) and signed virtual
replay need Python 3 and **both** private pcaps. Use an approved local
folder (not tracked in Git) with these exact relative paths:

```text
firmware-capture-20260726-123147/NS58-V3.7-firmware-copy.pcap
linux-firmware-capture-20260726-210727/NS58-V3.7-linux-copy.pcap
```

Set `captures` below to that folder. The script checks its pinned input
digests and derives firmware from the traffic. `mcopy` is optional for
secondary readback. Even `--references-only` needs the captures.
If unavailable, stop at the public checks; see [access and privacy](../CONTRIBUTING.md#saved-files-and-optional-checks).

```sh
captures="/absolute/path/to/approved-captures"
python3 scripts/compare-fatfs-capture.py --captures "$captures" \
  --probe .build/debug/fatfs-copy-probe --compare-ns58-plan
```

This invocation includes the integrated app planner. It receives only the 23-sector window and uses a fixed local time of 2025-01-01 00:00 for repeatable hashes; the app normally uses the current time. The replay confirmed both proposed buffers were **byte-for-byte identical** to the original planner on both input fills, including the last-access date. It also independently matched the captured Linux extents, allowing for the capture's own timestamps.

| Order | Start LBA | Sectors × 4,096 | Bytes | SHA-256, both planners |
| --- | ---: | ---: | ---: | --- |
| Firmware + zero padding | 10 | 13 | 53,248 | `736d11cebe8dee76b3f52dbb3d44bac2b189ee8cc8c24951d322bc0ee9c84b17` |
| FAT1, FAT2 and first root sector in its final state | 1 | 3 | 12,288 | `8691165d419423f71c82704349edb6a759cf5238cca08f1adacfd7e113126a65` |

The script checks the raw capture hashes and reconstructs the comparison from the recorded traffic, not from the existing app's filesystem generator. The working input is **not** a newly acquired full dump. Eleven sectors were read in the Linux trace before the copy; a second FAT sector is inferred from the first. Other unknown sectors are filled once with zero and once with 0xA5. No unobserved baseline sector had to be read before overwrite by FatFs on either run. Every byte outside the captured change ranges was preserved.

| What was compared | Result |
| --- | --- |
| Root label | FatFs read `GuliKit 3.7`, independent of Finder’s mount name. |
| File contents and transfer slack | 51,188 exact bytes + 2,060 zeros; 53,248 bytes matched both real transfers. External mtools also recovered the exact BIN by its long filename. |
| File metadata | Both FATs and both VFAT long-name entries were byte-identical to the references. Same DOS alias (`NS58_E~1.BIN`), start cluster and length. Whole final root sector matched aside from 11 timestamp bytes; unrelated entries unchanged. |
| Write requests | FatFs: one preliminary root write, 13 individual data writes, FAT1, FAT2, final root (17 writes). Captured Linux: one 13-sector data write and one 3-sector FAT/root write (2). Captured Windows: 7 firmware-copy writes including intermediate root and FAT writes. Linux's mount-time boot-sector write is not counted. |
| Other FAT types | Imported the pinned ZIP into newly mtools-formatted FAT12, FAT16 and FAT32 images and independently read the BIN back from each. These are generic image tests, not additional controller validations. |

**Validation boundary:** the December 5 same-version transfer logged two
successful acknowledgements, then the original physical USB entry disappeared
about 2.46 seconds later. The first follow-up inspection timed out. A new
attachment reported a clean baseline and 3.7. This is evidence of transport
completion, not proof that flash pages changed. It does not validate Release,
TestFlight, a different unit or another model. The 17 intermediate callbacks
above are RAM writes only.

## Signed app, virtual transport

The GUI's update action and the Debug-only virtual entry point share
`NS58InstallTransaction`. It requests the same 23-sector read, runs the
parity-checked planner, and delivers the two validated buffers in order. Its
next write starts only after the preceding transport call returns successfully.
When the virtual option is supplied, the entry point branches before AppKit,
the application delegate, and AccessoryAccess initialization. The test passes
an archived fixture on stdin and uses memory-backed read/write callbacks with
simulated acknowledgments. It cannot select a physical controller. There is no
virtual runner in Release.

Use a trusted Debug build from this checkout only, with the project's exact
bundle ID, Apple Development identity and matching embedded profile. An
independent fork's different ID won't pass the harness. With authorization
and existing assets, build from the repository root and use the same
`captures` folder as above (no provisioning updates requested):

```sh
build_path="$(mktemp -d)" &&
xcodebuild -project GuliKitUpdater.xcodeproj -scheme NativeUpdater \
  -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$build_path" build &&
python3 scripts/test-signed-virtual-ns58.py \
  --app "$build_path/Build/Products/Debug/GuliKit Updater.app" \
  --captures "$captures"
```

The replay independently checks the signed app's trace, both ordered payload
hashes, and the resulting virtual disk against the archived Linux bytes. Both
reconstructed baseline fills are used. Fault cases cover a failed or short
read, modified firmware, alternate FAT allocation, and failed acknowledgments
for either write. It checks that no write follows a failed read/plan, that the
second write never follows a failed first write, and that neither failure is
retried. Add `--json` for per-event sector/count/length, SHA-256, elapsed
microseconds, the FatFs RAM callbacks, and exception phases. Firmware bytes
and USB identifiers are not included in that trace. Redact the local app path
and team ID from the harness report before sharing.

This validates application-side sequencing with a signed build, **not** the
GUI/claim flow, USB Mass Storage wire behavior, real controller acknowledgment,
power-off, or post-restart verification. The original capture comparison and
Swift tests remain separate checks.

## Internal TestFlight signing preflight

The native app uses bundle ID `net.qays.ControllerFirmwareUtility`.
The display name and repro target identifiers are separate from it.
An Apple Development profile for an earlier bundle ID does not authorize
Claim USB Accessory on this app under distribution signing.

The internal 0.1.0 (3) export retained Claim USB Accessory in both the signed
app and distribution profile. A December 12 signature check confirmed the
installed TestFlight build was (3). [Two subsequent inspections](hardware-validation-2026-12-25.md)
claimed the device but failed before a storage command. Do not infer interface
access from signing or a successful claim.

The project defaults to build 2 and the export does not increment the build
number. For a future candidate, explicitly set `NEXT_BUILD_NUMBER` to an
unused build number in the shell. Do not reuse an existing export path.
Build a Release archive, then export a **local-only** internal TestFlight
package with [TestFlightInternalExport.plist](../Config/TestFlightInternalExport.plist):

```sh
: "${NEXT_BUILD_NUMBER:?Set an unused build number before archiving}"
build_path="$(mktemp -d)" &&
xcodebuild -project GuliKitUpdater.xcodeproj -scheme NativeUpdater \
  -configuration Release -destination 'generic/platform=macOS' \
  CURRENT_PROJECT_VERSION="$NEXT_BUILD_NUMBER" \
  -archivePath "$build_path/ControllerFirmwareUtility.xcarchive" archive &&
xcodebuild -exportArchive \
  -archivePath "$build_path/ControllerFirmwareUtility.xcarchive" \
  -exportPath "$build_path/ControllerFirmwareUtility-Internal" \
  -exportOptionsPlist Config/TestFlightInternalExport.plist
```

These are the **stock Release** commands. They do not request automatic provisioning changes. The export
options use `destination=export`, not `upload`. Before any upload, verify
the exported app's strict signature and distribution identity, match its
application identifier and team to its embedded distribution profile, and
confirm `com.apple.developer.accessory-access.usb = true` in **both** the
signed app and that profile. App Sandbox and standard USB access must remain
enabled, and the temporary IOKit exception must be absent for **stock** builds.
An unsigned or development-signed archive alone does not pass that check.

### Internal build 4 export experiment

December 25, 2026 (Mac clock), `b7c18bc`, Xcode 27.3 (27C47), macOS 27.3
(26C62), arm64. This step tested the **local export**. See the
[subsequent installed beta](#installed-build-4) separately.
The [Pink A/B result](hardware-validation-2026-12-25.md#matched-local-release-results)
motivated a separately signed internal candidate, 0.1.0 (4), with B's one
additional class. No project default changed.

To reproduce on an authorized, already provisioned Mac, use the stock
procedure above with a fresh build number. Verify the entitlement files
differ only by the expected class. Add
`CODE_SIGN_ENTITLEMENTS=Config/GuliKitUpdater-Debug.entitlements` to the
**archive** invocation, keeping `-configuration Release`. The file name
doesn't select the build configuration. This run used fresh DerivedData,
`-disableAutomaticPackageResolution -skipPackageUpdates` and the pinned
packages. Keep the export destination local and internal testing only.

Inspect the **exported payload** without installing it, using the private
`build_path` from the export procedure and a new expansion directory:

```sh
(
  set -eu
  : "${build_path:?Set the private build directory first}"
  export_dir="$build_path/ControllerFirmwareUtility-Internal"
  pkg="$export_dir/GuliKit Updater.pkg"
  plutil -p "$export_dir/ExportOptions.plist"
  pkgutil --check-signature "$pkg"
  pkgutil --expand-full "$pkg" "$build_path/Expanded"
  app="$build_path/Expanded/net.qays.ControllerFirmwareUtility.pkg/Payload/GuliKit Updater.app"
  codesign --verify --deep --strict "$app"
  codesign -dvvv "$app"
  codesign -d --entitlements - --xml "$app" | plutil -p -
  security cms -D -i "$app/Contents/embedded.provisionprofile" | plutil -extract Entitlements xml1 -o - - | plutil -p -
)
```

Keep raw output private. Results for this export:

- `app-store-connect`, `destination=export`, internal testing only, no automatic
  build increment. The installer certificate chain matched build 3's. The
  app inside the package passed strict verification and was signed by **Apple
  Distribution**, not the archive's Apple Development identity. App ID and
  team matched the unexpired distribution profile. Sandbox, standard USB and
  hardened runtime remained enabled; no debugger entitlement.
- **Claim USB Accessory** was true in both app signatures and both embedded
  profiles. Both signatures also contained
  `com.apple.security.temporary-exception.iokit-user-client-class` with exactly
  one entry, `AppleUSBHostFrameworkInterfaceClient`. It was the **only**
  signed entitlement difference from the locally exported build 3 app.
- Neither profile separately listed the exception. That is consistent with
  Apple's [macOS provisioning rules](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)
  for App Sandbox configuration. It does not imply approval. Check
  [Apple's exception reporting requirements](https://developer.apple.com/help/app-store-connect/reference/app-uploads/app-sandbox-information)
  before submission.

### Installed build 4

Later on December 25, Xcode exported the same archive again for an
authorized internal-only upload. This does not establish byte identity
with the local installer. Apple processed 0.1.0 (4) and TestFlight updated
the sole internal tester's build 3. No external testing or App Store submission.

Strict, deep verification of the installed **TestFlight Beta Distribution**
app passed. Claim USB Accessory, standard USB, App Sandbox, hardened runtime
and the single interface-class exception survived. No debugger entitlement.
The only entitlement key difference from the local distribution export was
`beta-reports-active`. No embedded profile was found in the installed copy;
the profile checks above apply to the archive and export. The installed
beta [completed Pink's hardware test](hardware-validation-2026-12-25.md#testflight-build-4-on-pink).
Processing is not App Review approval of the exception.

### Installed build 5

December 27, 2026 (PST), arm64 macOS 27.3, Xcode 27.3. From `10dce19`,
the NativeUpdater Release archive used `CURRENT_PROJECT_VERSION=5` and
`CODE_SIGN_ENTITLEMENTS=Config/GuliKitUpdater-Debug.entitlements` as in
build 4. The Apple Development archive and Apple Distribution local export
matched the eight signed identity/permission fields of their respective
build 4 counterparts. Both profiles authorized Claim USB Accessory. No
change to the project defaults or to the FatFs and USB transport sources.

Xcode re-exported the same archive for internal-only upload. Apple processed
0.1.0 (5); the only assigned group contained the sole internal tester.
TestFlight updated build 4 in place. The installed **TestFlight Beta
Distribution** app passed strict, deep signature verification. All nine
signed fields matched the previously installed build 4, including Claim,
USB, the single `AppleUSBHostFrameworkInterfaceClient` exception and
`beta-reports-active` (the sole addition vs. local export). Hardened runtime
on, debugger entitlement absent. Static checks found AccessoryAccess,
IOUSBHost and the FatFs planner. The app stayed closed. No hardware test,
external testers or App Store submission. See [distribution limits and
precedents](usb-inspection-plan.md#distribution-options).
