# NS58: TestFlight builds 3 and 4 and the local Release comparison

**Internal TestFlight build 4 passed on [Pink](#testflight-build-4-on-pink)
and [Black](#testflight-build-4-on-black), tested separately.**
The signed beta with one additional USB interface permission inspected the
controllers, delivered one 3.7 reinstall per unit and read 3.7 again after normal startup.

**TestFlight build 3: two read-only attempts, two failures before any storage command.** On the
second attachment the live kernel log explicitly denied the updater access
to `AppleUSBHostFrameworkInterfaceClient`. This is a confirmed blocker on
that run. It is not evidence that the controller rejected firmware.

[Local Release results](#matched-local-release-results) · [Project status](maintainer-handoff.md) · [Earlier local builds](hardware-validation-2026-12-05.md) · [Reproduction](usb-inspection-plan.md)

## What was tested

The first two attempts below refer to **build 3** only.

- macOS 27.3 (26C62), arm64. The installed **Controller Firmware Utility**
  beta (app name **GuliKit Updater**) was 0.1.0 (3), signed by **TestFlight
  Beta Distribution**. Verified signature, running path and single app
  process. Both attempts used that same process, not a local Release archive
  or Debug app. The beta came from the December `fb36011` work; the checkout
  during inspection was `c75c6a7` (documentation changes only since then).
- Signed permissions: App Sandbox, USB device access and Claim USB Accessory
  present; no temporary IOKit user-client class exception.
- Owner-identified Elves 2 **Pink**, one candidate, expected USB ID and
  profile serial matched. Unknown whether this was the December 5 unit.
  Black was not tested. A matching serial does not establish unique identity.
- Already assigned to the app when checked on both attachments. No operator
  menu selection was needed; a prior Finder mount was **not confirmed**.
  Do not count these as controlled Mac-first handoffs or proof that macOS
  will always remember assignment.

## Attempt 1: Removable Volumes granted, interface still failed

Times below are December 25, 2026 PST (UTC−08:00), December 26 UTC in the
app log. This attempt uses retained system timestamps. At 22:03:22.130 the
operator selected **Inspect Controller** once. By .163 the app held the
exclusive claim. Configuration 1 was active, so it skipped `SET_CONFIGURATION`.

At .178 macOS requested Removable Volumes access. Two process samples during
the wait showed `IOUSBHostInterface` initialization blocked in `IOServiceOpen`
→ `io_service_open_extended`, not a SCSI timeout. The owner chose Allow.
At 22:05:57.693 the system confirmed that the privacy service (TCC) granted
Removable Volumes. At .694 `IOServiceOpen` failed creating the interface
user client. No class-specific denial was found in the available logs for
this attempt. The volume grant alone did not make this inspection succeed.

## Attempt 2: explicit sandbox denial

The old physical entry disappeared at 22:08:55.468. A new one connected at
22:09:05.981 after a rear OFF → Setting + Home cycle. One ordinary inspection
followed, without another observed permission prompt. Times from the **live**
stream, not a second set of attempts:

| Time (PST) | Observation |
| --- | --- |
| 22:09:19.757 | Exclusive access requested. |
| 22:09:19.772 | Claim granted. |
| 22:09:19.774 | Configuration 1 already selected; redundant configuration skipped. Kernel denied the interface client. |
| 22:09:19.775 | `IOServiceOpen` failed; `IOUSBHostInterface` could not be created. |
| 22:09:19.776–.779 | Claim closed, attachment blocked, error reported. About 22 ms from request to failure. |

The kernel named the running updater process. The denial and interface
failure shared the same worker thread. Redacted diagnostic:

```text
Sandbox: GuliKit Updater(<pid>) deny(1) iokit-open-user-client AppleUSBHostFrameworkInterfaceClient
```

The subsequent historical query returned the interface failure but **not**
this kernel line. Start a [live stream](usb-inspection-plan.md#before-attaching-anything)
before testing; the app log and a later search alone may miss the reason.

## What this changes

Both attempts ended with `IOUSBHostErrorDomain` −536870199 (`0xe00002c9`).
The app released each failed claim and blocked reuse. No transport reset,
automatic retry, firmware selection or write. Neither reached READ CAPACITY,
the FAT label, baseline inspection or FatFs planning. Pink's firmware version
and normal input were not measured.

The second denial identifies the exact class in the [Debug exception](../Config/GuliKitUpdater-Debug.entitlements),
absent from [Release](../Config/GuliKitUpdater.entitlements). Neither a
long prompt delay nor a configuration change was necessary for the failure.
The same error alone does not prove the cause of attempt 1 or the three
earlier local Release failures. Debug also had separate configuration and
transport failures. The comparison below isolates the class exception in
two local Release signatures.

## Matched local Release results

**Stock A reproduced the denial. B opened the interface and read 3.7.**
These were Apple Development–signed NativeUpdater Release apps, **not**
TestFlight builds. Source `b199d99`, 0.1.0 (2), Xcode 27.3 (27C47), same Mac
and OS as above. [Build preflight and procedure](usb-inspection-plan.md#local-pair-preflight):
same code after excluding signatures, profile, signing identity, runtime
and shared entitlements. Only B added the temporary IOKit class exception
for `AppleUSBHostFrameworkInterfaceClient`. Signatures, recorded fingerprints
and the sole running app path were checked for each arm.

Live logs started before launch. A then B, one ordinary **Inspect Controller**
per fresh physical attachment on Pink, same cable and USB location. Each
listener started with zero candidates and saw one matching updater with
interface 3. Both were already assigned when checked; no operator menu
change or confirmed Mac-first mount. The Mac was interactive; lock state
was not independently logged. Times below are PST from the live stream.

| Stage | A — stock | B — one class exception |
| --- | --- | --- |
| Exclusive claim | Requested 22:59:06.469, granted .482 | Requested 23:01:21.202, granted 23:01:25.352 |
| Configuration | 1 already active; skipped setting it again | Same |
| Removable Volumes | New prompt for the local signature; owner chose Allow. Grant logged 22:59:50.713. | Grant logged 23:01:25.364; no second observed prompt. |
| Interface | At 22:59:50.713 the kernel denied the same class as TestFlight attempt 2. Same app PID and worker as the ensuing `IOServiceOpen` failure, `0xe00002c9`. | Opened in 11.8 ms, bulk IN `0x82` / OUT `0x02`. No corresponding class denial observed. |
| Storage | Not reached. Claim cleanup returned and attachment was blocked. | READ CAPACITY: 8 data bytes, 13 status bytes, success. Last block 118, 4,096 bytes per block (487,424 total). Command OUT inferred, not measured. |
| Outcome | Stopped without a retry; quit before switching off Pink. | At 23:01:25.481 the FAT root label was `GuliKit 3.7` and the strict baseline passed. No detach; same physical entry still present at 23:02:33, over 67 s later. |

Both had removable-volume consent, Claim USB Accessory and standard USB
access. None of those alone cleared A's specific interface denial. B's
success supports the exception for this local path. This was one ordered
pair with different prompt and claim timings, not a reliability estimate.
Neither arm selected firmware, reset the transport, retried, installed or
issued storage writes. No USB packet capture or normal-mode input test.
This is not evidence of distribution acceptance or a fix for other
configuration, timeout or disconnect failures.

After the comparison, a separate [two-device registry check](model-identification.md#what-a-second-controller-could-tell-us)
found the same updater serial on two simultaneously connected devices.
Only Pink participated in the A/B inspections.

## TestFlight build 4 on Pink

December 25, 2026, PST (December 26 UTC). Same Mac, macOS 27.3 (26C62),
arm64. Source `b7c18bc`, **Release** 0.1.0 (4), installed via internal
TestFlight, not the local A/B apps. Verified the [installed signature and
permissions](fatfs-copy-prototype.md#installed-build-4) and the sole running
updater path. Evidence: live app and macOS logs, USB registry checks, UI
and owner observations. No independent USB packet capture.

### First attachment: inspection and one authorized reinstall

The listener started empty, then saw one updater at the same USB location
as the local pair. Already assigned; no menu change or confirmed Finder
mount. An exclusive claim succeeded with configuration 1 already active.
The owner allowed a new Removable Volumes prompt. The 85.58 s interface
wait included consent: the interface opened about 1 ms after the grant,
with bulk IN `0x82` and OUT `0x02`. No matching class denial was observed.

READ CAPACITY returned 8 data bytes and 13 status bytes, success (command
OUT inferred). At 23:24:54.954, the first inspection passed: **119 × 4,096
bytes, FAT root label `GuliKit 3.7`, strict baseline true**. The same entry
was still present over 57 s later. No file was selected during this read.

The owner then confirmed Pink's physical **NS58** label and authorized one
same-version reinstall. The 51,188-byte [pinned BIN](../README.md#firmware-sources)
passed independent and in-app verification. Under the same claim, the app
re-read 94,208 bytes. The [planner](../Sources/FatImageLab/NS58FatFsPlanner.swift)
required equality of the prepared image and both buffers with the original
planner before the [transaction](../Sources/FatImageLab/NS58InstallTransaction.swift)
could send anything to storage.

| Time (PST) | Observation |
| --- | --- |
| 23:28:10.358 | Plan verified; no fallback writer. |
| 23:28:10.359–12.036 | Padded firmware, LBA 10, 53,248 bytes, acknowledged. |
| 23:28:12.036–12.052 | FATs and first root sector, LBA 1, 12,288 bytes, acknowledged. Both acknowledgements within 1.809 s of transaction start. |
| 23:28:14.506 | Disconnect callback 2.454 s after the final acknowledgement. The original physical entry was absent; the owner saw automatic power-off. |

### Second attachment: read after normal startup

The owner started Pink normally once and re-entered update mode. At
23:29:07.451 a new USB entry appeared. Same app process, one fresh claim,
configuration 1 still selected, interface opened in 0.9 ms. At 23:29:24.873
the first read again returned **119 × 4,096, `GuliKit 3.7`, strict baseline
true**. No detach for over 85 s. The app kept the verified file but cleared
model confirmation and disabled reinstall. The earlier restart instruction
remained visible even after the read; this is a UI follow-up.

**Interpretation:** the class exception survived internal TestFlight and
the USB path worked with it on Pink, consistent with the local comparison.
Two first-try reads, one install, no resets or retries. This does not prove
which flash pages changed, test a version upgrade or normal game input,
measure reliability, or establish App Store acceptance. Stock Release did
not gain the exception. Black was not part of this run.

## TestFlight build 4 on Black

Later December 25 PST, same Mac and verified installed beta as Pink
(`b7c18bc`, 0.1.0 build 4). The owner confirmed Black's rear **NS58** label
and authorized one reinstall. Fresh app launch with live logging, no file
selected, zero candidates then one at a different USB location. Already
assigned, no confirmed Finder mount. This is a second physical unit, not a
matched cable/port comparison. The shared serial cannot distinguish them.

| Stage (PST) | Evidence |
| --- | --- |
| First attachment | Claim at 23:36:00.777. Removable Volumes grant logged, no new prompt or class denial observed. Interface opened in 7.8 ms. Read passed at 23:36:00.902 and held over 30 s. |
| Same claim, one reinstall | Independently checked the same pinned BIN; app verified import. The 94,208-byte re-read and FatFs parity check passed. Firmware (LBA 10, 53,248 bytes) acknowledged at 23:37:13.012; metadata (LBA 1, 12,288 bytes) at 23:37:13.028. Total 1.809 s from transaction start. |
| Shutdown | Disconnect callback at 23:37:15.483, 2.455 s after the final acknowledgement. Original physical entry gone. Owner observed automatic power-off, started Black normally and re-entered update mode. |
| Fresh attachment | New USB entry, same app process. Claim at 23:37:59.563, interface opened in 0.5 ms. Read passed at 23:37:59.682. Same entry still present at 23:38:30. Reinstall disabled, physical confirmation cleared; stale restart guidance reproduced. |

Both first-try inspections skipped redundant configuration 1, opened bulk
IN `0x82` / OUT `0x02`, and received 8 capacity bytes and 13 status bytes
(success; command OUT inferred). Both returned **119 × 4,096 bytes,
`GuliKit 3.7`, strict baseline true**. No resets, retries or additional writes.

### Comparing the two transfers

The firmware buffer hashes matched each other and the [Linux reference](fatfs-copy-prototype.md#ns58-evidence).
The metadata hashes differed. An offline check reproduced both logged hashes
from the same Linux FATs and final root sector by setting only the short
entry timestamps as in the [comparison script](../scripts/compare-fatfs-capture.py).
Use the local planning times 23:28:10 and 23:37:11 on December 25, 2026,
with FAT's two-second resolution instead of the script's fixed clock.
Only four bytes differed between the reconstructions: creation and modification
times. These are app-side buffer comparisons, not new USB captures. Two
same-version tests on one Mac do not establish reliability across Macs,
flash contents, game input, older firmware support or compatibility with other models.
