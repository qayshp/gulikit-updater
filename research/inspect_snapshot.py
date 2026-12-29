"""Describe a saved FAT volume prefix. No mounting, device access, or writes.

Expects the volume boot record at byte 0 (not an MBR/GPT disk image).
The prefix length is NOT the medium capacity. Supply --media-bytes separately
if it was measured. FAT32 geometry only; no FAT32 directory traversal.
"""
import argparse
import json
import os
import stat
from pathlib import Path


def inspect(buf, media_bytes=None):
    def num(offset, size):
        return int.from_bytes(buf[offset:offset + size], "little")

    if len(buf) < 512 or buf[510:512] != b"\x55\xaa":
        raise ValueError("No FAT boot record at offset zero")
    sector, spc = num(11, 2), buf[13]
    reserved, nfats, root_entries = num(14, 2), buf[16], num(17, 2)
    small_total, large_total = num(19, 2), num(32, 4)
    fatsz16 = num(22, 2)
    total, fatsz = small_total or large_total, fatsz16 or num(36, 4)
    if (sector not in (512, 1024, 2048, 4096) or spc not in (1, 2, 4, 8, 16, 32, 64, 128)
            or not reserved or not nfats or not fatsz or not total or (small_total and large_total)):
        raise ValueError("Unrecognized or ambiguous BIOS parameter block")
    root_sectors = (root_entries * 32 + sector - 1) // sector
    fat_end = reserved + nfats * fatsz
    data_start = fat_end + root_sectors
    clusters = (total - data_start) // spc
    if clusters < 1:
        raise ValueError("No data clusters in declared layout")
    width = 12 if clusters < 4085 else 16 if clusters < 65525 else 32
    if (width == 32 and (fatsz16 or root_entries or num(44, 4) < 2 or
                         num(44, 4) > clusters + 1)) or (width != 32 and (not fatsz16 or not root_entries)):
        raise ValueError("Count-derived FAT type disagrees with BPB metadata")
    if (clusters + 2) * width > fatsz * sector * 8:
        raise ValueError("FAT is too small for declared cluster count")
    if media_bytes is not None and (media_bytes < sector or media_bytes % sector):
        raise ValueError("Reported medium size is not a positive whole number of BPB sectors")
    result = dict(fat_type_by_cluster_count=f"FAT{width}", bpb_sectors=total,
                  bytes_per_sector=sector, sectors_per_cluster=spc, data_clusters=clusters,
                  fat_copies=nfats, fat_start_sector=reserved, sectors_per_fat=fatsz,
                  first_data_sector=data_start, inspected_prefix_bytes=len(buf))
    if media_bytes is not None:
        result["reported_media_sectors"] = media_bytes // sector
        result["declared_minus_media_sectors"] = total - media_bytes // sector
    if width == 32:
        result.update(root_cluster=num(44, 4), root_status="not traversed (FAT32)")
        return result
    result["root_start_sector"] = fat_end
    root = buf[fat_end * sector:fat_end * sector + root_entries * 32]
    if len(root) < root_entries * 32:
        result["root_status"] = "fixed root extends beyond saved prefix; not interpreted"
        return result
    labels = []
    for pos in range(0, len(root), 32):
        entry = root[pos:pos + 32]
        if entry[0] == 0:
            break
        if entry[0] != 0xE5 and entry[11] == 0x08 and entry[20:22] == bytes(2) and entry[26:32] == bytes(6):
            labels.append(entry[:11].decode("ascii", errors="backslashreplace").rstrip(" "))
    result.update(root_status="complete fixed root scanned", root_label_candidates=labels)
    return result


def saved_prefix(image):
    # Reject special files before open, then guard against path replacement.
    if not hasattr(os, "O_NOFOLLOW"):
        raise ValueError("Use a POSIX host with O_NOFOLLOW for saved snapshots")
    before = image.lstat()
    if not stat.S_ISREG(before.st_mode):
        raise ValueError("Only saved regular files are accepted")
    fd = os.open(image, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        after = os.fstat(fd)
        if not stat.S_ISREG(after.st_mode) or not os.path.samestat(before, after):
            raise ValueError("Input file changed during open")
        return stream.read(65536)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--media-bytes", type=int)
    args = parser.parse_args()
    try:
        result = inspect(saved_prefix(args.image), args.media_bytes)
        print(json.dumps(result, indent=2))
    except (ValueError, OSError) as exc:
        parser.exit(1, f"Cannot inspect: {exc}\n")


if __name__ == "__main__":
    main()
