# Pink NS58: TestFlight denial and local Release comparison

**TestFlight build 3: two read-only attempts, two failures before any storage command.** On the
second attachment the live kernel log explicitly denied the updater access
to `AppleUSBHostFrameworkInterfaceClient`. This is a confirmed blocker on
that run. It is not evidence that the controller rejected firmware.

[Local Release results](#matched-local-release-results) · [Project status](maintainer-handoff.md) · [Earlier local builds](hardware-validation-2026-12-05.md) · [Reproduction](usb-inspection-plan.md)

## What was tested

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
