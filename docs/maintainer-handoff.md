# NS58 updater: where to resume

Last reviewed **2026-12-12**. Last recorded controller session **2026-12-05**.
No second controller has a documented hardware result. The next question
is **can a distributed build inspect the known controller?** It does not
require another firmware install.

## Start here

For a new chat, share this page and the question you want to tackle. A
starting prompt:

> Resume the NS58 investigation from `docs/maintainer-handoff.md` in
> `qayshp/gulikit-updater`. Check the prototype branch and the December
> evidence first. Identify the next unanswered USB step. Stay offline unless
> I confirm the controller is available and agree to the specific test.
> No firmware writes or release changes.

1. Work in [`qayshp/gulikit-updater`](https://github.com/qayshp/gulikit-updater)
   on [`prototype/fatfs-image-copy`](https://github.com/qayshp/gulikit-updater/tree/prototype/fatfs-image-copy).
   The December code is [`fb36011`](https://github.com/qayshp/gulikit-updater/tree/fb36011c376604aa1e4cc42a3e627a428fa5d192).
   **`main` still uses only the handwritten planner and older UI.** Sharing these
   notes across branches does not merge the prototype into the default app.
   Check the branch, HEAD and local edits before building.
2. Read the [December evidence](hardware-validation-2026-12-05.md) and
   [read-only comparison plan](usb-inspection-plan.md). If the controller
   isn't available, use the offline checks below. No hardware action, upload,
   tester change, or Apple submission is implied by these notes.
3. For a new result, add a dated record using the [run template](usb-inspection-plan.md#run-record),
   link it here and update the README. Keep negative results and supersede
   old conclusions explicitly. Don't count overlapping logs as separate runs.

## What works, and what is still open

| Question | Best evidence so far |
| --- | --- |
| Can a native app trigger an update? | [November 15, handwritten planner](hardware-validation-2026-11-15.md): signed, sandboxed Debug; both writes acknowledged, owner saw automatic power-off, normal restart followed by a fresh 3.7 inspection. |
| Did the FatFs path reach hardware? | [December 5, Debug](hardware-validation-2026-12-05.md): both buffers matched the original planner, both writes acknowledged, physical USB entry disappeared ~2.46 s later. First follow-up read failed; a fresh one passed. No independent observation of the lights or game input for that run. |
| Does it work without the extra sandbox exception? | Local Release claimed three distinct attachments, then failed **3/3** times at interface creation. No successful storage inspection recorded without the exception. An actual TestFlight inspection is **unverified**, not a recorded failure. |
| Does the exception make connections reliable? | No. The same Debug process failed to set the configuration, later inspected successfully with configuration 1 already active, and separately timed out on a read after the transfer. |
| Does every disconnect mean the controller shut down? | No. The [close/reopen controls](accessoryaccess-close-only-result-2026-11-16.md) lost app ownership while the physical USB entry remained. Neither a logical detach nor a missing file proves a flash. |

Both instrumented installs were **3.7 → 3.7** on the previously tested
Elves 2 (NS58) profile. A separate [owner-reported recovery and reinstall](usb-initialization-hardening.md#offline-hardening-and-separate-aa-only-reproduction)
has no correlated transfer trace. These are not evidence of an upgrade from an
older version, of exactly which flash pages changed, or of compatibility with
another unit. The [11-model catalog](firmware-version-checking.md) is advisory.
Do not relax the [model, serial, geometry, baseline and file checks](model-identification.md)
to make another controller pass.

## Priorities

1. **Known unit, ordinary read only.** When available, separately record normal
   game input on the previously tested controller. Then, with the owner's
   agreement, try one Mac-first inspection of the installed TestFlight build.
   Preserve the first failure or success before changing anything.
2. **Isolate the failure stage.** If the interface still won't open, compare
   local Release builds differing only in the class exception. If it opens,
   examine configuration, command timing and ownership instead. Use the
   [decision table](usb-inspection-plan.md#how-to-interpret-a-run), not a
   firmware write, to choose the next experiment.
3. **Change one variable at a time.** A second NS58 is a separate read-only
   profile comparison, not a replacement control. A [spare flash-drive
   test](usb-flash-drive-repro.md) isolates close/reopen only and is still
   pending. Neither is required to investigate the original unit.
4. **Decide how to distribute after testing.** Keep the normal Release
   configuration unchanged until there is evidence for a specific change.
   No external beta, App Store submission or Developer ID release is part of
   the recorded test. See [distribution options](usb-inspection-plan.md#distribution-options).

## Work without hardware

From the prototype checkout, use SwiftPM for offline tests and the
`NativeUpdater` Xcode scheme for a provisioned app. The CLI does not claim USB.
Package resolution may require network access; the tests don't need a live
vendor website.

```sh
git status --short --branch
git rev-parse --short HEAD
swift test
swift run gulikit releases --json
```

The last command shows the **bundled** catalog. Tests needing a local BIN,
ZIP or Linux root sector can skip when fixtures are missing. The [FatFs
guide](https://github.com/qayshp/gulikit-updater/blob/prototype/fatfs-image-copy/docs/fatfs-copy-prototype.md)
describes the optional Windows/Linux capture comparison and signed virtual
fault tests. The firmware, raw captures, private logs and signing assets do
not belong in this repository.

## Code map at the tested revision

- [App and session guards](https://github.com/qayshp/gulikit-updater/blob/fb36011c376604aa1e4cc42a3e627a428fa5d192/Sources/GuliKitUpdater/App.swift):
  assignment, claim, inspection, confirmation, recovery and physical disappearance.
- [USB transport](https://github.com/qayshp/gulikit-updater/blob/fb36011c376604aa1e4cc42a3e627a428fa5d192/Sources/USBTransport/USBTransport.m):
  selected configuration, interface 3, endpoints, SCSI commands and status.
- [FatFs planner](https://github.com/qayshp/gulikit-updater/blob/fb36011c376604aa1e4cc42a3e627a428fa5d192/Sources/FatImageLab/NS58FatFsPlanner.swift)
  and [transaction](https://github.com/qayshp/gulikit-updater/blob/fb36011c376604aa1e4cc42a3e627a428fa5d192/Sources/FatImageLab/NS58InstallTransaction.swift):
  RAM-only filesystem, parity check, ordered delivery, no fallback or retry.
- [Controller research](controller-update-methods.md) and [base ES owner
  snapshots](es-updater-snapshot-request.md): separate work, not additional
  install targets.
