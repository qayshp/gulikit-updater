# Pink NS58: TestFlight claimed the device but macOS denied the interface

**Two read-only attempts, two failures before any storage command.** On the
second attachment the live kernel log explicitly denied the updater access
to `AppleUSBHostFrameworkInterfaceClient`. This is a confirmed blocker on
that run. It is not evidence that the controller rejected firmware.

[Project status](maintainer-handoff.md) · [Earlier local builds](hardware-validation-2026-12-05.md) · [Next: Release A/B](usb-inspection-plan.md)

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
transport failures. The next question is whether adding **only** this class
to a local Release build lets interface 3 open. That would not establish
reliable reads, successful writes, or approval for distribution.
