"""Use synthetic records and temporary files only."""
import hashlib
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import export_capture as exporter


class ExportTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir=Path(__file__).parent)
        self.addCleanup(tmp.cleanup)
        self.dest = Path(tmp.name)
        self.image = b"MSWIM\0\0\0" + bytes(range(256)) * 20
        self.sha = hashlib.sha256(self.image).hexdigest()
        self.files = {exporter.WIM: self.image, "Capture.log": b"done\n",
                      exporter.MANIFEST: f"SHA256\r\n{self.sha.upper()}\r\n".encode("utf-16")}
        self.fs = Mock(volume_name="STAGE15")
        folder = self.fs.mft.get.return_value
        folder.is_reparse_point.return_value = False
        folder.is_dir.return_value = True
        folder.get.side_effect = self.lookup

    def lookup(self, name):
        if name not in self.files:
            raise FileNotFoundError(name)
        data = self.files[name]
        record = Mock()
        record.is_reparse_point.return_value = False
        record.is_file.return_value = True
        record.size.return_value = len(data)
        record.open.side_effect = lambda: io.BytesIO(data)
        return record

    @patch.object(exporter, "CHUNK", 512)
    def test_export_and_preserve_existing(self):
        results = exporter._export_ntfs(self.fs, self.dest)
        self.assertEqual(results[exporter.WIM], {"bytes": len(self.image), "sha256": self.sha})
        self.assertEqual({p.name: p.read_bytes() for p in self.dest.iterdir()}, self.files)
        self.files = {exporter.WIM: self.image + b"changed"}
        self.assertRaises(FileExistsError, exporter._export_ntfs, self.fs, self.dest)
        self.assertEqual((self.dest / exporter.WIM).read_bytes(), self.image)

    def test_optional_files(self):
        self.files = {exporter.WIM: self.image}
        exporter._export_ntfs(self.fs, self.dest)
        self.assertEqual(list(self.dest.iterdir()), [self.dest / exporter.WIM])

    def test_invalid_export_leaves_nothing(self):
        for invalid in ({exporter.MANIFEST: b"0"*64}, {exporter.MANIFEST: b"missing"},
                        {exporter.WIM: bytes(300)}, {exporter.WIM: b"MSWIM\0\0\0"}):
            with patch.dict(self.files, invalid):
                self.assertRaises(ValueError, exporter._export_ntfs, self.fs, self.dest)
                self.assertEqual(list(self.dest.iterdir()), [])
        self.fs.volume_name = "OTHER"
        self.assertRaises(ValueError, exporter._export_ntfs, self.fs, self.dest)
        self.assertEqual(list(self.dest.iterdir()), [])

    def test_competing_file_is_not_overwritten(self):
        target = self.dest / exporter.WIM
        self.files = {exporter.WIM: self.image}
        copy = exporter._copy

        def competing_writer(*args):
            target.write_bytes(b"keep")
            return copy(*args)

        with patch.object(exporter, "_copy", competing_writer):
            self.assertRaises(FileExistsError, exporter._export_ntfs, self.fs, self.dest)
        self.assertEqual(list(self.dest.iterdir()), [target])
        self.assertEqual(target.read_bytes(), b"keep")


if __name__ == "__main__":
    unittest.main()
