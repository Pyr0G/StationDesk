"""Synthetic standalone images only, with no external dependencies."""
import io
from pathlib import Path
import struct
import tempfile
import unittest
import uuid
import zlib

from vdi_reader import Vdi, PartitionStream, gpt_partitions, read_gpt


def fixture(dynamic=True, ss=512):
    n = 256
    raw = bytearray(ss*n)
    entries = bytearray(128*128)
    struct.pack_into('<16s16sQQQ72s', entries, 0, uuid.uuid4().bytes_le,
                     uuid.uuid4().bytes_le, 40, 199, 0, 'Windows'.encode('utf-16le'))
    disk_id = uuid.uuid4().bytes_le
    for lba, peer, entry_lba in [(1,n-1,2), (n-1,1,n-1-len(entries)//ss)]:
        h = bytearray(struct.pack('<8sIIIIQQQQ16sQIII', b'EFI PART', 0x10000, 92,
                                  0, 0, lba, peer, 34, n-34, disk_id, entry_lba,
                                  128, 128, zlib.crc32(entries)))
        struct.pack_into('<I', h, 16, zlib.crc32(h))
        raw[lba*ss:lba*ss+len(h)] = h
        raw[entry_lba*ss:entry_lba*ss+len(entries)] = entries
    raw[40*ss:40*ss+8] = b'TESTNTFS'
    raw[64*ss-8:64*ss] = b'BEFORE!!'
    raw[80*ss:80*ss+8] = b'AFTER!!!'
    bs = 8*ss
    holes = {8: 0xffffffff, 9: 0xfffffffe} if dynamic else {}
    image = bytearray(2*ss)
    count = len(raw)//bs
    struct.pack_into('<4I', image, 64, 0xBEDA107F, 0x10001, 400, 1 if dynamic else 2)
    struct.pack_into('<II', image, 340, ss, 2*ss)
    struct.pack_into('<I', image, 360, ss)
    struct.pack_into('<QIIII', image, 368, len(raw), bs, 0, count, count-len(holes))
    for logical in reversed(range(count)):
        physical = (len(image)-2*ss)//bs
        struct.pack_into('<I', image, ss+4*logical, holes.get(logical, physical))
        if logical not in holes:
            image.extend(raw[logical*bs:(logical+1)*bs])
    return image, raw


class TestVdi(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir='.')
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name)/'synthetic.vdi'

    def test_roundtrip(self):
        for ss in (512,4096):
            for dynamic in (True,False):
                image, raw = fixture(dynamic, ss)
                self.path.write_bytes(image)
                with Vdi(self.path) as disk:
                    self.assertFalse(disk.writable())
                    self.assertEqual(disk.read(), raw)
                    self.assertEqual(disk.read(4), b'')
                    self.assertEqual(disk.seek(-5, 2), len(raw)-5)
                    self.assertEqual(disk.seek(-1, 1), len(raw)-6)
                    self.assertEqual(disk.read(8), raw[-6:])
                    disk.seek(17)
                    disk_id, parts = read_gpt(disk)
                    self.assertEqual(disk.tell(), 17)
                    self.assertEqual(disk_id.bytes_le, raw[ss+56:ss+72])
                    self.assertEqual(parts[0].guid.bytes_le, raw[2*ss+16:2*ss+32])
                    self.assertEqual(parts, gpt_partitions(disk))
                    part, = parts
                    self.assertEqual(disk.tell(), 17)
                    self.assertEqual((part.name, part.index, part.start, part.size),
                                     ('Windows', 1, 40*ss, 160*ss))
                    with io.BufferedReader(PartitionStream(disk, part)) as p:
                        self.assertEqual(p.read(8), b'TESTNTFS')
                        p.seek(0)
                        self.assertEqual(p.read(), raw[40*ss:200*ss])
                    self.assertRaises(io.UnsupportedOperation, disk.write, b'!')
                    self.assertRaises(ValueError, disk.seek, -1)
                self.assertEqual(self.path.read_bytes(), image)
                self.assertRaises(ValueError, disk.read, 1)

    def test_invalid_images(self):
        image, _ = fixture()
        for offset, value in [(64,0), (76,4), (424,1), (512,0), (512,200), (344,512)]:
            bad = image.copy()
            struct.pack_into('<I', bad, offset, value)
            self.path.write_bytes(bad)
            self.assertRaises(ValueError, Vdi, self.path)
        self.path.write_bytes(image[:-1])
        self.assertRaises(ValueError, Vdi, self.path)

    def test_invalid_gpt(self):
        _, raw = fixture()
        for pos in (512+24, 1024, -512+16, -1024):
            bad = raw.copy()
            bad[pos] ^= 1
            stream = io.BytesIO(bad)
            stream.seek(20)
            self.assertRaises(ValueError, gpt_partitions, stream)
            self.assertEqual(stream.tell(), 20)


if __name__ == '__main__':
    unittest.main()
