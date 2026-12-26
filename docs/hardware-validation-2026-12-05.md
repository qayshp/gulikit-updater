# NS58: December 5 hardware results and build comparison

**One guarded FatFs reinstall completed its USB transfer in local Debug.**
Three local Release inspections stopped before reading storage. These are
different results at different stages, not four attempts to flash. No
TestFlight hardware test is established by this record. For the later
distributed build, see [December 25: Pink and the kernel denial](hardware-validation-2026-12-25.md).

[Project handoff](maintainer-handoff.md) · [Next read-only test](usb-inspection-plan.md)

## Identify the build before interpreting the log

The local Debug and Release apps used the [same prototype source, `fb36011`](https://github.com/qayshp/gulikit-updater/tree/fb36011c376604aa1e4cc42a3e627a428fa5d192).
The app name is **GuliKit Updater**; the internal TestFlight product is
**Controller Firmware Utility**, bundle ID `net.qays.ControllerFirmwareUtility`.
All four artifacts below had App Sandbox, standard USB access and Claim USB
Accessory. The exception column refers only to the extra
`AppleUSBHostFrameworkInterfaceClient` permission.

| Artifact | Version | Exception | What was checked |
| --- | --- | --- | --- |
| Local Apple Development Debug | 0.1.0 (2) | Yes | Real inspections and reinstall below; not a simulated run. |
| Local Apple Development Release from the archive | 0.1.0 (3) | No | Three real read-only attempts. This was **not** a TestFlight launch. |
| Earlier internal TestFlight build | 0.1.0 (2) | No | Installed signature inspected. Already used FatFs, with the earlier UI. |
| Internal TestFlight build from the Release archive | 0.1.0 (3) | No | Claim present in Apple Distribution export **and** profile. Uploaded for internal owner testing. Installed TestFlight-signed copy confirmed in a Dec 12 file check, not by a controller test. |

Build 2 is not a unique identifier: the local Debug product retained the
project's default build number. The [change from the icon build to the guided UI](https://github.com/qayshp/gulikit-updater/compare/d817422...fb36011)
changed presentation and confirmations, not the FAT planner, USB transport or
entitlements. Record the actual running binary and signing channel.

## Timeline

Times are **December 5, 2026, Pacific Standard Time (UTC−08:00)**. For example,
16:18 here is 00:18 UTC on December 6 in the app log. Rows for the same time
in multiple logs represent one event. Each Release failure was on a different
physical registry instance. The Debug events below were in **one process**,
across multiple attachments, without rebuilding.

| Time (PST) | Observation | Last stage reached |
| --- | --- | --- |
| 16:03:34.943, 16:04:41.418, 16:05:00.700 | Release: exclusive claim granted each time, then `Failed to create IOUSBHostInterface`, `0xe00002c9` (internal error). | Interface creation. No storage command. The saved Release log did not capture the configuration branch. |
| 16:08:45.751 | Debug: claim granted; `Unable to set configuration`, `0xe00002d8` (not ready). | Configuration, **before** interface open. |
| 16:12:32.705–32.837 | After the Mac saw the drive first, configuration 1 was already selected; the app skipped `SET_CONFIGURATION`. Interface opened in 14.8 ms, bulk IN `0x82` and OUT `0x02`. Capacity, status, FAT label and strict baseline passed. | Read-only success, no reset or write. |
| 16:12:47.011 | Idle detach; the original physical registry entry was absent. | No install was in progress. Cause unknown. |
| 16:18:10.879 | New attachment: configuration already selected, 119 × 4,096 bytes, root label `GuliKit 3.7`, strict baseline passed. | Inspection passed. Physical NS58 label confirmed separately and the imported BIN hash matched. |
| 16:18:31.791 | `plan-verified`: the complete planning image and both buffers matched the handwritten planner. | One install attempt; the app blocks reuse of that session **before** delivery. A repeated “consumed/blocked” message is not another attempt. |
| 16:18:33.469 | First successful write acknowledgement: LBA 10, 13 blocks, 53,248 bytes. | Firmware, then zero padding. |
| 16:18:33.485 | Second successful write acknowledgement: LBA 1, 3 blocks, 12,288 bytes. | Both FAT copies and the first root-directory sector. No retry recorded. |
| 16:18:35.945 | Original physical USB registry entry gone, about 2.46 seconds after the second acknowledgement. | Expected USB disappearance. No independent visual power-off observation recorded for this run. |
| 16:19:00.710 | First subsequent inspection timed out sending the READ CAPACITY command wrapper on OUT `0x02`: 0/31 bytes, `0xe00002d6`. | Interface already open. This was **not** a failed firmware write. |
| 16:19:05.752 | New USB instance: capacity, clean baseline and `GuliKit 3.7` again. | Read-only recovery. No second install. |

Evidence: the saved Release and Debug app logs, a separate Mac-first
`usb-inspection` trace, and the December 5 install record correlated with
unified logging and the app's UTC log. The two early Debug traces overlap at
16:12; the later install is from the separate transaction record. These are
app/OS observations, **not** a macOS USB packet capture. Raw logs, identifiers
and private artifacts are intentionally omitted.

## Compare the evidence, not just the final version

- **November vs. December:** the [November 15 run](hardware-validation-2026-11-15.md)
  used the handwritten planner. The owner witnessed shutdown and confirmed a
  normal restart before the final check. Its first follow-up read failed on
  **IN** with a data overrun (`0xe00002e8`), unlike December's **OUT** timeout.
  Neither 3.7 → 3.7 run proves an upgrade, precisely which flash pages changed,
  or normal game input. Do not transfer the November observations to December.
- **Planning vs. transport:** July Windows and Linux captures contain the
  same 51,188-byte V3.7 BIN plus 2,060 zero bytes. The file-copy sequences
  differed: seven Windows writes vs. two Linux writes, excluding mount activity.
  The app follows the latter order. The first Linux firmware write appeared
  ~31 s after copy returned, consistent with delayed writeback. The disconnect
  was ~35 s after copy returned but only ~2.4 s after write two.
  Neither capture identifies a unique bootloader trigger.
- **What FatFs changed:** FatFs prepares a file in a 23-sector RAM window,
  not on a mounted controller. The app aligns directory timestamps, requires
  byte equality with the original plan and only then issues the two writes.
  The 17 library writes seen in replay are memory operations, not USB traffic.
  A mismatch stops the transaction; there is no automatic fallback.
- **What the failures suggest:** interface creation is the strongest candidate
  for a permission problem. The generic internal error does not itself prove a
  sandbox denial. Configuration and later bulk timeouts also occurred **with**
  the exception. Neither the exception alone nor an already-selected
  configuration guarantees a usable session. No matched Release A/B was run.

## Offline follow-up, December 12

No new hardware session. The capture comparison used two fills for unknown
sectors (`0x00` and `0xA5`); the integrated planner matched both legacy buffers
and the Linux data after timestamp alignment. Truncated and divergent-allocation
inputs were rejected. The signed Debug virtual runner passed 14 scenarios
(seven per fill) and rejected four malformed invocations before transaction
start. This exercises the write ordering and failure handling, **not** USB
access. See the [prototype reproduction guide](fatfs-copy-prototype.md).
