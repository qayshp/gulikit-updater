# NS58 updater: status and next work

**Pause point · December 29, 2026.** Start on `main`. The shipping-path
code, tests, entitlements and Xcode project are unchanged from `24d22c1`.
The [experiment index](../research/README.md) explains what is active,
archived or intentionally private. The complete hybrid `bda4a4b` is in
main's ancestry, not its active source. **Do not fast-forward the control
to an inspection-only tree or assume the two apps are interchangeable.**

- **Without hardware:** run the [public baseline](../CONTRIBUTING.md#establish-a-baseline),
  then [reproduce the seven hybrid mocks](../research/README.md#reproduce-the-hybrid-without-changing-your-checkout).
  One review item: the hybrid rechecks the sole selected model after claim
  and before publishing. Compare `stillSelected` there to the generation-only
  checks in [main](../Sources/GuliKitUpdater/App.swift). A transient second
  candidate can clear the choice without replacing the original generation.
  This is a source observation, not a reproduced device failure.
  [Model guide tests](../Tests/NS58CoreTests/NS58ModelGuideTests.swift)
  cover the cleared choice. What remains: an offline app regression for
  A → A+B → A while waiting. Expect no commands after a stale claim and
  no published session after a stale read, even when B has left.
- **With owner approval only:** decide between the
  [hybrid sandbox experiment](usb-inspection-plan.md#hybrid-interface-prototype)
  and [guided beta UI verification](#direction-and-decision-points).
  Keep them separate. No standing approval for either. No reset or reinstall
  is needed to answer the interface question.

**2026-12-25: Internal TestFlight build 4 passed on
[Pink](hardware-validation-2026-12-25.md#testflight-build-4-on-pink) and
[Black](hardware-validation-2026-12-25.md#testflight-build-4-on-black).**
The [installed beta](fatfs-copy-prototype.md#installed-build-4) retained
Claim USB Accessory and the single IOKit class exception from local B.
Stock Release lacks the exception. This was an internal test, not App Review.

**December 27, 2026: [internal TestFlight 0.1.0 (5)](fatfs-copy-prototype.md#installed-build-5)
installed; not launched in that check.** Source `10dce19` asks for the [rear code](../README.md#hardware-experiment)
before inspection and includes the `2e51ceb` [restart prompt fix](../README.md#reinstall-on-the-validated-profile-only).
Both UI changes have offline evidence only; build 4 remains the hardware
reference. On December 29 the installed bundle still reported 0.1.0 (5);
strict signature verification passed with Claim, sandbox, standard USB and
the single class exception. No launch or controller test. Internal owner-only
distribution is the [last documented assignment](fatfs-copy-prototype.md#installed-build-5);
an authorized maintainer must recheck TestFlight availability, expiration and
group membership in App Store Connect. No public release is recorded.

## Resume in a new environment

1. Start in [qayshp/gulikit-updater](https://github.com/qayshp/gulikit-updater).
   Check the working tree, local and remote tips, then the live tracker.
   Do not switch over edits or assume a cached remote is current.

   ```sh
   git status --short --branch
   git log -1 --oneline
   git branch -avv
   git ls-remote --symref origin HEAD 'refs/heads/*' 'refs/tags/*'
   ```

2. Compare `git diff --stat 24d22c1 HEAD -- Sources Tests Config Package.swift GuliKitUpdater.xcodeproj`
   to check whether the app has moved since this checkpoint. FatFs was
   integrated at `0acdbda`; the retired FatFs branch is **not** the hybrid.
   The December 12 [handoff draft](historical-maintainer-handoff-2026-12-12.md)
   and [inspection draft](historical-usb-inspection-plan-2026-12-12.md)
   are historical only.
3. December 29, 2026: only `main` remains locally and on GitHub. The hybrid
   branch was retired after all seven interface tests passed from a fresh
   GitHub clone of `main` alone at `17cf75c`. [Reproduce the experiment](../research/README.md#reproduce-the-hybrid-without-changing-your-checkout)
   using `bda4a4b` (the second parent of `29aa62c`), not a branch name.
   No [issues](https://github.com/qayshp/gulikit-updater/issues),
   [PRs](https://github.com/qayshp/gulikit-updater/pulls), Git tags,
   [GitHub releases](https://github.com/qayshp/gulikit-updater/releases)
   or [Actions runs](https://github.com/qayshp/gulikit-updater/actions).
   Recheck those links for work in progress. Newer issues/PRs own task
   detail; this page records direction and evidence, not a second backlog.
4. Use the [public baseline and task map](../CONTRIBUTING.md#establish-a-baseline).
   For USB work read just the [TestFlight and A/B evidence](hardware-validation-2026-12-25.md)
   and [test plan](usb-inspection-plan.md) first. No chat, private device
   access, account change or previously granted permission carries over.

## What is known

| Evidence | Result and boundary |
| --- | --- |
| [November 15, handwritten planner](hardware-validation-2026-11-15.md), `087add3` | Local signed Debug, both writes acknowledged. Owner saw power-off. A first read overran; after a normal start and fresh attachment, 3.7 and the clean baseline returned. |
| [December 5, FatFs](hardware-validation-2026-12-05.md), `fb36011` | Local signed Debug, same-version 3.7 reinstall. Both buffers matched, both writes acknowledged, physical entry gone ~2.46 s later. First follow-up read timed out; fresh read passed. No independent visual shutdown confirmation this time. |
| December 5, local Release | Exclusive claim worked on three attachments; interface creation failed **3/3**, before storage commands. No class-specific denial established for those three. |
| [December 25, Pink](hardware-validation-2026-12-25.md), internal TestFlight 0.1.0 (3), macOS 27.3 | Same device claim success and interface failure on two attachments. First: Removable Volumes granted. Second: explicit sandbox denial for `AppleUSBHostFrameworkInterfaceClient`. No version read, no writes. Unknown whether Pink was the December 5 unit. |
| [December 25, local Release pair](hardware-validation-2026-12-25.md#matched-local-release-results), `b199d99`, 0.1.0 (2) | Both granted volume access and exclusive claim. A: named denial. B: interface open, capacity, 3.7 and strict baseline passed, no detach for over 67 s. One read attempt each; no writes. |
| [December 25, internal TestFlight 0.1.0 (4)](hardware-validation-2026-12-25.md#testflight-build-4-on-pink), `b7c18bc`, macOS 27.3 | On Pink: 3.7 and strict baseline before and after one FatFs reinstall. Both writes acknowledged, physical disconnect 2.454 s later, owner saw automatic power-off and performed a normal startup. No retries or resets. |
| [Second NS58, same beta and Mac](hardware-validation-2026-12-25.md#testflight-build-4-on-black) | Black also passed both 3.7 reads, strict checks, both writes and owner-observed shutdown with no retries or resets. Offline comparison accounted for the metadata differences with timestamps alone. |
| [Two-controller check](model-identification.md#what-a-second-controller-could-tell-us) | Pink and Black appeared concurrently with identical updater serials. Passive comparison only. The active tests above used one controller at a time. |
| Official catalog | 11 advisory records; [December 5 live results](firmware-version-checking.md#eleven-model-live-check--december-5-2026) had limited discovery for KK3 Bluetooth and KK2T main. A listed package is not an install profile. |

The traced transfers were **3.7 → 3.7**, not upgrades, flash-memory readbacks or
gameplay tests. Keep the separate [owner-reported reinstall](usb-initialization-hardening.md#offline-hardening-and-separate-aa-only-reproduction)
distinct from traced transactions. Version, identity and [model limits](model-identification.md)
are different checks.

### Offline verification

December 29, 2026, arm64 macOS 27.3, Xcode 27.3 / Swift 6.4.4. App tree
`24d22c1`: SwiftPM build, unsigned NativeUpdater Debug and Release, 11 bundled
records, 184 Swift tests (seven skipped by default; all passed with fixtures).
[Planner replay](fatfs-copy-prototype.md#ns58-evidence) matched both buffers
on both fills and rejected two invalid baselines. The separate `bda4a4b`
archive passed seven focused tests. The [offline tools](../research/README.md#historical-firmware-inventory)
introduced at `29aa62c` passed six synthetic tests on Python 3.9.6;
19 local ZIPs matched their inventory. The remaining KK3 survey was counted
from metadata, not downloaded. An independent reader verified the two
parents and unchanged app, reproduced the six tests and inventory counts
from the README, and identified the remaining selection check above.
No app launch, device action or upload.

December 27, 2026 (PST), guided UI source `10dce19` (based on `2e51ceb`), macOS 27.3 arm64,
Xcode 27.3: 184 tests passed with all private fixtures, none skipped.
Bundled catalog: 11 records. A temporary view-only harness rendered the
main window in 17 simulated states at 580×390 and 540×365 without clipping
or layout errors. It did not launch the updater or exercise real actions.
Run `swift test --filter NS58ModelGuideTests` for the portable routing checks.

December 25, 2026 (PST), post-install guidance change based on `a84042a`,
arm64 macOS 27.3, Xcode 27.3, Swift 6.4.4: SwiftPM build, 178 tests with
[fixtures](../CONTRIBUTING.md#saved-files-and-optional-checks) (zero skips or
failures), 11 bundled records and unsigned NativeUpdater Debug and Release
builds passed. No GUI launch or USB test of this change.

[NS58InstallOutcome](../Sources/NS58Core/NS58InstallOutcome.swift) tracks
an acknowledged transfer with physical disappearance in memory. The next
accepted single-controller read must use a different USB registry entry.
Only a matching version and strict baseline yield verification, scoped to
that active attachment. Do not infer a normal boot, unit identity or flash
contents. Run `swift test --filter 'NS58InstallOutcomeTests|followUpUsesTheNewDiskReadNotTheStagedFirmware'`
for the presentation and synthetic FAT cases, without private fixtures.

December 13, arm64 macOS 27.2.1, Xcode 27.2, Swift 6.4.2. Both checkouts
passed SwiftPM builds, the unsigned NativeUpdater Xcode build and the
bundled catalog check (11 records). Seven tests skipped by
default on each branch; supplying [all fixtures](../CONTRIBUTING.md#saved-files-and-optional-checks)
gave zero skips and zero failures.

| Checkout before this documentation pass | Last app source change | Swift tests with fixtures |
| --- | --- | ---: |
| `main` at `d72824e` | `c779ac1` (later commits added docs and issue form) | 161 |
| Prototype at `d3196cb` | `fb36011` | 173 |

The [prototype replay](fatfs-copy-prototype.md)
also matched both buffers for both reconstructed fills and rejected two
invalid baselines. The [December 12 signed virtual run](hardware-validation-2026-12-05.md#offline-follow-up-december-12)
tested 14 scenarios. Neither is a new controller run. The Xcode project's
default build number isn't a unique binary identifier; check the signed
artifact and running path, not just the version in the UI.

## Direction and decision points

**Goal:** first-time users can update a controller with a standalone app from
the Mac App Store, without Terminal, extra drivers or another computer. Guide
one action at a time; keep technical details in Diagnostics. Only an Elves 2
(NS58) **3.7 → 3.7 reinstall** is validated. Upgrades need separate qualification.
These next checks are **not standing authorization** for hardware or publication.

1. **Verify the guided flow.** On attachment, ask for the printed rear model
   (NS58 = Elves 2, NS59 = Elves 2 Pro). Route other or uncertain models to
   official instructions, never a guessed install. Distinguish the controller’s
   version from website listings. Make reinstall optional, with an official
   browser download and verified import. On a future authorized run, a fresh
   matching inspection should replace the restart prompt with the verified
   version and no further action, with model confirmation cleared and reinstall
   disabled. Do not repeat a transfer solely to test the wording.
2. **Before public distribution**, verify [USB permission requirements](usb-inspection-plan.md#distribution-options)
   and justify the class exception to Apple or validate a supported alternative.
   Internal TestFlight success does not establish App Review acceptance.
   Resolve rights to use branding, website content and firmware sources,
   including the mirror; a matching hash isn’t redistribution permission.
3. **Separate USB research.** A [spare drive control](usb-flash-drive-repro.md)
   could test [close/reopen ownership loss](accessoryaccess-close-only-result-2026-11-16.md),
   not transport. The successful run does not resolve unrelated timeouts.
4. **Without hardware:** reproduce offline planning, check catalog parser
   coverage against fixtures, or triage a [base ES report](es-updater-snapshot-request.md)
   if one arrives. [Research and qualification criteria](controller-update-methods.md)
   explain what evidence would justify further investigation. Don't infer
   write support from a snapshot or a passing library test.

When work changes these answers, follow the [maintenance rules](../CONTRIBUTING.md#safety-and-definition-of-done).
