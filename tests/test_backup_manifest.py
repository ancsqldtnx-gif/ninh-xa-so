import json
import tempfile
import unittest
from pathlib import Path

from scripts.data_protection.backup_manifest import build_manifest, verify_manifest, write_manifest


class BackupManifestTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        (self.root / "database").mkdir()
        (self.root / "storage" / "private-bucket").mkdir(parents=True)
        (self.root / "database" / "schema.sql").write_text("-- fake schema only\n", encoding="utf-8")
        (self.root / "storage" / "private-bucket" / "sample.txt").write_text("FAKE DATA", encoding="utf-8")

    def tearDown(self):
        self.temp.cleanup()

    def test_create_and_verify(self):
        manifest_path = self.root / "backup-manifest.json"
        manifest = write_manifest(self.root, manifest_path)
        self.assertEqual(manifest["file_count"], 2)
        self.assertEqual(verify_manifest(self.root, manifest_path), [])

    def test_detects_tampered_file(self):
        manifest_path = self.root / "backup-manifest.json"
        write_manifest(self.root, manifest_path)
        (self.root / "storage" / "private-bucket" / "sample.txt").write_text("CHANGED", encoding="utf-8")
        errors = verify_manifest(self.root, manifest_path)
        self.assertTrue(any("Size mismatch" in error or "Checksum mismatch" in error for error in errors))

    def test_detects_unlisted_file(self):
        manifest_path = self.root / "backup-manifest.json"
        write_manifest(self.root, manifest_path)
        (self.root / "unexpected.bin").write_bytes(b"extra")
        errors = verify_manifest(self.root, manifest_path)
        self.assertIn("Unlisted file: unexpected.bin", errors)

    def test_rejects_path_traversal(self):
        manifest_path = self.root / "backup-manifest.json"
        payload = {
            "manifest_version": 1,
            "algorithm": "SHA-256",
            "files": [{"path": "../outside", "size_bytes": 0, "sha256": "0" * 64}],
        }
        manifest_path.write_text(json.dumps(payload), encoding="utf-8")
        errors = verify_manifest(self.root, manifest_path)
        self.assertTrue(any("Unsafe path" in error for error in errors))

    def test_manifest_is_deterministically_sorted(self):
        manifest = build_manifest(self.root)
        paths = [entry["path"] for entry in manifest["files"]]
        self.assertEqual(paths, sorted(paths))


if __name__ == "__main__":
    unittest.main()
