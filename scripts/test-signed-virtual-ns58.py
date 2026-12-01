#!/usr/bin/env python3
"""Replay private NS58 captures against the signed app's virtual Debug mode.

The selected executable receives only a fixed-size stdin fixture and runs in
the explicitly selected virtual mode. No mounted drives or USB APIs are used
by this harness. The captures are read-only and no fixture is saved to disk.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import runpy
import subprocess
import sys


CASES = ("success", "read-error", "short-read", "bad-firmware",
         "divergent-allocation", "write1-error", "write2-error")
FILLS = (0, 0xA5)
ORACLE = runpy.run_path(str(Path(__file__).with_name("compare-fatfs-capture.py")))
SECTOR = ORACLE["SECTOR"]
APP_SECTORS = ORACLE["APP_SECTORS"]
ROOT_LBA = ORACLE["ROOT_LBA"]
SHORT_ENTRY = ORACLE["SHORT_ENTRY"]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def signing(app):
    """Verify the candidate before ever running it."""
    require(app.is_dir() and app.suffix == ".app", "Provide the signed .app bundle, not an executable")
    binary = app / "Contents" / "MacOS" / "GuliKit Updater"
    profile = app / "Contents" / "embedded.provisionprofile"
    require(binary.is_file() and profile.is_file(), "Expected binary and embedded provisioning profile")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)],
                   check=True, capture_output=True, text=True, timeout=15)
    details = subprocess.run(["/usr/bin/codesign", "--display", "--verbose=2", str(app)],
                             check=True, capture_output=True, text=True, timeout=15).stderr.splitlines()
    team = next((line.partition("=")[2] for line in details if line.startswith("TeamIdentifier=")), "")
    require("Identifier=net.qays.ControllerFirmwareUtility" in details and team not in ("", "not set") and
            any(line.startswith("Authority=Apple Development:") for line in details),
            "Expected the project’s Apple Development-signed app")
    return binary, team


def replay_baseline(known, fill, case):
    seed = ORACLE["reconstructed_baseline"](known, fill)
    baseline = bytearray(b"".join(seed[i] for i in range(APP_SECTORS)))
    if case == "divergent-allocation":
        # FAT12 cluster 4 is initially occupied. Free it on both copies to
        # provoke an earlier FatFs placement without failing the old parser.
        for fat_lba in (1, 2):
            entry = fat_lba * SECTOR + 6
            require(baseline[entry] | (baseline[entry + 1] & 0x0f),
                    "Expected occupied cluster 4 in archived baseline")
            baseline[entry] = 0
            baseline[entry + 1] &= 0xf0
    return bytes(baseline)


def expected_writes(linux_writes):
    """Use captured bytes; replace only FAT short-entry timestamps as spec'd."""
    expected = []
    for lba, raw in linux_writes:
        blocks = len(raw) // SECTOR
        buf = bytearray(raw)
        if lba <= ROOT_LBA < lba + blocks:
            entry = (ROOT_LBA - lba) * SECTOR + SHORT_ENTRY
            date = ((2025 - 1980) << 9 | 1 << 5 | 1).to_bytes(2, "little")
            buf[entry+13:entry+20] = bytes(3) + date + date
            buf[entry+22:entry+26] = bytes(2) + date
        expected.append((lba, bytes(buf)))
    require([(lba, len(buf)) for lba, buf in expected] == [(10, 53248), (1, 12288)],
            "Unexpected order or extent in pinned Linux capture")
    return expected


def validate(case, result, baseline, writes):
    success = case == "success"
    require(result.returncode == (0 if success else 2),
            f"unexpected process exit {result.returncode}: {result.stderr.strip()}")
    events = [json.loads(line) for line in result.stdout.splitlines()]
    require(events and all(isinstance(e, dict) and isinstance(e.get("phase"), str) for e in events),
            "expected a JSON object with a phase on each stdout line")
    prefix, callbacks = [], []
    for e in events:
        if e["phase"] in ("fatfs-read", "fatfs-write", "fatfs-sync"):
            require(prefix and prefix[-1]["phase"] == "plan-start", "FatFs callback outside planning")
            if e["phase"] != "fatfs-sync":
                lba, blocks = e.get("lba"), e.get("blocks")
                require(type(lba) is int and type(blocks) is int and 0 <= lba and 0 < blocks <= APP_SECTORS-lba,
                        f"out-of-window FatFs operation: {e}")
            callbacks.append(e)
        else:
            prefix.append(e)
    phases = [e["phase"] for e in prefix]
    expected = ["virtual-start", "read-start"]
    if case == "read-error":
        expected.append("read-failed")
    else:
        expected += ["read-return", "plan-start"]
        if case in ("short-read", "bad-firmware", "divergent-allocation"):
            expected.append("plan-failed")
        elif case == "write1-error":
            expected += ["plan-verified", "write-start", "write-failed"]
        elif case == "write2-error":
            expected += ["plan-verified", "write-start", "write-ack", "write-start", "write-failed"]
        else:
            expected += ["plan-verified", "write-start", "write-ack", "write-start", "write-ack",
                         "transfer-acknowledged", "virtual-image"]
    expected.append("virtual-result")
    require(phases == expected, f"unexpected event sequence: {phases}")
    require(prefix[0].get("detail") == case and prefix[-1].get("detail") == ("success" if success else "rejected"),
            "wrong virtual start or terminal outcome")
    require((prefix[1].get("lba"), prefix[1].get("blocks"), prefix[1].get("bytes"))
            == (0, APP_SECTORS, APP_SECTORS * SECTOR), "wrong transport read offset/count")
    timed_events = events[1:-2] if success else events[1:-1]
    timings = [e.get("elapsedMicroseconds") for e in timed_events]
    require(all(type(t) is int and t >= 0 for t in timings) and timings == sorted(timings),
            "missing, non-monotonic, or malformed transaction timestamps")
    if "read-return" in phases:
        event = prefix[phases.index("read-return")]
        returned = baseline[:-SECTOR] if case == "short-read" else baseline
        require((event.get("lba"), event.get("blocks"), event.get("bytes"), event.get("sha256"))
                == (0, len(returned)//SECTOR, len(returned), sha(returned)),
                "virtual transport supplied unexpected baseline bytes")
    attempted = [e for e in prefix if e["phase"] == "write-start"]
    outcomes = [e for e in prefix if e["phase"] in ("write-ack", "write-failed")]
    for e, (lba, raw) in [*zip(attempted, writes), *zip(outcomes, writes)]:
        require((e.get("lba"), e.get("blocks"), e.get("bytes"), e.get("sha256")) ==
                (lba, len(raw)//SECTOR, len(raw), sha(raw)),
                f"unexpected write extent or digest: {e}")
    if not success:
        expected_reason = {
            "read-error": "injectedRead",
            "short-read": "requires the exact 23-sector read window",
            "bad-firmware": "firmware SHA-256",
            "divergent-allocation": "differs outside the timestamp fields",
            "write1-error": "injectedWrite",
            "write2-error": "injectedWrite",
        }
        require(expected_reason[case] in prefix[-2].get("detail", ""),
                f"failure occurred for an unexpected reason: {prefix[-2]}")
    # Callback writes are instrumentation inside the RAM disk. These are not
    # the physical command count or substitute for the two writes above.
    actual_memory_writes = [(e["lba"], e["blocks"]) for e in callbacks if e["phase"] == "fatfs-write"]
    if attempted:
        expected_memory_writes = [(3, 1)] + [(i, 1) for i in range(10, 23)] + [(1, 1), (2, 1), (3, 1)]
        require(actual_memory_writes == expected_memory_writes, "unexpected pinned FatFs callback sequence")
        require(any(e["phase"] == "fatfs-read" for e in callbacks) and
                sum(e["phase"] == "fatfs-sync" for e in callbacks) == 1,
                "missing FatFs read or cache barrier")
    elif case == "divergent-allocation":
        require(actual_memory_writes and actual_memory_writes[0] == (3, 1) and (9, 1) in actual_memory_writes,
                "divergence did not reach alternate FatFs allocation")
    else:
        require(not callbacks, "a rejected preflight unexpectedly called FatFs")
    if success:
        expected_image = bytearray(baseline)
        for lba, raw in writes:
            offset = lba * SECTOR
            expected_image[offset:offset+len(raw)] = raw
        event = prefix[-2]
        require((event.get("bytes"), event.get("sha256")) == (len(expected_image), sha(expected_image)),
                "final simulated disk doesn't equal independent overlay of the two capture-backed writes")
    return events


def validate_entry_guards(binary, framing):
    checks = [
        ("unknown-scenario", ["unrecognized"], b"", [], "Usage:"),
        ("missing-scenario", [], b"", [], "Usage:"),
        ("short-input", ["success"], framing[:-1], ["virtual-start"], "Expected exactly"),
        ("extra-input", ["success"], framing + b"\0", ["virtual-start"], "Expected exactly"),
    ]
    results = []
    for name, args, data, phases, error in checks:
        # Even intentionally malformed requests always retain the explicit
        # virtual switch, so a diagnostic run cannot take the normal UI route.
        result = subprocess.run([str(binary), "--virtual-ns58", *args], input=data,
                                capture_output=True, timeout=30, check=False)
        events = [json.loads(line) for line in result.stdout.splitlines()]
        stderr = result.stderr.decode(errors="replace")
        require(result.returncode == 64 and error in stderr and [e.get("phase") for e in events] == phases,
                f"{name}: malformed virtual invocation was not refused before transaction start")
        results.append({"case": name, "exitCode": result.returncode, "events": events, "diagnostic": stderr.strip()})
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path, help="path to the trusted local signed Debug .app")
    parser.add_argument("--captures", required=True, type=Path, help="directory containing the pinned captures")
    parser.add_argument("--case", choices=CASES, action="append", help="run only the listed cases (repeatable)")
    parser.add_argument("--json", action="store_true", help="print a single JSON report including the full trace")
    args = parser.parse_args()

    binary, team = signing(args.app.resolve())
    known, hosts, _, firmware = ORACLE["references"](args.captures)
    expected = expected_writes(hosts["Linux"])
    guards = validate_entry_guards(binary, replay_baseline(known, 0, "success") + firmware)
    runs = []
    for fill in FILLS:
        for case in dict.fromkeys(args.case or CASES):
            baseline = replay_baseline(known, fill, case)
            candidate = firmware
            if case == "bad-firmware":
                candidate = bytes([firmware[0] ^ 1]) + firmware[1:]
            result = subprocess.run([str(binary), "--virtual-ns58", case], input=baseline + candidate,
                                    capture_output=True, timeout=30, check=False)
            try:
                events = validate(case, result, baseline, expected)
            except (TypeError, ValueError) as error:
                raise ValueError(f"fill={fill:#04x}, {case}: {error}\n{result.stdout.decode(errors='replace')}") from error
            runs.append({"fill": f"0x{fill:02x}", "case": case, "exitCode": result.returncode, "events": events})
    report = {"app": str(args.app.resolve()), "teamIdentifier": team, "binarySHA256": sha(binary.read_bytes()),
              "expectedWrites": [{"lba": lba, "bytes": len(raw), "sha256": sha(raw)} for lba, raw in expected],
              "entryGuards": guards, "runs": runs}
    debug_dylib = binary.with_suffix(".debug.dylib")
    if debug_dylib.is_file():
        report["debugDylibSHA256"] = sha(debug_dylib.read_bytes())
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(f"Strict signature verified for Apple Development team {team}")
        print(f"{len(guards)} malformed virtual invocations stopped before starting a transaction")
        for run in runs:
            events = run["events"]
            attempts = sum(e["phase"] == "write-start" for e in events)
            acks = sum(e["phase"] == "write-ack" for e in events)
            memory_writes = sum(e["phase"] == "fatfs-write" for e in events)
            print(f'{run["fill"]} {run["case"]}: PASS; '
                  f'{memory_writes} FatFs RAM callbacks, {attempts} virtual writes attempted, {acks} acknowledged')
        print(f"{len(runs)} virtual replays passed; no physical detach or flashing was exercised.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
