# Memory-backed FatFs adapter: source and build provenance

This target backs the offline probe **and** the GUI's [RAM-only planning
stage](../../docs/fatfs-copy-prototype.md). The adapter's block operations copy between RAM buffers. There is no USB or host filesystem implementation. File creation uses FatFs `FA_CREATE_NEW`, `f_write`, and `f_close`; verification mounts a fresh FatFs object, reopens the long filename and compares length and contents. Only the caller's RAM copy is changed (discard it on error). A trace identifies successful logical-sector read/write requests and cache-sync barriers, **not** SCSI commands. No flush timing, USB behavior, firmware authenticity, bootloader acceptance or physical update follows from this adapter alone.

## Source and pins

The upstream C module is [Elm-Chan FatFs](https://elm-chan.org/fsw/ff/), version R0.16 (July 22, 2025), with both of the author's [published patches](https://elm-chan.org/fsw/ff/patches.html). Artifacts retrieved over HTTPS; these are our independently measured download digests, not vendor signatures.

| Input | SHA-256 |
| --- | --- |
| [ff16.zip](https://elm-chan.org/fsw/ff/arc/ff16.zip) | `99f7dc1f7e095356e4a9e3dbe29959090d8b948afe2bbc5441e52fdf4b85449e` |
| [ff16p1.diff](https://elm-chan.org/fsw/ff/patch/ff16p1.diff) | `7996ddc3135f3d534a8153f7d75d587030e5c8551b003c3b7ee823ffb7fc64bf` |
| [ff16p2.diff](https://elm-chan.org/fsw/ff/patch/ff16p2.diff) | `5cd39f1fc299f0f1dec9fa1ce544dc0bc048b2f6eb3b8161476ed20f9cf1e290` |

Copy `source/ff.c`, `source/ff.h`, `source/ffconf.h`, `source/diskio.h`, and the archive-root `LICENSE.txt` into `vendor/`, normalizing CRLF to LF. Apply patch 1 then patch 2 to `ff.c` with zero fuzz. The resulting LF-normalized `ff.c` has SHA-256 `3c30280ffe2d0fb19a5241d9ed9f20a2c3911c2861652ebf6ad57f74fb369250`. Patch 1 is important even for ordinary file mounting: it reduces the minimum FAT volume from 128 to 64 sectors (NS58 declares 123). Patch 2 includes the upstream check for the FAT-size field. No local changes are made to the filesystem core.

`vendor/ffunicode.c` is `source/ffunicode.c` with LF line endings, processed by `unifdef -DFF_CODE_PAGE=437` to omit unused conversion tables. The resulting SHA-256 is `e97d53ef8f7bf2f76c1bd49f71fd9f4302db253b41ccf446c62d38c1b6aa09ae`. If the configured code page changes, regenerate this file. The optional upstream DBCS compression change is not relevant for SBCS code page 437. Upstream's copyright notices and [license](vendor/LICENSE.txt) are retained.

## Build configuration

Compared with the distributed `ffconf.h`, the six changes are: minimize functions at level 3, enable volume label access, use code page 437, enable long filenames with stack work buffers, support physical sectors up to 4096 bytes, and use the fixed upstream no-RTC date (2025-01-01). FAT12/16/32 are enabled, exFAT is disabled, and formatting and repartitioning APIs are not built. The bridge admits only ASCII root basenames. Physical sector size is supplied independently of the BPB. The image cap is 256 MiB; the file cap is 4 MiB. Capacity is never padded. An access outside supplied bytes is a terminal error, including a failed write to a mirrored FAT. A whole-operation I/O budget limits trace work. The bridge serializes complete calls because the FatFs volume registry is global.
