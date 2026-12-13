# USB initialization and inspection hardening

This is a chronological investigation, not a list of tests still to run.
“Next” and “not yet” below refer to the point in that experiment. The
November hardening tests did not repeat the [original reinstall](hardware-validation-2026-11-15.md).
For the later FatFs test and the remaining open questions, see the
[December record](hardware-validation-2026-12-05.md) and [current plan](usb-inspection-plan.md).

## Before the app: why the transport changed

These are retrospective observations from the owner's 2026 investigation,
not instructions to rerun older tools. They predate the public app history
(starting at `f8b0b8d`); exact revisions of the private CLI are unavailable.

- **Mounted file copy:** Finder and `cp` did not produce the controller's
  expected power-off. An unmounted mtools copy followed by sync/remount
  left no visible BIN, but the owner reported that the controller stayed on.
  A disappearing file alone did not establish success. The period in the
  FAT label is a possible display issue, not an established cause of failed
  copying. See [which label matters](model-identification.md).
- **Raw-device CLI:** two aligned writes returned without the expected
  shutdown. A later read showed zeroes across the firmware extent and
  baseline FAT metadata. This tells us what that virtual disk returned,
  not what the USB wire carried or which flash cells changed.
- **Lower-level access:** the SCSI plug-in was unsupported. Seizing the USB
  device and releasing it worked in isolation, but the storage interface
  remained exclusively held in subsequent open attempts, including a
  matching-suppression experiment. That is not the same failure as the
  later app's interface creation error. No driver or VM is required by
  the working path. Don't restore a raw writer to the public CLI.
- **Design choice:** the July Windows and Linux captures agreed on the
  firmware, but not the intermediate writes. The two-write Linux sequence
  gave a small, testable plan. A mounted drive or a correct FAT image
  doesn't control USB transfer timing. A normal Dock app using
  [AccessoryAccess](https://developer.apple.com/documentation/accessoryaccess/aausbaccessorymanager)
  and [Claim USB Accessory](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.accessory-access.usb)
  can own a session and check the status of each bulk command. See
  [the actual transfer comparison](hardware-validation-2026-12-05.md).

## Lifecycle corrections

- Releasing the controller invalidates the inspected session **before** closing
  its transport. A failed AccessoryAccess release cannot leave Install enabled
  on an already-closed transport.
- Attachment generations distinguish detach/re-attach from duplicate connect
  notifications, even when the USB registry ID stays the same. Inspection checks
  the generation after acquiring access and again after the worker returns.
  Install also checks the inspected generation after its confirmation dialog.
- Quit is deferred during inspection, release, and installation. The app does
  not intentionally abandon or destroy a pipe while its worker is transferring.
- A consumed firmware-write session no longer produces a misleading
  power-cycle message for a different, newly attached registry ID.
- Listener callbacks now use a FIFO main-queue hop instead of independent
  unstructured MainActor tasks. Source callback sequence/uptime and UI delivery
  delay are logged separately, along with the active operation and physical
  registry presence. A logical disconnect still invalidates readiness even if
  the physical registry entry remains present.

Six offline tests cover attachment-generation invalidation, same-ID reattachment,
duplicate notifications, independent devices, and unknown/repeated detaches.
The accessory-release failure and quit policy are also source-reviewed; they
are not claimed as fault-injected hardware tests.

## Capacity response diagnostics

READ CAPACITY still declares **eight** data bytes in its CBW and uses the same
CDB. Only its input receive buffer changes to **64 bytes**, the validated bulk
endpoint's packet size. This permits observing an unexpected packet rather than
losing it to an eight-byte receive overrun.

- Exactly eight bytes are capacity data; the app still requires the exact NS58
  geometry and then a valid status wrapper.
- A thirteen-byte `USBS` packet with the matching tag is reported as premature
  status, including status/residue. It is never accepted as capacity data.
- The final status wrapper must be exactly thirteen bytes with the expected
  signature/tag, zero residue, and successful status.
- Malformed, oversized, truncated, or mismatched responses fail closed and
  invalidate the transport. No reset, REQUEST SENSE, or command retry is
  automatically attempted.

Seventeen parser tests cover those cases, including signature-looking capacity
data, reserved status values, invalid residues, and a bounded 64-byte hex dump.
Only initialization replies are logged, never firmware payloads.

## Ownership diagnostics and rejected assumption

The transport records the selected interface's registry ID, pre-configuration
interface count, configuration/open elapsed time, and the actual pipe device
and endpoint addresses. Returned pipe identities must match the selected NS58.
Interface discovery is bounded to two seconds; an actual open error is not
retried.

After exclusive AccessoryAccess open, the transport now checks the selected
configuration descriptor. If configuration 1 is already selected, it avoids
redundant SET_CONFIGURATION; otherwise it selects configuration 1 with matching
suppressed. Interface/endpoint and device-identity checks apply in either case.
An exclusive interface-open failure still fails closed, without a seize, reset,
or retry fallback. This avoids unnecessary configuration churn, but its effect
on the observed ownership transition still needs hardware verification.

A preliminary test required an interface ID different from all pre-configuration
IDs. It failed before any SCSI storage command because no such interface appeared
within the bound. That requirement was removed: a new registry ID is not a
safe readiness criterion for this controller. The retained-ID observation is
diagnostic, not a reason to accept a mismatched pipe or failed inspection.

## Evidence boundaries

The earlier OUT timeout and IN overrun are different observed failures. A
premature status packet is one hypothesis for the overrun, not an established
cause without packet evidence. Lifecycle fixes address definite stale-state
bugs but do not by themselves prove the cause of either transfer failure.

Apple documents that non-timeout bulk errors halt the endpoint and that clearing
a halt resets its toggle and aborts pending I/O. The BOT specification additionally
defines protocol reset recovery; simply retrying a command after an overrun is
not treated as safe synchronization here.

Primary references:

- [Apple IOUSBHostPipe clearStall](https://developer.apple.com/documentation/iousbhost/iousbhostpipe/clearstall())
- [USB-IF Bulk-Only Transport specification, sections 5 and 6](https://www.usb.org/sites/default/files/usbmassbulk_10.pdf)

## Initial revised-receiver hardware checks

On November 15, 2026 (America/Los_Angeles), the `2ff5764` build was tested without
selecting firmware. Install stayed disabled throughout.

| Time | Result |
| --- | --- |
| 16:39:02.984 | Capacity IN returned exactly eight bytes: `00 00 00 76 00 00 10 00`. The next IN returned a thirteen-byte matching CSW, zero residue, status zero. The interface ID was retained across configuration. |
| 16:39:03.100 | Capacity and FAT12 baseline inspection passed, label `GuliKit 3.7`. |
| 16:39:25.750 | Accessory close completed; the app reported release to macOS. |
| 16:39:29.827 | A second claim again returned the correct eight-byte capacity and a successful thirteen-byte CSW. |
| 16:39:29.830 | A logical AccessoryAccess disconnect for the same registry ID arrived during the baseline worker. |
| 16:39:29.948 | The worker result was rejected by the attachment-generation guard. Readiness was not published. |
| 16:39:29.959 | After cleanup, AccessoryAccess reported the same registry ID attached again. |

This verifies one complete inspection with the revised receiver and a second
valid capacity transaction. It also exposes a release/reclaim ownership-event
failure rather than a capacity packet failure in this run. No oversized packet
or premature CSW was observed, so the earlier overrun's cause remains unknown.
No firmware/storage-write command was sent in either check.

## Ordered-callback and conditional-configuration hardware checks

The `e5255ef` build repeated the same non-flashing test:

| Time | Result |
| --- | --- |
| 16:52:28.643 | Configuration 1 was already selected; SET_CONFIGURATION was skipped. |
| 16:52:28.771 | Capacity/status and FAT12 baseline inspection passed, label `GuliKit 3.7`. |
| 16:52:41.997 | Release to macOS completed. |
| 16:52:45.468 | A second exclusive claim was granted; configuration was again skipped. Capacity and status were correct. |
| 16:52:45.473 | The framework itself emitted disconnect callback 2 for the same registry ID. |
| 16:52:45.476 | The callback reached the UI after 2.7 ms, during inspection; the physical registry entry still existed. |
| 16:52:45.590 | The attachment-generation guard rejected the completed baseline result. |
| 16:52:45.608 | Callback 3 was delivered as a reconnect after cleanup. |

For this failure, neither redundant configuration nor delayed/reordered UI
delivery is a necessary cause. The guard correctly prevents a logically
detached inspection from enabling installation. Keeping the physical registry
entry does not make the ownership notification safe to ignore.

## Released-object lifetime experiment

A subsequent diagnostic build tags device and interface wrappers with copied
UUID labels and a deallocation sentinel. The sentinel does not retain the
observed wrapper. This records object reuse/final release without logging
addresses or issuing USB commands.

Its Release path keeps controls disabled while awaiting accessory close and
then explicitly calls the old device's documented, idempotent `destroy()` from
a detached worker, not from a framework completion handler. The intended test
is whether completing that cleanup before another claim avoids the observed
logical ownership loss. A delayed destructor is a hypothesis, not established
behavior.

The first attempt at this build stopped before any storage command:
configuration failed with `0xe00002d8` (`kIOReturnNotReady`) at 17:03:38.715.
The actual wrapper was observed as `_AAIOUSBHostDevice`; no behavior is selected
using that private class name. A separate test using the public two-argument
configuration entry point named by AccessoryAccess documentation also returned
NotReady at 17:08:47.289. Runtime comparison found neither configuration selector
overridden relative to IOUSBHostDevice, so an overload-bypass explanation is
not supported by that evidence.

The alternate configuration overload was not kept: the code retains its prior
`matchInterfaces:NO` policy when configuration is needed, avoiding a separate
kernel-driver-matching change in the lifetime experiment.

The lifetime/release comparison has therefore not yet run. It needs a fresh
physical update-mode session with a passing initial inspection. No firmware
was selected and no storage-write command was issued during these tests.

The later UI-control attempt was blocked because the Mac was locked and manual
unlock was required. AccessoryAccess's SDK documents automatic logical detach
and restoration for console-session transitions such as fast user switching or
logout. This is a relevant environment variable, not proof that locking caused
the earlier release/reclaim failure. The app now logs public NSWorkspace
session-active/resigned notifications for correlation, without collecting user
identities or changing lock/sleep settings. Those notifications are not a
complete lock-state detector. The next comparison requires a stable, manually
unlocked console session.

The signed Debug build passed. With the local firmware and Linux-root fixtures,
39 tests passed and the pinned ZIP-fixture extraction test was skipped because
that archive fixture was not supplied. The subsequent focused run passed all
23 parser/attachment tests. These offline results do not establish repeatable
hardware handoff behavior.

## Fresh unlocked session and explicitly approved BOT reset diagnostic

The user confirmed a full physical power cycle, fresh update-mode attachment,
and a manually unlocked/active console. The saved `464d666` build was launched.
At 21:42:00.262 configuration 1 was already selected, and the validated interface
opened normally. The first READ CAPACITY CBW OUT then timed out with `0/31`
bytes and `0xe00002d6`, before capacity data or a release/reclaim comparison.
No console-session notification was observed during that attempt; absence of
these notifications is not a complete proof that no lock-state transition
occurred.

The user then explicitly approved **one** standard mass-storage transport reset
followed by inspection. A separate **Reset Transport & Inspect…** action was
implemented. Normal Connect & Inspect and the firmware-write path do not call it.

The fixed recovery plan follows USB-IF BOT sections 3.1 and 5.3.4:

1. Interface-class reset on endpoint zero: setup bytes `21 ff 00 00 03 00 00 00`.
2. Clear halt on the validated bulk IN pipe.
3. Clear halt on the validated bulk OUT pipe.

The reset reservation is one-shot and requires no prior SCSI command or write.
It is consumed before caller I/O, including when a later control operation fails.
An unsupported reset is not ignored. Any phase failure closes the transport,
stops before inspection, and has no retry/fallback. No USB device/port reset,
REQUEST SENSE, or firmware write was added. Eight new policy/request tests pass;
the complete offline run has 47 passing tests and one archive-fixture skip.

### Actual approved-action result

The signed diagnostic app was launched with no firmware selected. At
21:53:46.600 the reset action was requested. Exclusive claim succeeded, but
configuration failed with `kIOReturnNotReady` at 21:53:46.933, before the
validated interface/pipes or reset method were reached.

**No BOT reset request was sent. No clear-halt, SCSI inspection command, or
firmware/filesystem write followed. No retry occurred.** This is an interface
configuration precondition failure, not a hardware result for BOT reset recovery.
At this stage, whether explicit BOT initialization helps the earlier timeout
was still unknown.
The release-teardown experiment also remains unexercised in this fresh session.

### User-authorized unlocked retry

The user reported that the laptop had locked around the prior attempt and
authorized one retry with it unlocked, followed, if needed, by a macOS-configured
handoff and one additional reset-and-inspect attempt. The existing signed app
instance was kept open; no rebuild, relaunch, or firmware selection occurred.

At 22:21:49.399 the unlocked retry was requested for accessory registry
4295408786. Exclusive claim succeeded at 22:21:49.426, but configuration again
returned `0xe00002d8` (`kIOReturnNotReady`) at 22:21:49.729. The device wrapper was
released, and the app reported the configuration failure at 22:21:49.730.
There was no class-reset START log, clear-halt operation, SCSI inspection, or
firmware write. No automatic retry followed.

This establishes recurrence while the user reported an unlocked console. It
does not exclude persistent USB state from an earlier lock, or establish the
cause of the configuration failure. BOT reset recovery had not yet been tested.

### Host handoff did not enumerate storage

The user selected **Use with this Mac**, but no volume appeared, including in
Disk Utility's unmounted-device view. The app received an accessory disconnect
at 22:56:48.860 (delivered at 22:56:48.864). Read-only registry inspection found
the exact NS58 `33fa:ff02`, serial `115411`, under a new registry ID 4295410352.
Its descendants contained a composite-device service and a device user client,
but no USB interface, mass-storage/SCSI stack, or block-media node. `diskutil`
reported no external physical disk of the expected 487424-byte size.

Thus this was not merely a missing Finder mount. Neither the routing selection
nor the registry snapshot establishes why the storage interfaces were absent.
The second authorized reset-and-inspect attempt was not invoked. The next
requested setup step is a physical power cycle while the accessory remains
assigned to the Mac, with the updater process left running. No configuration,
mount, reset, or storage write was issued during these read-only checks.

### Rear OFF restart restored the native macOS volume without unplugging

The user clarified the actual recovery sequence: press the rear OFF button,
hold Setting, press Home, then release Setting. The USB cable remained connected.
The controller remained assigned to the Mac, and its drive appeared in Finder.

Read-only checks confirmed the exact NS58 device (registry 4295410735),
`kUSBCurrentConfiguration = 1`, interface 3 with the expected mass-storage BOT
class/subclass/protocol, and the complete Apple mass-storage/SCSI/block-storage
stack. The 487424-byte IOMedia was `/dev/disk10`; its FAT12 volume was mounted at
`/Volumes/NO NAME` with 4096-byte blocks. The updater process remained PID 4622;
there was no app rebuild or relaunch.

The rear-OFF/update-mode transition restored a working native storage session
without requiring a physical cable disconnect. It does not isolate controller
state from USB re-enumeration/driver matching as the cause of recovery, or prove
that app cleanup was correct. This is a native mount pass, not yet an
AccessoryAccess claim, BOT-reset, or app-inspection pass. A host-to-app handoff
could still change the configuration state; the remaining authorized test must
record those phases separately.

### One authorized reset and inspection passed after native initialization

The user manually selected **Use with GuliKit Updater** for the working native
session, keeping the same app instance open, then confirmed attachment. The app
received connect event 5 for registry 4295410735 at 23:04:51.830, delivered at
23:04:51.832. The already-authorized remaining **Reset Transport & Inspect…**
action was invoked exactly once, with no firmware selected.

The following times are 2026-11-15 in America/Los_Angeles:

| Time | Runtime evidence |
| --- | --- |
| 23:05:20.975 | Exclusive claim granted for registry 4295410735; device trace `0A1A7573-F86A-4C79-9AFC-F18EFAA9C167`. |
| 23:05:20.976 | Configuration 1 was already selected; redundant SET_CONFIGURATION was skipped. |
| 23:05:20.985 | Interface 3 opened in 9.0 ms, retained registry ID 4295410742, bulk IN `0x82` and OUT `0x02`. Class-reset request START was logged. |
| 23:05:20.989 | Class reset on interface 3 PASS. |
| 23:05:20.992 | Clear bulk IN halt PASS. |
| 23:05:20.995 | Clear bulk OUT halt PASS; explicit BOT initialization complete. |
| 23:05:20.996 | READ CAPACITY returned eight bytes `00 00 00 76 00 00 10 00`; the following thirteen-byte matching CSW had zero residue and successful status. |
| 23:05:21.111 | `USB CLAIM + BOT READ PASS: 119 × 4096 bytes; FAT label GuliKit 3.7.` |

The UI showed inspection passed and exclusive USB access. Firmware remained
unselected and Install disabled. No firmware/filesystem write, automatic retry,
release/reclaim cycle, or subsequent reset was performed. The successful session
was left untouched. The phase PASS records establish successful framework
completion, not an independent USB-bus capture of these requests.

This is the first hardware pass for the explicit BOT-reset-plus-inspection
path on this validated unit. The configuration precondition was satisfied by a
fresh rear-OFF/update-mode start under macOS, followed by native storage
initialization and handoff to the existing app. It demonstrates that this
sequence can work, but does not isolate the benefit of BOT reset from the fresh
controller/native session: no matching fresh-session no-reset comparison was
performed. It does not establish repeatability, resolve the initial
`kIOReturnNotReady` failures, or validate the release/reclaim teardown change.

### Explicit teardown completed, but ordinary reclaim still lost ownership

The user next authorized exactly one **Release Controller** followed by one
ordinary **Connect & Inspect**, without another reset or firmware write, and
reported that the Mac would remain unlocked. The same app process and physical
NS58 registry entry were used. Release was invoked once; the ordinary inspection
was invoked once after all release-completion messages appeared.

| Time (2026-11-15, America/Los_Angeles) | Runtime evidence |
| --- | --- |
| 23:08:37.509 | Release began for old device trace `0A1A7573-F86A-4C79-9AFC-F18EFAA9C167`. |
| 23:08:37.511 | The old interface wrapper was released. |
| 23:08:37.522 | Accessory close returned successfully. |
| 23:08:37.523 | Explicit device-client `destroy()` returned. |
| 23:08:37.524–37.525 | The UI reported released; the old device wrapper deallocated. |
| 23:08:41.480 | Ordinary inspection obtained a new exclusive claim, trace `D5F1EAEF-F356-4F6D-B2E6-934A8526837A`, same physical registry 4295410735. |
| 23:08:41.481–41.482 | Configuration 1 remained selected, SET_CONFIGURATION was skipped, and interface 3 opened in 0.4 ms. |
| 23:08:41.482 | READ CAPACITY returned the expected eight bytes and a valid thirteen-byte matching CSW with zero residue/status. |
| 23:08:41.484 | AccessoryAccess disconnect callback 6 entered for registry 4295410735. |
| 23:08:41.486 | The disconnect reached the UI after 2.4 ms, during inspection, with `physicalRegistryPresent=true`. |
| 23:08:41.598–41.607 | The new interface closed, the post-worker attachment-generation guard discarded the stale inspection result, and the new device wrapper deallocated. |
| 23:08:41.611–41.621 | AccessoryAccess connect callback 7 reattached the same physical registry; UI delivery took 9.1 ms. |

The final result was **inspection failed: Accessory ownership changed during
inspection; stale result discarded**. Install stayed disabled. No retry, BOT
reset, firmware selection, or storage write occurred in this test.

The lifetime experiment has now been exercised. Completed app-side teardown
and old-wrapper deallocation did not prevent the same logical ownership-loss
pattern seen at 16:52. This contradicts the narrow hypothesis that an old
retained wrapper or an unfinished explicit teardown call alone caused that
failure. It does not exclude asynchronous framework/driver-rematching state
after those APIs returned. The correct response remains fail-closed: physical
registry presence does not justify ignoring an AccessoryAccess disconnect.

The targeted system-log window also contained a Virtual Machine Accessories
LaunchServices cache-seed invalidation for GuliKit Updater at 23:08:41.484 and a
remembered-assignment message at 23:08:41.609. These are correlations, not an
identified cause of the ownership change. No explanatory ownership-transition
reason was exposed in the narrowly filtered log results.

This was an ordinary no-additional-reset reclaim of the previously reset
controller session. It is not a fresh-session no-reset comparison. No further
USB actions followed the failed test.

## Offline hardening and separate AA-only reproduction

After the bounded tests above, the user reported that repeated manual button
use eventually left a bad state, and that rear OFF followed by fresh update mode
allowed another successful installation. This is a user-reported additional
result, not a second instrumented install by the agent; no correlated BOT or
power-off timing was collected for that manual install.

The main updater now fails closed on a per-physical-registry recovery gate.
USB failures, unexpected ownership loss, release, and any installation attempt
consume that instance. Same-ID logical detach/reconnect cannot clear it; a new
USB instance is required. The quarantine is restored across launches only in
the same kernel boot namespace. A new boot does not inherit reused registry
IDs; unavailable boot identity is logged as in-memory-only persistence.

Ordinary same-instance reclaim after Release is deliberately disabled in the
main workflow until reliable. The separate
[AA-only reproduction](accessoryaccess-close-reopen-repro.md) retains explicit,
one-shot Claim/Close/Reopen actions without transport setup or storage commands.
It isolates that lifecycle from firmware and from interface/BOT behavior.
This implementation step was offline; the subsequent hardware results follow.

Additional main-app guards reject inspect while already claimed, local file
selection while busy, multiple-candidate installation, and reset confirmation
after its original attachment changes. USB cleanup close outcomes are now
logged rather than swallowed. Local firmware/download errors do not set a USB
quarantine. Install additionally requires user confirmation of the physical
NS58 label, kept distinct from the validated USB/FAT profile. See
[model identity](model-identification.md).

The proven firmware/metadata WRITE(10) sequence, payload layout, and order are
unchanged. These are offline-verified safeguards, not a claim that the underlying
AccessoryAccess ownership problem is fixed. Neither newly built app was
launched for another controller operation during this implementation.

Verification of these changes: both final signed Debug app builds and strict
signature checks passed. The complete offline suite, with the local BIN and
captured Linux-root fixtures, had **70 passing tests and one skipped pinned-ZIP
fixture test**. This includes twelve pure reproduction-state tests and eleven
main safety/descriptor tests. The existing captured Linux write-plan comparison
also passed. No transport/payload implementation change was made.

## Subsequent AA-only hardware result

The user then authorized one cycle in the separate reproduction app. Its Claim
and Close passed; Reopen initially returned a valid device, then AccessoryAccess
reported logical disconnect approximately 93 ms later with the physical device
still present. The app stopped and refused same-instance retries. No USB
configuration, interface, SCSI, reset, or firmware path was involved. This
narrows the minimal trigger to the AA lifecycle in this environment, but does
not itself identify a framework bug or establish repeatability. The
[full result](accessoryaccess-repro-result-2026-11-15.md) preserves the local-time
timeline, cleanup-after-disconnect distinction, and remaining uncertainties.

## Later controls and December follow-up

On November 16 the [automated and manual close-only runs](accessoryaccess-close-only-result-2026-11-16.md)
both lost logical ownership about 4 ms after Reopen returned. The physical
entry remained present. Neither UI automation nor explicit destruction of
the old wrapper is required to reproduce that sequence. A [separate spare-drive
control](usb-flash-drive-repro.md) is prepared, not run.

On December 5, with a fresh Mac-first handoff, ordinary Debug inspection
passed **without** the explicit reset. The device was already configured.
This shows the reset is not always necessary, not that the handoff always
works. Distinguish configuration failure, interface creation failure, transport
timeout, and loss of ownership; a single “USB failed” count hides all four.
The [December timeline](hardware-validation-2026-12-05.md) also distinguishes
an idle disappearance from a disappearance after both firmware writes.
