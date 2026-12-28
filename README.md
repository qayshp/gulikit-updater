# GuliKit Updater for macOS

**This branch is a read-only [hybrid USB prototype](docs/usb-inspection-plan.md#hybrid-interface-prototype).**
It uses AccessoryAccess to claim the device and IOUSBLib for interface I/O.
Neither native configuration requests the temporary IOKit exception.
No hardware validation yet. Firmware import, mirror download in the GUI,
USB reset and installation are disabled; the catalog remains available.

Check GuliKit firmware announcements for 11 controllers and open official
download pages. The updater on **main**, not this prototype, can attempt a
**3.7 reinstall on one tested Elves 2 (NS58) profile**. It does not upgrade an older controller or
install on other models, including Elves 2 Pro (NS59). If yours already
reports 3.7 and works normally, there's no need to reinstall.

Internal TestFlight build 4 passed on two NS58 units,
[Pink](docs/hardware-validation-2026-12-25.md#testflight-build-4-on-pink) and
[Black](docs/hardware-validation-2026-12-25.md#testflight-build-4-on-black),
on one Mac running macOS 27.3. Each acknowledged both writes, powered itself
off, and reported 3.7 again after normal startup.
This [FatFs build](docs/fatfs-copy-prototype.md#installed-build-4) used an
additional USB interface permission. **Stock Release does not include it.**
Build 3 and the [stock local control](docs/hardware-validation-2026-12-25.md#matched-local-release-results)
failed at interface access. This is an internal test, not a public release.

[Internal TestFlight build 5](docs/fatfs-copy-prototype.md#installed-build-5)
includes the guided model selection and version-check flow below. Its
installed permissions match build 4. No controller test on build 5 yet.

## Start here

- **Using the app?** See [firmware sources](#firmware-sources) and the
  [controller guide](#hardware-experiment) below. Firmware isn't bundled.
- **Picking up development?** Read [status, priorities and how to resume](docs/maintainer-handoff.md),
  then [build, test and contribute](CONTRIBUTING.md). [AGENTS.md](AGENTS.md)
  is a short project brief for coding agents.
- **Investigating USB?** Start with the [TestFlight and Release evidence](docs/hardware-validation-2026-12-25.md)
  and [read-only test procedure](docs/usb-inspection-plan.md).
- **Have a base ES?** See the optional [snapshot request](docs/es-updater-snapshot-request.md)
  for macOS, Linux and Windows. Measurements alone help.

## Build

Use macOS 27 and Xcode with the macOS 27 SDK. For a first check without
a controller or signing account, from the repository root:

```sh
swift build
swift test
swift run gulikit releases --json
```

The CLI prints the **bundled** catalog, not live results. It never opens USB.
Use [NativeUpdater](CONTRIBUTING.md#native-builds-and-permissions) in Xcode
for the signed app. It retains the AccessoryAccess-provided IOUSBHost device;
no root access, privileged helper or installed driver.

## Firmware sources

**Firmware Library…** shows advisory release information.
The app checks metadata on launch; a bundled, stale or incomplete result
isn't proof that you're up to date. See [catalog behavior and official links](docs/firmware-version-checking.md)
and [per-model update methods](docs/controller-update-methods.md).

The import and mirror controls below refer to the main app, not the hybrid build.
Prefer the [official NS58 page](https://www.gulikit.com/newsinfo/1071651.html).
Complete any browser verification there. Importing an original or repacked ZIP
requires a single matching BIN that passes the size, CRC and SHA-256 checks.
A standalone BIN must have the expected name, length and hash.

**Get Verified Mirror Copy** in **Help → Diagnostics…** uses a
[third-party mirror](https://www.touslesdrivers.com/index.php?v_code=84388&v_page=23).
The CLI equivalent, `gulikit download --directory /existing/output/directory`,
also needs network access. It writes only the verified BIN, not the ZIP,
and won't replace an existing file or symlink. The app may reuse its cached
BIN after verification. Neither action installs firmware.

The mirror ZIP checked during the original investigation was byte-identical
to the retained official package. Expected digests:

```text
ZIP SHA-256: b2a447203f7329e8981050717cfc1aa143a00dd18d50015e9cfdad389e645784
BIN SHA-256: 486c308e857b24adde6e7b623af67c8d0a74b6038f57ffc41ea7e2b94683e1eb
```

The download is limited to 512 KiB while receiving bytes, restricts HTTPS
redirects to the pinned source, checks the ZIP hash before parsing, extracts
only the expected BIN into memory, and checks its hash again.

## Hardware experiment

Connect only one controller for inspection. Follow the [read-only test plan](docs/usb-inspection-plan.md).
**Stop after inspection.** The separate reinstall instructions below are
only for an intentional, authorized same-version experiment.

1. Open the signed app with the Mac awake and unlocked. Connect the controller
   by USB data cable. Press rear **OFF**, hold **Setting** (gear), press
   **Home**, then release Setting.
2. For the Mac-first handoff, choose **Gulikit → Use with this Mac** first
   and wait for the updater drive (often **NO NAME**). Do not copy anything.
   Then select **Gulikit → Use with GuliKit Updater** in the macOS USB menu.
3. When asked **What’s printed on the back?**, check the actual model code.
   Only **NS58 — Elves 2** offers inspection. **NS59 — Elves 2 Pro** has
   different firmware. For it, another model or an unreadable label, use
   **Firmware Library…** instead. Never guess: USB can't identify the model.
4. For NS58 click **Inspect Controller** once. This claims the device, may configure
   USB, and reads the capacity and FAT root label without issuing storage
   writes. The drive can disappear from Finder during the claim. Stop on any
   error. **Help → Diagnostics…** shows the USB and storage details. A readable
   version alone does not make installation safe.

### Reinstall on the validated profile only

**Main app only.** The hybrid prototype stops at inspection. Do not switch
apps on a claimed controller to continue these steps.

1. After a matching 3.7 inspection, stop if everything works. Only if you
   intend to reinstall, check the physical **NS58** label again and select
   **Show reinstall options**. This confirmation clears on connection changes.
2. Select **Open GuliKit Download** and download V3.7 in the browser.
   Click **Import Firmware…** and select the package or the extracted
   `NS58_Elves2_V3.7.bin`. Import verifies the pinned BIN in memory without
   touching the controller. If a verified file is already selected, check its
   name instead. Only after a strict baseline match and file verification,
   click **Reinstall 3.7…**, review the
   confirmation and select **Reinstall Once**.
3. Keep the Mac awake and the controller connected. The app validates two
   USB writes and waits up to 60 seconds for the original USB entry to disappear.
   An app detach alone is not confirmation. Record whether the controller
   powers itself off. If it does, leave the app open, start the controller
   normally once, check game input, then return to update mode. Keep only
   that controller connected, select its rear code and click **Inspect Controller** once.

In the current source, a fresh read of 3.7 with the expected disk layout
replaces the restart prompt with **Firmware version verified: 3.7**.
You’re done. You don’t need to check the model box again or reinstall.
This verifies the version reported by the connected controller, not its
identity or the contents of flash memory. [TestFlight build 4](docs/hardware-validation-2026-12-25.md#testflight-build-4-on-black)
predates this UI fix and can still show the restart prompt after a good read.

There is no automatic retry. Each attempted transfer consumes that session.
If completion is uncertain, preserve the diagnostics and stop; do not repeat
the install just to check it.

### If inspection fails

Before quitting, use **Help → Diagnostics… → Copy Support Summary**
for readiness and up to 20 recent USB events. Review any full log privately.
The summary omits serial numbers, registry IDs, paths, raw errors and firmware.

After USB failure, release, ownership loss or an install attempt, the app
blocks reuse of that USB instance. A logical reconnect or app restart isn't a
fresh session. Do not reset or keep clicking. For a **separately agreed** new
attempt, start again from rear OFF once the previous operation is over.
A bad local file alone does not invalidate a healthy USB session.

For model checks and why Finder may show `NO NAME`, see
[identification limits](docs/model-identification.md). For transport reset and
close/reopen experiments see the [USB investigation](docs/usb-initialization-hardening.md);
they are not normal recovery steps.

This project is independent of GuliKit and is not endorsed by GuliKit or Apple.
