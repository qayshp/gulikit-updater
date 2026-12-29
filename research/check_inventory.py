"""Count the historical firmware inventory; optionally verify named, saved ZIPs.

No downloads, extraction, device I/O or changes to the app's allowlist.
"""
import argparse
import csv
import hashlib
import io
import re
from collections import Counter, defaultdict
from pathlib import Path
from zipfile import BadZipFile, ZipFile


def inventory():
    groups = defaultdict(list)
    with Path(__file__).with_name("firmware-members.tsv").open(encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f, delimiter="\t"):
            if row["set"] not in ("local", "index") or not all(
                re.fullmatch("[0-9a-f]{64}", row[key]) for key in ("archive_sha256", "member_sha256")
            ) or int(row["bytes"]) <= 0:
                raise ValueError(f"Malformed inventory row for {row['archive']}")
            groups[row["set"]].append(row)

    hashes = {}
    for group in ("local", "index"):
        rows = groups[group]
        archives = {r["archive_sha256"] for r in rows}
        hashes[group] = {r["member_sha256"] for r in rows}
        print(f"{group}: {len(archives)} archives, {len(rows)} members, {len(hashes[group])} distinct BINs")
    print(f"Overlap: {len(hashes['local'] & hashes['index'])}; combined: {len(hashes['local'] | hashes['index'])}")
    return groups["local"] + groups["index"]


def check_zip(path, rows):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 2 * 1024 * 1024:
        raise ValueError("Expected a saved regular ZIP up to 2 MiB")
    data = path.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    # The same KK3 5.7 ZIP appears under different names in both surveys.
    # Each source must independently describe the same multiset of members.
    expected = defaultdict(Counter)
    for row in rows:
        if row["archive_sha256"] == digest:
            expected[row["set"], row["archive"]][row["member"], int(row["bytes"]), row["member_sha256"]] += 1
    if not expected:
        raise ValueError(f"Unknown archive digest: {digest}")
    with ZipFile(io.BytesIO(data)) as archive:
        actual = Counter()
        for info in archive.infolist():
            if info.filename.lower().endswith(".bin"):
                actual[info.filename, info.file_size, hashlib.sha256(archive.read(info)).hexdigest()] += 1
    for (group, name), wanted in expected.items():
        if actual != wanted:
            raise ValueError(f"BIN inventory mismatch: {group}/{name}")
    print(f"Verified archive and BINs: {path.name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archives", nargs="*", type=Path, help="Optional local ZIP files, matched by digest")
    args = parser.parse_args()
    try:
        rows = inventory()
        for path in args.archives:
            check_zip(path, rows)
        if not args.archives:
            print("Metadata only; no archive contents checked.")
    except (ValueError, OSError, BadZipFile) as exc:
        parser.exit(1, f"Inventory check failed: {exc}\n")


if __name__ == "__main__":
    main()
