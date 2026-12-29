# Experiment index

[Current status and decisions](../docs/maintainer-handoff.md) · [Build and privacy rules](../CONTRIBUTING.md)

Start on `main`. The repository deliberately separates the usable app,
an alternative read-only app preserved in history and experiments on saved
files. **Nothing here authorizes hardware access, signing or distribution.**

| Question | Where to start | Evidence limit |
| --- | --- | --- |
| Can the ordinary updater reinstall firmware? | [Pink and Black on TestFlight 4](../docs/hardware-validation-2026-12-25.md), [transaction code](../Sources/FatImageLab/NS58InstallTransaction.swift) | Two NS58 units, one Mac, 3.7 → 3.7 only. Stock Release lacks that beta’s exception. |
| Can we avoid the USB exception? | [Frozen hybrid](#reproduce-the-hybrid-without-changing-your-checkout) | The plug-in mock passed. No real hybrid claim or read yet. |
| Why might closing and reopening fail? | [NS58 close-only control](../docs/accessoryaccess-close-only-result-2026-11-16.md) · [ordinary flash-drive control](../docs/usb-flash-drive-repro.md) | Separate AccessoryAccess experiments, not firmware tools. Delayed ownership loss observed; no ordinary-drive run established. |
| Does the in-memory FAT plan match? | [FatFs replay](../docs/fatfs-copy-prototype.md#ns58-evidence) · [signed virtual test](../docs/fatfs-copy-prototype.md#signed-app-virtual-transport) | Saved traces or synthetic callbacks, not hardware. The signed runner needs separate approval. |
| What can an ES snapshot or a package tell us? | [Saved prefixes](#saved-volume-prefixes) · [historical inventory](#historical-firmware-inventory) · [model qualification](../docs/controller-update-methods.md#what-qualifies-for-native-writes) | Research only. No automatic device selection, install eligibility or write plan. |

## Reproduce the hybrid without changing your checkout

[Commit `bda4a4b`](https://github.com/qayshp/gulikit-updater/tree/bda4a4bbc884903a93c1ce62acf164f2c898e015)
is the complete prototype, including the UI, build settings and tests.
The December 29 archival merge keeps it reachable from `main` as a second
parent **without** applying its tree to the working updater at `24d22c1`.
A fast-forward would have replaced the USB layer, changed Debug permissions
and disabled installation and reset. No branch name or runtime switch is
required. Don't treat “already merged” as evidence the app uses IOUSBLib.

From a full clone with the [Mac prerequisites](../CONTRIBUTING.md#establish-a-baseline),
check the commit is present, export to a fresh folder, and run just the
[interface tests](https://github.com/qayshp/gulikit-updater/blob/bda4a4bbc884903a93c1ce62acf164f2c898e015/Tests/USBTransportTests/IOUSBLibTransportTests.swift).
This doesn't launch an app. Dependency resolution may need network access.

```sh
(
  set -eu
  hybrid=bda4a4bbc884903a93c1ce62acf164f2c898e015
  git merge-base --is-ancestor "$hybrid" HEAD
  lab=$(mktemp -d)
  printf 'Isolated checkout: %s\n' "$lab"
  git archive --format=tar --prefix=hybrid/ "$hybrid" | tar -xf - -C "$lab"
  cd "$lab/hybrid"
  swift test --disable-automatic-resolution --filter IOUSBLibTransportTests
)
```

Expect **seven** tests. No commit in a shallow clone? Use a full clone or
the pinned GitHub source above. For development, make a separate worktree
at the same SHA instead of editing an unversioned export. Review the
[hybrid design, signed-build evidence and stop condition](https://github.com/qayshp/gulikit-updater/blob/bda4a4bbc884903a93c1ce62acf164f2c898e015/docs/usb-inspection-plan.md#hybrid-interface-prototype).
That revision's documentation describes its own checkout, not today's
`main`. The archived branch name was `prototype/accessoryaccess-iousblib`.

## Saved volume prefixes

The December 1 [inspector](inspect_snapshot.py) describes a **regular saved
file**, never a device node or mounted controller. Use Python 3.9+ on macOS
or Linux. Standard library only. With a previously provided, privately
stored [ES snapshot](../docs/es-updater-snapshot-request.md), run:

```sh
python3 -B research/inspect_snapshot.py /path/to/saved-prefix.img
```

It expects a volume boot record at offset zero, not a partition table. It
reads at most 65,536 bytes. Add `--media-bytes N` only for **independently
measured whole-medium capacity**, never the prefix length or free space.
Compare sector size, FAT copies, cluster count, root and data offsets.
A missing part of a FAT12/16 root is **unknown**, not empty. FAT32 geometry
does not include directory traversal. Review any label privately. This is
not a repair tool, an app profile or evidence of a successful update.

## Historical firmware inventory

[Metadata only](firmware-members.tsv), not a download list or install
allowlist. The local survey combines seven archived NS58 releases, the
verified 3.7 ZIP and eleven other packages. `TLD:` is a record number in
the [historical mirror](https://www.touslesdrivers.com/index.php?v_code=2479&v_page=26);
`gulikit.ru` identifies that mirror, `GuliKit:NS58` the
[official page](https://www.gulikit.com/newsinfo/1071651.html).
Archive names can be local aliases. `index` records the separate
[KK3 survey at a fixed revision](https://github.com/mjc/gulikit-updater/tree/9e23e8fba1d3597953d7d44072092f8ac5a4d373/kk3-max/base);
`mjc:` identifies its package version. Hashes are SHA-256. See
[findings and limits](../docs/controller-update-methods.md#firmware-research-evidence).

```sh
python3 -B research/check_inventory.py
python3 -B -m unittest discover -s research -v
```

The [checker](check_inventory.py) counts 32 local and 54 index member
digests, two in common (84 distinct). The same KK3 5.7 ZIP has two names.
Pass one or more **already obtained** regular ZIP paths to check their
archive and BIN membership, sizes and hashes in memory. Unknown archives
fail. No downloads or extraction. The default command checks metadata format
and reports counts; compare totals above manually. It does not verify the
contents of any ZIP. The [six tests](test_offline.py) use synthetic data. Never add private
files or use these results to authorize a downgrade.

## What stays outside Git

This is the December 29 inventory of the original project workspace, not
a dependency on its layout. Names below identify historical materials for
an authorized maintainer. They are **not** paths to run from a fresh clone.
Ask privately for the minimum necessary redacted result or have the owner
run an offline comparison. No prior permission carries over.

| Original material | Disposition and reason |
| --- | --- |
| July mounted-file `gulikit-copy.c`; `gulikit-ns58-macos-updater` source ZIP and later expanded Swift/C CLI | Retired live copy, raw-disk writer and interface probes. Both CLI snapshots share core and tests with [the first commit](https://github.com/qayshp/gulikit-updater/tree/f8b0b8d); the entry points, C bridge, manifest and readmes differ. Keep both originals private. The raw disk attempt left zero payload and baseline metadata; the old interface-open attempts encountered exclusive access. Neither is the present claim path. |
| Windows staging/capture PowerShell, Steam Deck shell collector, platform trace analyzers, captures, extracted sectors and logs | Live collectors can initiate real updates; the analyzers write out firmware and identifying data. Use the [pinned, offline comparison](../docs/fatfs-copy-prototype.md#ns58-evidence) instead. The first 15-second Linux window missed delayed writes: the complete run saw USB disappearance about 35 seconds after copy returned. File-copy success is not a flash result. |
| December `side-by-side` Python/Swift comparison | Superseded by [the integrated replay](../scripts/compare-fatfs-capture.py). Matching clocks isolated two last-access-date bytes at metadata offsets 8,402–8,403; [normalization and parity checks](../docs/fatfs-copy-prototype.md#what-runs) now cover them. |
| July NS58 archive, December firmware packages, `check_corpus.py` and private manifests | The table and checker above retain the portable provenance and file-identity checks. Private corpus paths, vendor payloads and exploratory comparisons are not app inputs. |
| Apple IOUSBFamily checkout | Separate [upstream source at the observed commit](https://github.com/apple-oss-distributions/IOUSBFamily/tree/1398331b04a6bb9ea9b9f76248b8b584811ebcd0), not vendored or required. Use the installed SDK for actual declarations. |
| Screenshots, local validation notes, export settings, profiles, signed bundles, generated products and caches | Keep private. See [hardware evidence](../docs/hardware-validation-2026-12-25.md), [build records](../docs/fatfs-copy-prototype.md#installed-build-5) and [reproduction prerequisites](../CONTRIBUTING.md#native-builds-and-permissions). Build with authorized assets; don't copy another developer's signing environment. |

The public history preserves the **hybrid** source, not a backup of these
private archives. Keep raw traces, packages, unpublished code and logs in
owner-controlled storage. If an input is missing, document the gap; don't
obtain a new capture by running a controller update.
