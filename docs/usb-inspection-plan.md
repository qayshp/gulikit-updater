# Next experiment: can TestFlight inspect the known NS58?

Proposed 2026-12-12 · [Handoff](maintainer-handoff.md) · [Observed runs](hardware-validation-2026-12-05.md)

**Pending. No firmware needed.** First test the existing internal TestFlight
build on the previously tested unit with one ordinary inspection. A reader
can prepare the evidence checklist now; wait for the owner and the device
before performing a hardware step. Don't substitute another unit or build
without recording that the question has changed.

## Before attaching anything

1. Record the macOS version/build, app version **and build**, signing channel,
   physical unit alias (A or B), cable/adapter/port and whether the Mac is
   unlocked. Use a known NS58, not NS59. If checking normal console input,
   do so separately in normal mode; record whether buttons and sticks work.
2. Verify the exact app. The December target is internal **0.1.0 (3)**,
   not local Debug (2) or the local Release archive (3). Check that the
   installed beta is still available and launchable. If the build has changed
   or expired, record that rather than silently using another binary.
3. Quit other copies and repro apps normally **only when idle**. Start a
   local log stream before launching the chosen copy. Check the actual
   running path; opening by app name alone can select a different copy.

For the installed TestFlight copy in its usual location:

```sh
app="/Applications/GuliKit Updater.app"
plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"
codesign --verify --strict "$app"
codesign -dv --verbose=4 "$app"
codesign -d --entitlements - --xml "$app" | plutil -p -
```

**Stop before attaching** if signature verification fails or the copy isn't
the intended TestFlight build: `net.qays.ControllerFirmwareUtility`, 0.1.0 (3),
TestFlight distribution signing, App Sandbox, USB device access, Claim USB
Accessory and **no** temporary IOKit class exception. Check the signed app,
not just the filename or Xcode configuration. Keep the first failure output
and signing details private.

```sh
/usr/bin/log stream --style compact --level info \
  --predicate 'subsystem == "net.qays.ControllerFirmwareUtility"'
```

With the stream running, launch the verified copy from Applications before
connecting the controller. In another Terminal window check the running path:

```sh
ps -Aww -o pid=,comm= | awk '/\/Contents\/MacOS\/GuliKit Updater$/ {print}'
```

**Stop unless there is one matching process** and its path is
`/Applications/GuliKit Updater.app/Contents/MacOS/GuliKit Updater` for the
copy checked above. The log subsystem is shared across prototype builds;
correlate events to that process ID locally. A path alone isn't proof of
signing. Don't publish process listings.

Keep the stream running until the observation is over; stop with Control-C.
This covers `updater`, `usb-inspection` and `accessory-events` on the December
prototype. The older pre-FatFs app uses `com.qayshp.GuliKitUpdater`.
The on-screen log alone may omit the configuration and endpoint events.
Missing events are **unknown**, not proof that a step was skipped. For
example, a valid capacity response and status imply the command went out,
but the successful command wrapper's OUT byte count isn't separately logged.
Record inferred success as such; don't invent a measured byte count.

## One Mac-first inspection

1. Keep the Mac awake and unlocked. Keep only the target controller connected
   for this test. With a data cable attached, press rear **OFF**, then hold
   **Setting** (gear), press **Home**, and release Setting.
2. In the macOS USB menu choose **Gulikit → Use with this Mac** if needed.
   Wait for the small updater volume (often **NO NAME**) to appear in Finder.
   Do not identify it by name alone, copy files, repair it or eject it. If it
   never appears, stop and record **native initialization not established**.
3. Choose **Gulikit → Use with GuliKit Updater**. With exactly one expected
   candidate and no firmware selected, click **Inspect Controller** once.
   If the app blocks the session or identity is uncertain, stop. Don't change
   the serial check or clear saved recovery state.
4. Record claim, configuration selected vs. skipped, interface/pipe open,
   READ CAPACITY command and response, root label and strict baseline. After
   success, leave it untouched for 30 seconds to catch a delayed disconnect.
   This is an observation window, not proof of permanent stability.
5. Copy **Diagnostics… → Copy Support Summary** before quitting. Record any
   detach and whether the original physical USB entry was still present.
   Stop after this attempt. No reset, release/reclaim cycle, firmware
   selection, install, or retry. Don't keep clicking if the session is blocked.
   If the inspection fails, preserve its diagnostics before quitting normally
   when idle. The next approved attempt needs a fresh physical USB instance;
   a logical reconnect to the same one or a relaunch is not a fresh session.

“Read-only” means the **app sends no storage writes**. The claim can remove
the Finder volume, the app may configure USB, and macOS can do filesystem
bookkeeping while mounting. This is not passive packet capture.

## How to interpret a run

| Last reliable observation | What to investigate next |
| --- | --- |
| No native volume, no candidate, or no exclusive claim | Check update mode, cable, system assignment, listener and actual signed app. This does not test interface access. |
| Profile mismatch | Record which check refused it; do not override the guard. Compare a second unit separately, without writing. |
| `SET_CONFIGURATION` failed (`0xe00002d8`) | Record the handoff and whether configuration 1 survived. Interface creation was not tested. |
| Claim succeeded, `IOUSBHostInterface` creation failed (`0xe00002c9`) | Inspect any matching sandbox denial; compare the controlled Release pair below. This error alone is not a denial message. |
| Interface opened, command timed out or overran | Record direction, command phase, bytes and status. Check timing and ownership; this is not the earlier interface-open failure. |
| Read passed; label or baseline unsupported | Valid observation, not permission to install. A 3.7 label alone isn't the full baseline. |
| Read passed; disconnect followed | Physical entry still present suggests ownership loss. Entry absent means USB disappeared, not why. Keep both results. |
| Read passed and held | That specific build and handoff worked once. If no exception was present, it disproves a blanket “always required” assertion for this path. It does not validate writes. |

### Only if the interface still fails: matched Release comparison

Propose two **local**, sandboxed, development-signed Release variants at
the same commit, with identical build settings, profile, identity and
instrumentation. A uses the normal Release entitlements. B adds only
`com.apple.security.temporary-exception.iokit-user-client-class` with the
single value `AppleUSBHostFrameworkInterfaceClient`. Verify the signed
entitlement difference; don't switch to Debug or change the shipping defaults.
Use the same Mac, unit, cable, port and Mac-first procedure, **a fresh physical
attachment per variant**, one inspection each, with separate authorization.

If A consistently stops at interface creation and B opens it under matched
conditions, that supports a class-permission explanation. If both open, focus
on the handoff or differences between local and distributed signing. If both
fail, compare the first failed stage before interpreting the result. A mismatch
in initial state, or a failure before either reaches interface open, makes
the comparison inconclusive. One pair cannot establish a reliability rate.

## Distribution options

- **Internal TestFlight:** the standard Release export retained [Claim USB
  Accessory](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.accessory-access.usb).
  That allows an exclusive claim; it is not proof of access to the storage
  interface. No exception-bearing TestFlight build has been validated.
- **Mac App Store:** keeping the extra class exception out of Release is a
  project choice. It is class-scoped, not vendor-specific. Apple's [archived
  exception guidance](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/AppSandboxTemporaryExceptionEntitlements.html)
  describes reporting the issue and justifying the exception with its issue
  number. Verify the current process before any request. Acceptance is unknown.
- **Direct download or Homebrew:** [Developer ID distribution](https://developer.apple.com/macos/distribution)
  allows a different sandbox policy. A future, separately approved experiment
  would still need to verify Claim provisioning and actual hardware access
  in the signed, [notarized](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
  app. A [Homebrew cask](https://docs.brew.sh/Supply-Chain-Security) packages
  the app; it grants no USB privileges.

## Run record

Use one record per physical attachment. Preserve original logs privately;
publish a redacted summary, not full logs, profile files, serial numbers,
registry IDs, local paths or firmware. Keep time zones explicit.

```text
Date/time and time zone; macOS build:
App version/build, signing channel, source revision if known:
Claim / sandbox / USB / class exception (yes, no, unknown):
Unit alias and physical label; same cable/adapter/port as control?:
Fresh attachment? Mac-first mount observed?:
Claim → configuration (selected/skipped/unknown) → interface/pipe results:
Capacity command OUT / data IN / status; exact failure code and byte count:
Root label; strict baseline result; observation duration:
Detach? Physical entry present/absent/unknown? Time relative to last step:
Normal-mode input checked separately?:
Actions actually taken, retries/resets/writes (expected none):
Evidence still missing; single next question:
```
