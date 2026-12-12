# GuliKit Updater for macOS

Experimental native updater for the GuliKit Elves 2 **NS58**, using macOS 27's
AccessoryAccess framework to claim the USB device and IOUSBHost to send the
firmware through USB mass storage Bulk-Only Transport.

**Scope: reinstall 3.7 on the tested NS58 profile only.** The app checks
official release information for 11 models, but does not upgrade an older
controller or install on NS59 / Elves 2 Pro. It verifies the runtime firmware
against its pinned SHA-256. Firmware is not included. If your controller is
already on 3.7 and works normally, you do not need to reinstall it.

**[Start here: maintainer handoff](docs/maintainer-handoff.md)** ·
[December hardware results](docs/hardware-validation-2026-12-05.md) ·
[Next read-only test](docs/usb-inspection-plan.md)

## Status

This is the [FatFs prototype](docs/fatfs-copy-prototype.md), the source for
the guided UI and internal TestFlight build 3. The app prepares the file in
memory and compares the complete working image and both write buffers to the
original planner, including timestamps. If any byte differs, it stops before
sending either USB write. The standalone `fatfs-copy-probe` and `gulikit plan`
do not access USB. The latter and the `main` branch still use the handwritten
planner.

- **November 15 — handwritten planner:** the [signed Debug run](docs/hardware-validation-2026-11-15.md)
  completed both USB writes. The owner observed automatic power-off. After a
  failed first inspection, a normal start and fresh update-mode session
  returned the clean `GuliKit 3.7` baseline.
- **December 5 — FatFs prototype:** [local Debug](docs/hardware-validation-2026-12-05.md)
  matched the old planner byte for byte, received both acknowledgements and
  observed USB disappearance ~2.46 seconds later. A subsequent read timed out;
  a fresh attachment passed. Both runs were same-version reinstalls, not proof
  of a version upgrade or byte-for-byte internal flash readback.
- **Distribution is unresolved:** local Release claimed the controller on
  three attachments but failed to open the storage interface every time.
  TestFlight build 3's signature includes Claim USB Accessory. A successful
  inspection through TestFlight has not been demonstrated.

Build and offline tests have passed on macOS 27.2.1 / Xcode 27.2 / Swift 6.4.2.
Development signing, listener registration, downloading and verifying the
pinned V3.7 firmware have also been exercised.

Claim USB Accessory requires an authorizing provisioning profile. A development
certificate alone and ad-hoc signing are insufficient. Automatic provisioning
works after selecting the developer team and registering this Mac for development.

Apple requires AccessoryAccess callers to be normal apps that appear in the
Dock, signed with `com.apple.developer.accessory-access.usb`. The USB operation
therefore runs in a minimal native app. A companion CLI handles offline work.

## Build

Requirements: macOS 27, the macOS 27 SDK in Xcode, and an Apple developer account
with access to the Claim USB Accessory capability.

1. Open `GuliKitUpdater.xcodeproj`.
2. In Xcode Settings > Accounts, add your Apple account.
3. In the left Project navigator, click the top-level blue **GuliKitUpdater**
   project icon. In the editor's **TARGETS** list select **GuliKitUpdater**, then
   click **Signing & Capabilities** across the top. Choose your **Team** in the
   Signing section. If Xcode reports that this Mac is not registered, click
   **Register Device**. Automatic signing is enabled and Claim USB Accessory is
   already present. No separate capability needs to be added.
4. Run the shared **NativeUpdater** scheme.

Alternatively, after account setup:

```sh
scripts/build-app.sh
open "$HOME/Library/Caches/GuliKitUpdater/DerivedData/Build/Products/Debug/GuliKit Updater.app"
```

The script uses the team configured in the app target. Override it when needed
with `DEVELOPMENT_TEAM=YOUR_TEAM_ID scripts/build-app.sh`. Select the shared
**NativeUpdater** scheme; the similarly named **GuliKitUpdater** Swift package
scheme does not produce the provisioned app bundle.

The script puts generated products under `~/Library/Caches/GuliKitUpdater`
because iCloud/File Provider can add Finder metadata to bundles under Documents
and cause strict signature verification to fail. Xcode's normal Run action uses
its own DerivedData directory and is also suitable. Set `GULIKIT_DERIVED_DATA`
to choose a different local build directory.

To compile without an account or provisioning (does not authorize USB access):

```sh
swift build
scripts/build-app.sh --unsigned
```

No root access is used by the app. Inspection requires the captured updater
USB fingerprint (`33fa:ff02`) and serial profile `115411`; neither proves
model or unit identity. An older label may be readable, but installation
requires a clean `GuliKit 3.7` FAT12 baseline. Other units remain unverified.
Installation additionally requires physical-label confirmation that the
controller is **NS58 / Elves 2**, not NS59 / Elves 2 Pro. See
[model identification and limits](docs/model-identification.md).

### Debug sandbox experiment

Debug builds use `Config/GuliKitUpdater-Debug.entitlements`, which adds only
`AppleUSBHostFrameworkInterfaceClient` to the documented
`com.apple.security.temporary-exception.iokit-user-client-class` array. App
Sandbox stays enabled. This permission is scoped to a user-client class, not a
vendor/product pair; the AccessoryAccess matching and application identity
checks still restrict this app's connection path to the validated NS58.
Release builds retain `Config/GuliKitUpdater.entitlements` without the exception.

The standard USB rule on the tested Mac lists legacy USB clients, not this
IOUSBHost class. That makes the exception a plausible explanation for the
interface-open difference, not a controlled proof. Debug also hit configuration,
ownership and transfer failures. See the [matched comparison plan](docs/usb-inspection-plan.md)
before changing release permissions.

### Initialization reliability work

The app now invalidates closed/released sessions before updating readiness,
tracks attachment generations across asynchronous inspection, and defers Quit
while USB work is in flight. Capacity inspection receives one endpoint-sized
packet while keeping its declared SCSI data length at eight bytes, so unexpected
status packets can be diagnosed without accepting them as capacity data.
The proven firmware-write transaction is unchanged and is never automatically
retried. See [USB initialization hardening](docs/usb-initialization-hardening.md)
for the changes, offline checks, hardware evidence, and remaining hypotheses.

### Recovery and action guards

After a USB failure, unexpected ownership loss, manual release, or installation
attempt, the affected physical USB registry instance cannot be inspected/reset
or installed again. A same-ID logical reconnect does not clear the gate. The
main app asks for rear **OFF**, then **Setting + Home**, native Mac volume
initialization, and reattachment of a new USB instance. The cable can remain
connected. **Disconnect from App** requires a fresh session because ordinary
same-instance reclaim is still unreliable; the separate repro below preserves
that sequence for controlled diagnostics.

Recovery records survive app relaunch within the same kernel boot when its
boot-session namespace is available. They are discarded across boots, since
registry IDs are not durable device identities. If the namespace cannot be
read, the log explicitly reports that only the current-process gate is active.
There is no Clear Error / Retry button that silently reuses a failed session.
Invalid local firmware or download failures do not quarantine a healthy USB
session. Method-level and modal-target guards supplement disabled buttons.
Use **Help → Copy Support Summary** or **Diagnostics… → Copy Support Summary**
to share current readiness and up to 20 recent USB events from this app session.
After an intermittent disconnect, copy it before relaunching: it distinguishes detachment from the app
from the physical registry entry no longer being present. It omits serial
numbers, registry IDs, local paths, raw errors, and firmware bytes. Copying it
does not claim, inspect, reset, or write to the controller. The separate
**Copy Full Log** button includes timestamps and detailed errors; review it for identifiers
and file details before sharing.

### Minimal non-flashing AccessoryAccess reproduction

The separate **AccessoryRepro** Xcode scheme builds **AccessoryAccess Repro**:
explicit **Claim Once → Close Once → Reopen Once**, with callback and cleanup
timing. It does not configure USB, create a storage interface, send SCSI or reset
commands, load firmware, or read/write controller sectors. Its only package
dependency is the separate pure `AccessoryReproCore` state machine.

```sh
scripts/build-accessory-repro.sh
```

The default is build-only, uses separate DerivedData, and never kills the
updater. Do not run both apps for the same controller or start a hardware cycle
implicitly. See the [reproduction guide](docs/accessoryaccess-close-reopen-repro.md)
for the explicit launch/test sequence, safety gates, and evidence boundaries.

The first authorized AA-only hardware cycle reproduced delayed ownership loss:
Reopen returned successfully, then a logical disconnect arrived about 93 ms
later while the physical USB device remained present. The app latched off with
no retry. Configuration/interface/SCSI/firmware code was absent from this
test, so those paths are not required to trigger the observed symptom. This is
not yet proof of a framework defect. See the
[AA-only result](docs/accessoryaccess-repro-result-2026-11-15.md).

The current reproduction is a **close-only control**: it removes the original
variant's explicit device destruction after AA close and observes old-wrapper
release through a weak reference before enabling Reopen. This tests whether
the extra cleanup contributes to the ownership loss; it does not assume the
cause is an Apple framework bug. See the reproduction guide for its bounded,
non-flashing test and inconclusive-result conditions.

Both the automated and the manual November 16 [close-only runs](docs/accessoryaccess-close-only-result-2026-11-16.md)
lost ownership about 4 ms after Reopen returned successfully, with the physical
USB entry still present. Neither automation nor an extra explicit `destroy()`
was necessary. The cause is still open.

A separate **FlashDriveRepro** scheme now builds **USB Flash Drive Repro** for
an ordinary spare BOT USB flash drive. It keeps the same non-flashing,
close-only lifecycle, excludes the NS58 tuple, and requires explicit pinning of
one cached USB identity before any action. It does not issue storage commands.
This control is built and offline-tested, **not hardware-tested**. See the
[setup-only instructions and safety limits](docs/usb-flash-drive-repro.md);
preparing it does not start a Claim/Close/Reopen cycle.

## Hardware experiment

For diagnosis, follow the [read-only test plan](docs/usb-inspection-plan.md).
**Stop after inspection.** The separate reinstall instructions below are
only for an intentional, authorized same-version experiment.

1. Open the signed app with the Mac awake and unlocked. Connect the controller
   by USB data cable. Press rear **OFF**, hold **Setting** (gear), press
   **Home**, then release Setting.
2. For the Mac-first handoff, choose **Gulikit → Use with this Mac** first
   and wait for the updater drive (often **NO NAME**). Do not copy anything.
   Then select **Gulikit → Use with GuliKit Updater** in the macOS USB menu.
3. Click **Inspect Controller** once. This claims the device, may configure
   USB, and reads the capacity and FAT root label without issuing storage
   writes. The drive can disappear from Finder during the claim. Stop on any
   error. **Diagnostics…** shows the USB and storage details. A readable
   version alone does not make installation safe.

### Reinstall on the validated profile only

1. Select **Open GuliKit Download** and download V3.7 in the browser.
   Click **Import Firmware…** and select the package or the extracted
   `NS58_Elves2_V3.7.bin`. Import verifies the pinned BIN in memory without
   touching the controller.
2. Check the physical **NS58 / Elves 2** label and confirm it in the app.
   The checkbox clears on attachment or session changes. Only after a strict
   baseline match and file verification, click **Reinstall 3.7…**, review the
   confirmation and select **Reinstall Once**.
3. Keep the Mac awake and the controller connected. The app validates two
   USB writes and waits up to 60 seconds for the original USB entry to disappear.
   An app detach alone is not confirmation. Record whether the controller
   powers itself off. If it does, start it normally once, check game input,
   then return to update mode for a fresh inspection.

There is no automatic retry. Each attempted transfer consumes that session.
If completion is uncertain, preserve the diagnostics and stop; do not repeat
the install just to check it.

### Explicit non-flashing transport-reset diagnostic

**Diagnostics… → Reset USB Transport Once…** is separate from ordinary
inspection and installation. After its confirmation it attempts one standard Bulk-Only Transport
class reset, clears the bulk IN halt, then clears the bulk OUT halt, before the
first inspection command. This changes transport state but sends no firmware
or filesystem writes; it is not a USB port/device reset.

The policy permits it only once per transport, before any SCSI command or
firmware write. The attempt is consumed before its first control request. Any
failure closes the transport and stops without retry or fallback. An interface
configuration failure happens before the reset request and must not be reported
as a reset failure or success.

On 2026-11-15 this explicit action completed once on the validated NS58: class
reset and both clear-halt operations passed, followed by valid capacity/status
and FAT12 inspection of `GuliKit 3.7`. It followed a rear-OFF/update-mode restart
while assigned to macOS, a confirmed native volume mount, and handoff to the
same running updater. No firmware was selected or written. This does not prove
that reset was necessary, that the sequence is repeatable, or that the earlier
configuration and release/reclaim failures are fixed.

A subsequent one-shot Release Controller → ordinary Connect & Inspect test
completed accessory close, explicit device-client destruction, and old-wrapper
deallocation, but still received a logical AccessoryAccess disconnect during
inspection. Capacity/status had already succeeded and the physical device
remained present. The stale result was correctly discarded and Install stayed
disabled. No further reset or firmware write was performed. See the
[initialization investigation](docs/usb-initialization-hardening.md) for the
phase-by-phase evidence and limits.

## Offline CLI

```sh
.build/debug/gulikit verify /path/to/NS58_Elves2_V3.7.zip
.build/debug/gulikit download --directory /existing/output/directory
.build/debug/gulikit inspect-image --image /path/to/saved.img
.build/debug/gulikit plan --image /path/to/baseline.img --firmware /path/to/NS58_Elves2_V3.7.zip
swift test
```

`inspect-image` reads the root-directory label, even when Finder would call the
volume `NO NAME`. It reports the observed version separately from whether the
image matches the strict V3.7 template. A readable older-version label is a
successful observation, not a compatible plan or model identification. Both
commands accept bounded, regular image files only: no device nodes or symlinks,
and no mounting or USB operations. A contiguous capture from sector zero is
enough if it contains the required data: 28,672 bytes for a complete root
directory or at least 94,208 bytes for `plan`. `plan` accepts the same verified
ZIP or BIN as `verify` and prints the proposed sector writes and hashes without
writing them.

To run the captured Linux comparison test, supply local fixtures (copyrighted
firmware is not committed):

```sh
NS58_TEST_FIRMWARE=/path/to/NS58_Elves2_V3.7.bin \
NS58_TEST_LINUX_ROOT=/path/to/linux-root-final.bin swift test
```

## Firmware download

### Official release information

**Firmware Library…** opens an advisory catalog for 11
models: Elves 2, Elves 2 Pro, KK3 Max, KK3 Pro, ES, ES Pro, ES Max, TT Pro,
TT Max, standard KK3, and KK2T. It looks for matching model and component
articles on the first page of GuliKit's official download list, checks the bodies,
and retains the known model pages as a fallback. It uses a 24-hour success
cache and five-minute failure backoff, and labels incomplete listing checks.
The NS39-only V5.9 heading on the shared KK3 page does not advance the NS38
record. The TT release is labeled as a combined main and Bluetooth package;
the standard KK3's verified official download is labeled Bluetooth only.
Neither is compared to installed main firmware. See the [catalog coverage
and official pages](docs/firmware-version-checking.md) and [controller update
methods and research candidates](docs/controller-update-methods.md).

After a user-requested NS58 read-only inspection and physical-model
confirmation, a fresh catalog observation can report newer firmware, a matching
version, or an installed version newer than the listed release. Stale, bundled,
ambiguous, or failed checks never mean **up to date**. A readable older NS58
label is now reported without treating it as a transport failure, but the
original strict V3.7 baseline must still pass before any installation.
Selecting another catalog model does not identify or claim a USB controller,
and does not add installation support for it.

Use **Open GuliKit Download Page** to download in the normal browser, including
any CAPTCHA. Use **Import Firmware…** for the known NS58 V3.7 payload. A
repacked ZIP is acceptable only if its single matching BIN still passes
size, CRC, and the existing SHA-256 pin. The optional third-party action is labeled
**Get Verified Mirror Copy** in Diagnostics; announcement checks never download firmware or
change the pinned firmware hashes.

The CLI `gulikit releases [--refresh] [--json]` and explicit maintainer script
`scripts/check-firmware-catalog.sh` support catalog review without USB access.
Ordinary builds and tests do not depend on GuliKit's site. See
[firmware version checking](docs/firmware-version-checking.md) for cache,
failure, maintenance, and validation boundaries.

### Existing optional mirror

The downloader retrieves the **supported V3.7 release**, rather than assuming
every future release is compatible with this experimental write plan. GuliKit's
official download endpoint may require browser verification, so the current
source is the [TousLesDrivers mirror](https://www.touslesdrivers.com/index.php?v_code=84388&v_page=23).
The downloaded ZIP is byte-identical to the original official package retained
from the earlier investigation:

```text
ZIP SHA-256: b2a447203f7329e8981050717cfc1aa143a00dd18d50015e9cfdad389e645784
BIN SHA-256: 486c308e857b24adde6e7b623af67c8d0a74b6038f57ffc41ea7e2b94683e1eb
```

The download is limited to 512 KiB while receiving bytes, restricts HTTPS
redirects to the pinned source, checks the ZIP hash before parsing, extracts
only the expected BIN into memory, and checks its hash again. The CLI writes
the BIN atomically without replacing an existing file or symlink. The app
saves it in its sandbox cache and selects it for installation. Downloading
does not open or write a controller.

ZIP parsing uses the MIT-licensed
[ZIPFoundation 0.9.20](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.20),
pinned in both SwiftPM and Xcode lockfiles. Firmware itself is not committed.

Download and import tests cover URL policy, archive rejection, hash
validation, fixed output naming, and preservation of existing files/symlinks.
To include the pinned archive extraction test, also set:

```sh
NS58_TEST_ARCHIVE=/path/to/NS58_Elves2_V3.7.zip swift test
```

The CLI and the signed sandboxed app both completed a real HTTPS download and
verified the resulting BIN in earlier tests. A cache hit is not a new download.

## Distribution status

There is no installed driver or privileged helper. The sandboxed Debug app
has a class-specific exception that the ordinary Release build omits.
Internal TestFlight processing, actual USB access and App Review are three
different checks. No exception-bearing distribution build has been validated.
See [signing preflight](docs/fatfs-copy-prototype.md#internal-testflight-signing-preflight),
[build identities and results](docs/hardware-validation-2026-12-05.md)
and [distribution options](docs/usb-inspection-plan.md#distribution-options)
for the evidence and remaining decisions.

## Provenance

The FAT12 update plan comes from the July 2026 controller investigation:
Linux successfully wrote the padded firmware at LBA 10 (13 x 4096 bytes), then
the FAT copies and root metadata at LBA 1 (3 x 4096 bytes). The controller
powered off after those transfers. This repository reuses that plan while
replacing the macOS transport.

Official firmware page: https://www.gulikit.com/newsinfo/1071651.html

Apple API references:

- https://developer.apple.com/documentation/accessoryaccess/aausbaccessorymanager
- https://developer.apple.com/documentation/accessoryaccess/aausbaccessory
- https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.accessory-access.usb

This project is independent of GuliKit and is not endorsed by GuliKit or Apple.
