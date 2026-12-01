#!/usr/bin/env python3
"""Replay the saved NS58 V3.7 evidence against the offline fatfs-copy-probe.

The private captures are inputs, never repository fixtures or device paths.
Example (from repository root, following swift build --product fatfs-copy-probe):
    python3 scripts/compare-fatfs-capture.py --captures ../outputs \
        --probe .build/debug/fatfs-copy-probe
Use --references-only to check the captures without building the prototype.
Use --compare-ns58-plan alongside --probe to also exercise the app's bounded,
two-write FatFs planner against the handwritten NS58 planner and the captures.
"""
from __future__ import annotations

import argparse
import hashlib
import re
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path


SECTOR, MEDIA_SECTORS = 4096, 119
APP_SECTORS = 23
ROOT_LBA, SHORT_ENTRY = 3, 192
NAME = "NS58_Elves2_V3.7.bin"
WIN = ("firmware-capture-20260726-123147", "NS58-V3.7-firmware-copy.pcap",
       "0b95829876732d1051e99c47bc230601500e7f9daaf391d95dfea26a3794ae6f")
LINUX = ("linux-firmware-capture-20260726-210727", "NS58-V3.7-linux-copy.pcap",
         "3ec84f4f14813c05aa4b1698495dc7636af3e048f08afb575b30ac11fea9e56a")
BIN_SHA = "486c308e857b24adde6e7b623af67c8d0a74b6038f57ffc41ea7e2b94683e1eb"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def capture(base, spec, linux):
    folder, name, digest = spec
    path = base / folder / name
    require(path.is_file() and path.stat().st_size < 200000, "Expected a small regular pcap")
    blob = path.read_bytes()
    require(hashlib.sha256(blob).hexdigest() == digest, f"Wrong capture: {name}")
    # Both pinned captures are little-endian, classic microsecond pcap.
    require(blob[:4] == bytes.fromhex("d4c3b2a1") and
            struct.unpack_from("<I", blob, 20)[0] == (220 if linux else 249), "Unexpected pcap")
    pos, pending, transactions = 24, None, []
    while pos < len(blob):
        size = struct.unpack_from("<I", blob, pos + 8)[0]
        packet = blob[pos + 16:pos + 16 + size]
        require(len(packet) == size, "Incomplete pcap frame")
        pos += 16 + size
        if linux:
            if packet[9] != 3 or packet[11] != 18 or packet[12:14] != b"\x01\0":
                continue
            ep, data = packet[10], packet[64:]
            if packet[8] != (ord("C") if ep & 0x80 else ord("S")):
                continue
        else:
            if packet[22] != 3 or struct.unpack_from("<H", packet, 19)[0] != 7:
                continue
            ep, data = packet[21], packet[struct.unpack_from("<H", packet)[0]:]
        if not data or ep not in (0x02, 0x82):
            continue
        if ep == 0x02 and len(data) == 31 and data.startswith(b"USBC"):
            require(pending is None, "Overlapping BOT commands")
            pending = (data, bytearray())
        elif ep == 0x82 and len(data) == 13 and data.startswith(b"USBS"):
            require(pending is not None and data[4:8] == pending[0][4:8] and data[8:] == bytes(5),
                    "Bad BOT tag, residue or status")
            cbw, body = pending
            require(len(body) == int.from_bytes(cbw[8:12], "little"), "Incomplete BOT data")
            op, cdb = cbw[15], cbw[15:25]
            if op in (0x28, 0x2A):
                lba = int.from_bytes(cdb[2:6], "big")
                blocks = int.from_bytes(cdb[7:9], "big")
                require(len(body) == blocks * SECTOR and lba + blocks <= MEDIA_SECTORS, "Bad extent")
                transactions.append(("READ" if op == 0x28 else "WRITE", lba, bytes(body)))
            pending = None
        else:
            require(pending is not None and (ep & 0x80) == (pending[0][12] & 0x80), "Unexpected BOT data")
            pending[1].extend(data)
    require(pending is None, "Unfinished BOT command")
    return transactions


def sectors(lba, data):
    return {lba + i // SECTOR: data[i:i+SECTOR] for i in range(0, len(data), SECTOR)}


def references(base):
    linux, windows = capture(base, LINUX, True), capture(base, WIN, False)
    observed, writes = {}, []
    for op, lba, payload in linux:
        if op == "READ":
            require(not writes, "Unexpected read after payload write")
            observed.update(sectors(lba, payload))
        elif lba != 0:  # LBA 0 was written by the host during mount, before cp.
            writes.append((lba, payload))
    fat_boot = observed[0]
    require(int.from_bytes(fat_boot[11:13], "little") == SECTOR and
            int.from_bytes(fat_boot[19:21], "little") == 123, "Unexpected BPB")
    hosts = {"Linux": writes, "Windows": [(l, b) for op, l, b in windows if op == "WRITE"]}
    final = {}
    for host, tx in hosts.items():
        ref = {}
        for lba, payload in tx:
            ref.update(sectors(lba, payload))
        require(set(ref) == {1, 2, 3, *range(10, 23)}, f"Unexpected {host} reference extents")
        final[host] = ref
    require(final["Windows"][1] == final["Linux"][1] == final["Linux"][2] == final["Windows"][2],
            "Captured final FATs disagree")
    body = b"".join(final["Linux"][i] for i in range(10, 23))
    require(body == b"".join(final["Windows"][i] for i in range(10, 23)) and not any(body[51188:]),
            "Host data/padding mismatch")
    firmware = body[:51188]
    require(hashlib.sha256(firmware).hexdigest() == BIN_SHA, "Capture contains wrong firmware")
    return observed, hosts, final, firmware


def intervals(blocks):
    result = []
    for n in sorted(set(blocks)):
        if result and n == result[-1][-1] + 1:
            result[-1][1] = n
        else:
            result.append([n, n])
    return ",".join(str(a) if a == b else f"{a}-{b}" for a, b in result) or "none"


def summary(events):
    return " ".join(f"{lba}+{count}" for lba, count in events)


def reconstructed_baseline(known, fill):
    seed = sectors(0, bytes([fill]) * (SECTOR * MEDIA_SECTORS))
    seed.update(known)
    seed[2] = seed[1]  # Reconstructed mirror, NOT a direct baseline read of LBA 2.
    return seed


def compare(probe, folder, known, host_writes, final, firmware, fill):
    seed = reconstructed_baseline(known, fill)
    baseline = b"".join(seed[i] for i in range(MEDIA_SECTORS))
    source, output, binfile = folder/"baseline.img", folder/"result.img", folder/NAME
    source.write_bytes(baseline)
    binfile.write_bytes(firmware)
    command = [str(probe), "--image", str(source), "--firmware", str(binfile), "--output", str(output)]
    result = subprocess.run(command, check=True, capture_output=True, text=True, timeout=60)
    require(source.read_bytes() == baseline and binfile.read_bytes() == firmware,
            "Probe modified an original input instead of its memory image")
    events = [(op, int(lba), int(count)) for op, lba, count in
              re.findall(r"^(READ|WRITE) LBA=(\d+) blocks=(\d+)\b", result.stdout, flags=re.M)]
    writes = [(l, n) for op, l, n in events if op == "WRITE"]
    require(writes and any(op == "READ" for op, _, _ in events), "Probe must report READ and WRITE trace")
    known_inputs, read_unseen = set(known), set()
    for op, lba, count in events:
        require(count > 0 and lba + count <= MEDIA_SECTORS, "I/O outside real capacity")
        touched = set(range(lba, lba + count))
        if op == "READ":
            read_unseen.update(touched - known_inputs)
        else:
            known_inputs.update(touched)
    actual = sectors(0, output.read_bytes())
    require(set(actual) == set(seed) and len(actual[MEDIA_SECTORS-1]) == SECTOR, "Output size differs")
    changed = {l for l in seed if seed[l] != actual[l]}
    touched = {l for a, n in writes for l in range(a, a+n)}
    reference = final["Linux"]
    unexpected = (changed | touched) - set(reference)
    checks = {"no pre-write reads from unobserved sectors": not read_unseen,
              "no writes outside captured copy extent": not unexpected,
              "all reference sectors written": touched == set(reference),
              "all changes traced": not (changed-touched)}
    print(f"\nfill=0x{fill:02X}: prototype writes (LBA+count): {summary(writes)}")
    print(f"  reads relying on unobserved baseline sectors before first overwrite: {intervals(read_unseen)}")
    print(f"  sectors touched or changed outside captured copy extents: {intervals(unexpected)}")
    payload = b"".join(actual[i] for i in range(10, 23))
    checks["firmware plus padding identical"] = payload == firmware.ljust(13 * SECTOR, b"\0")
    checks["both complete FAT copies identical to reference"] = all(actual[i] == reference[i] for i in (1, 2))
    print(f"  file bytes match: {payload[:len(firmware)] == firmware}; zero padding matches: "
          f"{not any(payload[len(firmware):])}; both FATs exact: {all(actual[i] == reference[i] for i in (1,2))}")
    # The independent reader follows the *actual* FAT/filename in the output,
    # rather than assuming the NS58 reference cluster placement to find the BIN.
    mcopy = shutil.which("mcopy")
    if mcopy:
        readback = subprocess.run([mcopy, "-i", str(output), "::/"+NAME, "-"],
                                  capture_output=True, timeout=15)
        require(readback.returncode == 0 and readback.stdout == firmware,
                "mtools could not recover the exact firmware by long filename")
        print(f"  independent mtools recovery by long filename: {len(readback.stdout)} bytes, exact")
    else:
        print("  independent mtools recovery: skipped (mcopy not installed)")
    for host, ref in final.items():
        root = actual[3]
        diffs = {i for i, (a,b) in enumerate(zip(root, ref[3])) if a != b}
        # Only DATE/TIME fields of the new short entry (root offset 192).
        stamp = {192+i for i in (*range(13,20), *range(22,26))}
        alias = root[192:203].decode("ascii", errors="backslashreplace")
        checks[f"{host} root matches (except firmware timestamps)"] = not (diffs-stamp)
        checks[f"{host} unrelated root bytes preserved"] = root[:128]+root[224:] == seed[3][:128]+seed[3][224:]
        print(f"  {host} root: timestamp deltas {intervals(diffs & stamp)}; all other deltas "
              f"{intervals(diffs-stamp)}; two VFAT LFN entries exact: {root[128:192] == ref[3][128:192]}; "
              f"short alias: {alias!r} (reference {ref[3][192:203].decode('ascii')!r}); "
              f"unrelated root bytes preserved: {root[:128]+root[224:] == seed[3][:128]+seed[3][224:]}")
        expect_schedule = [(l, len(b)//SECTOR) for l,b in host_writes[host]]
        print(f"  same WRITE range sequence as {host}: {writes == expect_schedule}")
    return writes, {l: actual[l] for l in touched}, [name for name, passed in checks.items() if not passed]


def compare_ns58_plan(probe, folder, known, linux_writes, firmware, fill):
    seed = reconstructed_baseline(known, fill)
    baseline = b"".join(seed[i] for i in range(APP_SECTORS))
    source, output, binfile = folder/"app-baseline.img", folder/"app-result.img", folder/NAME
    source.write_bytes(baseline)
    binfile.write_bytes(firmware)
    command = [str(probe), "--compare-ns58-plan", "--image", str(source), "--firmware", str(binfile),
               "--output", str(output)]
    result = subprocess.run(command, check=True, capture_output=True, text=True, timeout=60)
    require(source.read_bytes() == baseline and binfile.read_bytes() == firmware,
            "Integrated probe modified an original input")
    lines = result.stdout.splitlines()
    require(lines.count("NS58 PLANS IDENTICAL") == 1, "Missing exact legacy-planner comparison")
    records = []
    for line in lines:
        if line.startswith("NS58 WRITE "):
            match = re.fullmatch(r"NS58 WRITE LBA=(\d+) blocks=(\d+) bytes=(\d+) SHA256=([0-9a-f]{64})", line)
            require(match, f"Unrecognized NS58 write record: {line}")
            lba, blocks, length, digest = match.groups()
            records.append((int(lba), int(blocks), int(length), digest))
    expected_extents = [(lba, len(buf)//SECTOR, len(buf)) for lba, buf in linux_writes]
    require([r[:3] for r in records] == expected_extents, "App write order or extents differ from captured Linux")

    updated = output.read_bytes()
    require(len(updated) == len(baseline), "Expected just the app's 23-sector read window")
    expected_image = bytearray(baseline)
    for (lba, blocks, length, digest), (_, captured) in zip(records, linux_writes):
        start = lba * SECTOR
        actual = updated[start:start+length]
        require(hashlib.sha256(actual).hexdigest() == digest, f"Reported digest does not match LBA {lba}")
        # The real Linux write used its actual wall clock. Substitute only the
        # pinned comparison clock's timestamp fields in the new short entry.
        wanted = bytearray(captured)
        if lba <= ROOT_LBA < lba + blocks:
            root_entry = (ROOT_LBA - lba) * SECTOR + SHORT_ENTRY
            date = ((2025 - 1980) << 9 | 1 << 5 | 1).to_bytes(2, "little")
            wanted[root_entry+13:root_entry+20] = bytes(3) + date + date
            wanted[root_entry+22:root_entry+26] = bytes(2) + date
        require(actual == wanted, f"App write at LBA {lba} differs from the capture normalized to the test clock")
        expected_image[start:start+length] = wanted
    require(updated == expected_image, "Changes outside the two app write extents")

    print(f"fill=0x{fill:02X}: integrated planner matches both legacy buffers byte-for-byte")
    for lba, blocks, length, digest in records:
        print(f"  WRITE LBA={lba} blocks={blocks} bytes={length} SHA256={digest}")
    print("  Both ordered writes match captured Linux after timestamp alignment; "
          "last-access date matches the app's test clock; no out-of-extent changes.")
    return records


def check_ns58_plan_rejections(probe, folder, known, firmware):
    seed = reconstructed_baseline(known, 0)
    baseline = b"".join(seed[i] for i in range(APP_SECTORS))
    divergent = bytearray(baseline)
    # A different but plausible FAT allocation. Keep the two FATs identical,
    # and let FatFs pick cluster 4 where the original planner insists on 5.
    for fat_lba in (1, 2):
        offset = fat_lba * SECTOR + 6  # FAT12 packed entry for even cluster 4.
        require(divergent[offset] | (divergent[offset+1] & 0x0f) != 0,
                "Capture did not have occupied cluster 4")
        divergent[offset] = 0
        divergent[offset+1] &= 0xf0  # Preserve the neighboring cluster entry.

    binfile = folder/NAME
    binfile.write_bytes(firmware)
    for case, image in (("truncated", baseline[:-SECTOR]), ("divergent-allocation", divergent)):
        source, output = folder/f"{case}-baseline.img", folder/f"{case}-result.img"
        source.write_bytes(image)
        result = subprocess.run([str(probe), "--compare-ns58-plan", "--image", str(source),
                                 "--firmware", str(binfile), "--output", str(output)],
                                capture_output=True, text=True, timeout=60)
        require(result.returncode != 0 and not output.exists() and
                not any(line.startswith("NS58 WRITE ") or line == "NS58 PLANS IDENTICAL"
                        for line in result.stdout.splitlines()),
                f"Integrated probe did not reject {case} without proposing writes")
        require(source.read_bytes() == image and binfile.read_bytes() == firmware,
                f"Integrated probe modified an input while rejecting {case}")
        print(f"Rejected {case} baseline before publishing a plan.")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--captures", required=True, type=Path, help="local private outputs folder")
    group = p.add_mutually_exclusive_group(required=True)
    group.add_argument("--probe", type=Path, help="trusted built fatfs-copy-probe executable")
    group.add_argument("--references-only", action="store_true")
    p.add_argument("--compare-ns58-plan", action="store_true",
                   help="also run the integrated, two-write NS58 planner comparison")
    args = p.parse_args()
    if args.compare_ns58_plan and not args.probe:
        p.error("--compare-ns58-plan requires --probe")
    known, host_writes, final, firmware = references(args.captures)
    print(f"Real pre-copy READ sectors: {intervals(known)}; mirror inferred: 2; synthetic fill: "
          f"{intervals(set(range(MEDIA_SECTORS))-set(known)-{2})}")
    for host, records in host_writes.items():
        print(f"{host} captured WRITE ranges during copy: {summary([(l,len(b)//SECTOR) for l,b in records])}")
    if args.probe:
        outs = []
        for fill in (0, 0xA5):
            with tempfile.TemporaryDirectory(prefix="ns58-fatfs-oracle-") as temp:
                outs.append(compare(args.probe.resolve(), Path(temp), known, host_writes, final, firmware, fill))
        same = outs[0][:2] == outs[1][:2]
        print(f"\nTwo fills produced equal schedules and final bytes on all written sectors: {same}")
        print("Image evidence only. Ranges are library requests, not USB packets; no hardware trigger tested.")
        failures = set(outs[0][2] + outs[1][2])
        if not same:
            failures.add("two seed fills give different schedules or written bytes")
        require(not failures, "Comparison failed: " + "; ".join(sorted(failures)))
        if args.compare_ns58_plan:
            app_writes = []
            for fill in (0, 0xA5):
                with tempfile.TemporaryDirectory(prefix="ns58-app-planner-oracle-") as temp:
                    app_writes.append(compare_ns58_plan(args.probe.resolve(), Path(temp), known,
                                                         host_writes["Linux"], firmware, fill))
            require(app_writes[0] == app_writes[1], "Integrated planner depends on unseen sector fill")
            with tempfile.TemporaryDirectory(prefix="ns58-app-planner-negative-") as temp:
                check_ns58_plan_rejections(args.probe.resolve(), Path(temp), known, firmware)
            print("Integrated NS58 planner comparison passed for both fills. No USB commands issued.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as exc:
        raise SystemExit(f"Probe failed ({exc.returncode}): {exc.stdout}\n{exc.stderr}") from exc
    except (ValueError, OSError, subprocess.TimeoutExpired) as exc:
        raise SystemExit(str(exc)) from exc
