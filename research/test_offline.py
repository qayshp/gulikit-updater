"""Synthetic, device-free tests. Run from the repository root with unittest discover."""
import hashlib
import struct
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from check_inventory import check_zip
from inspect_snapshot import inspect, saved_prefix


def prefix(sector=4096, reserved=1, entries=512, total=123, fatsz=1):
    data = bytearray(65536)
    struct.pack_into("<HBHBHHBH", data, 11, sector, 1, reserved, 2, entries, total, 0xf8, fatsz)
    data[510:512] = b"\x55\xaa"
    return data


class SnapshotTests(unittest.TestCase):
    def test_ns58_geometry_keeps_capacity_separate(self):
        data = prefix()
        root = 3 * 4096
        data[root:root + 12] = b"GuliKit 3.7\x08"
        data[root + 32:root + 44] = b"other entry\x0f"
        result = inspect(data, 119 * 4096)
        self.assertEqual(result["fat_type_by_cluster_count"], "FAT12")
        self.assertEqual(result["root_label_candidates"], ["GuliKit 3.7"])
        self.assertEqual(result["declared_minus_media_sectors"], 4)
        self.assertEqual(result["first_data_sector"], 7)
        self.assertNotIn("reported_media_sectors", inspect(data))

    def test_partial_fat16_root_is_not_empty(self):
        result = inspect(prefix(sector=512, total=20000, fatsz=80))
        self.assertEqual(result["fat_type_by_cluster_count"], "FAT16")
        self.assertIn("beyond saved prefix", result["root_status"])
        self.assertNotIn("root_label_candidates", result)

    def test_fat32_geometry_only(self):
        data = prefix(512, 32, 0, 0, 0)
        struct.pack_into("<II", data, 32, 100000, 800)
        struct.pack_into("<I", data, 44, 2)
        result = inspect(data)
        self.assertEqual(result["fat_type_by_cluster_count"], "FAT32")
        self.assertIn("not traversed", result["root_status"])

    def test_inconsistent_geometry_is_rejected(self):
        for data in (bytes(512), prefix(total=10000), prefix(sector=300)):
            with self.assertRaises(ValueError):
                inspect(data)
        with self.assertRaises(ValueError):
            inspect(prefix(), 123)

    def test_bounded_regular_files_only(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "sample.img"
            path.write_bytes(prefix() + bytes(4096))
            self.assertEqual(len(saved_prefix(path)), 65536)
            link = path.with_suffix(".link")
            link.symlink_to(path)
            for invalid in (link, Path(folder)):
                with self.assertRaises(ValueError):
                    saved_prefix(invalid)


class InventoryTests(unittest.TestCase):
    def test_identical_archive_under_two_names(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "example.zip"
            with ZipFile(path, "w") as archive:
                archive.writestr("sample.bin", b"abc")
            row = dict(archive_sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                       member="sample.bin", bytes="3", member_sha256=hashlib.sha256(b"abc").hexdigest())
            first = dict(row, set="local", archive="first.zip")
            second = dict(row, set="index", archive="second.zip")
            check_zip(path, [first, second])
            with self.assertRaises(ValueError):
                check_zip(path, [first, dict(second, bytes="2")])
            with self.assertRaises(ValueError):
                check_zip(path, [])
