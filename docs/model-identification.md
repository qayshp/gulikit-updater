# NS58 model identification: evidence and limits

The current implementation matches a **validated updater fingerprint**. It does
not implement a vendor-documented query that positively identifies NS58 among
all GuliKit models.

## Observed layers

| Layer | Captured value | What it establishes |
| --- | --- | --- |
| USB vendor/product | `33fa:ff02` | Matches the updater captured from this NS58. Cross-model uniqueness is not established. |
| USB manufacturer/product strings | `Gulikit` / `Gulikit` | Generic brand identity; neither string says NS58. |
| USB serial | Matches the [profile constant](../Sources/NS58Core/NS58USBSessionSafety.swift) | Shared by two attached updaters, not a unit identifier. Cross-model uniqueness unknown. |
| Storage model/revision | `USB-Dongle` / `1.01` | Updater/storage-interface identity, not a literal controller model or installed operational firmware version. |
| Interface | Configuration 1, interface 3, class `08`, subclass `06`, protocol `50`, 64-byte bulk endpoints | Narrows the updater's transport profile; not independently proven model-unique. |
| Capacity and FAT12 baseline | 119 × 4096 bytes; exact validated BPB/FAT/root layout | Further compatibility checks against the captured updater. |
| Root volume label | `GuliKit 3.7` | Version-bearing label, not an NS58 model string. |
| Firmware filename and pinned SHA-256 | `NS58_Elves2_V3.7.bin` | Identifies the selected file, not the physical controller receiving it. |

Local capture provenance remains outside the public source repository:
`outputs/linux-firmware-capture-20260726-210727/udev-before.txt` and
`outputs/firmware-capture-20260726-123147/preflight.json` in the investigation
workspace. No additional USB/model-query commands were issued for this review.

## Vendor evidence

GuliKit's [Elves 2 firmware page](https://www.gulikit.com/newsinfo/1071651.html)
explicitly associates this firmware with **Elves 2 / NS58** and describes the
version-bearing updater drive name. It does not provide an updater USB-ID model
table or a read-only NS58 model-identification command.

The [official setup tool](https://setup.gulikit.com/?language=1) lists NS09T,
NS38, NS39, and NS59, but does not list NS58 at the time of this review. Its
model-specific capabilities are a research lead, not permission to assume its
query protocol works on NS58 or to send unknown commands to the updater.

## What a second controller could tell us

On December 25, 2026 (Mac clock), **after** the [Pink Release comparison](hardware-validation-2026-12-25.md#matched-local-release-results),
macOS showed two simultaneous updater devices on distinct USB locations,
with distinct registry entries and sessions. Both reported the same USB
serial, vendor/product IDs, manufacturer and product strings, device revision
(`0x0110`), USB revision, configuration 1 and interface 3. At 23:07 PST,
33 of 35 compared registry properties matched; only `locationID` and
`sessionID` differed. These are connection details, not labels for a
particular unit. This was a passive
registry comparison of the owner's Pink/Black pair, not a second inspection.
It cannot tell which port held which color or establish Black's firmware,
storage layout or normal-mode identity. The serial is **not unique to one
unit**. We don't know whether all NS58s share it or other models reuse it.

Later, [separate TestFlight inspections](hardware-validation-2026-12-25.md#testflight-build-4-on-black)
showed the same 3.7 label, capacity and strict installation baseline on both
owner-identified NS58s. Neither the label nor a passing baseline distinguishes
the two. A new USB entry establishes a fresh attachment, not a unit identity.

For any future authorized app inspection, attach just one unit at a time.
Use physical labels and owner aliases, not serials, to record which one.
The [app](../Sources/GuliKitUpdater/App.swift) counts candidates by registry
entry and requires exactly one to start inspection. The serial remains a
compatibility check after claim; **do not relax it to force a read**.

The boot-sector name and Finder mount can be `NO NAME` even when the FAT
**root-directory** volume entry reads `GuliKit 3.7`. Neither Finder's name,
the USB storage revision `1.01`, nor the selected package supplies the
installed version. A successful read can report an older or unknown label
without satisfying the separate, stricter installation checks.

## Current safety policy

- Keep the USB descriptor, serial-profile, interface and capacity checks
  for inspection. Require the strict FAT baseline and pinned firmware hash
  for installation. Do not broaden supported models.
- Describe a profile match, not automatic NS58 detection.
- The [rear-code picker](../Sources/NS58Core/NS58ModelGuide.swift) starts
  blank. Only an explicit NS58 choice offers inspection and a comparison
  for that attachment. Losing the single candidate clears the choice,
  even when the USB serial matches. Library selection never authorizes USB.
- Require explicit confirmation of the controller's **physical NS58 / Elves 2
  model label**, excluding NS59 / Elves 2 Pro, before enabling Install.
- Clear that confirmation on attachment changes, release, failure, or an
  installation attempt. Revalidate the attachment generation and confirmation
  after the Install confirmation dialog.

Physical-label confirmation adds a practical human check; it is not
cryptographic model authentication. A reliable general-purpose model detector
would need additional evidence, such as cross-model descriptor captures or a
validated vendor read-only model query. Neither has been established here.
