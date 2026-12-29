# Working on GuliKit Updater

Native macOS utility for GuliKit release information and an experimental
Elves 2 (NS58) **3.7 → 3.7 reinstall**, not a universal flasher.

1. Read the [handoff](docs/maintainer-handoff.md) for branch, evidence and
   next question. Check `git status --short --branch` and `git log -1`; don't
   overwrite local work or assume HEAD is the tested revision.
2. Follow the [contributor guide](CONTRIBUTING.md) for the task's source,
   tests, prerequisites and privacy rules. Read only the relevant deeper
   guide. The [README](README.md) describes this checkout's UI.
3. Check the [experiment index](research/README.md) before reviving an
   old approach. Merged history can contain a different, inspection-only
   app. Use the pinned revision separately; don't replace the control.

## Constraints

- The catalog advises; it never selects a write profile or changes firmware
  pins. A matching USB ID, FAT label or file is not proof of physical model.
- Keep the CLI on saved images. The GUI owns the exclusive USB session.
  Preserve physical-label confirmation, attachment generation, identity,
  capacity, strict baseline, firmware and final confirmation checks.
- No raw disk writes, mounting as a writer, relaxed gates or retries.
  FatFs works in RAM only; a mismatch against the original
  planner stops before USB. Preserve firmware-first, metadata-second ordering
  and acknowledgement checks. Never reuse a consumed attachment.
- Default to local tests. Obtain specific approval before hardware actions
  (including inspection), signing/provisioning changes or distribution.
  Read-only is not permission to reset or reinstall. Keep private artifacts,
  logs, identifiers and credentials outside Git. Don't add firmware.

## Verify and leave a trail

On macOS 27 with Xcode, run `swift build`, `swift test` and
`swift run gulikit releases --json` for a baseline. Check skips and report
what actually ran. Don't launch the app for an offline check.
For focused work use the [verification map](CONTRIBUTING.md#choose-a-check).

Documentation is part of done **in the same change or PR**. Update affected
usage, decisions and rationale, evidence and next steps where they live.
For significant work update the handoff with date, tested revision, remaining
unknowns and next completion criterion. Keep historical results dated; link
new evidence instead of rewriting history. Never turn a proposal into approval
or a virtual test into a hardware claim. Routine work needs only relevant
updates; use the [milestone review](CONTRIBUTING.md#milestone-review) for
larger transitions. Index new experiments by revision with a safe replay
and stop condition. Review what leaves the machine, including attribution,
artifacts and logs, not just the tracked diff.
