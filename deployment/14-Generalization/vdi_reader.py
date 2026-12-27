"""Read a powered-off standalone VDI 1.1 and inspect the validated GPT.

    with Vdi(path) as disk:
        for part in gpt_partitions(disk):
            with PartitionStream(disk, part) as fs:
                print(part.index, part.start, part.size, fs.read(8))

All positions and sizes are in bytes. Use bounded reads up to 128 MiB at a
time. Streams borrow the disk and are intended for single-threaded use.
No code path opens a writable handle. No image mounting or recovery.
"""
import io
import operator
import os
import stat
import struct
import uuid
import zlib
from dataclasses import dataclass


def _check(ok, message):
    if not ok:
        raise ValueError(message)


def _at(stream, pos, size):
    stream.seek(pos)
    result = stream.read(size)
    if len(result) != size:
        raise EOFError(f"Short read at offset {pos}, expected {size} bytes")
    return result


class _ByteStream(io.RawIOBase):
    _pos = 0

    def readable(self):
        return True

    def seekable(self):
        return True

    def writable(self):
        return False

    def write(self, data):
        raise io.UnsupportedOperation("Read-only stream")

    def tell(self):
        if self.closed:
            raise ValueError("Closed stream")
        return self._pos

    def seek(self, offset, whence=os.SEEK_SET):
        if self.closed:
            raise ValueError("Closed stream")
        offset = operator.index(offset)
        if whence == os.SEEK_CUR:
            offset += self._pos
        elif whence == os.SEEK_END:
            offset += self.size
        elif whence != os.SEEK_SET:
            raise ValueError("Unsupported seek direction")
        _check(offset >= 0, "Negative position")
        self._pos = offset
        return offset

    def read(self, size=-1):
        pos = self.tell()
        remaining = max(0, self.size - pos)
        size = -1 if size is None else operator.index(size)
        size = remaining if size < 0 else min(remaining, size)
        _check(size <= (128 << 20), "Request exceeds 128 MiB. Use chunked reads.")
        if not size:
            return b""
        data = self._fetch(pos, size)
        self._pos += size
        return data

    def readinto(self, buffer):
        out = memoryview(buffer).cast("B")
        if out.readonly:
            raise TypeError("Destination must be writable")
        data = self.read(len(out))
        out[:len(data)] = data
        return len(data)


class Vdi(_ByteStream):
    """Standalone dynamic or fixed disks with standard (no extra data) blocks."""
    def __init__(self, path):
        super().__init__()
        self._file = open(os.fspath(path), "rb")
        try:
            self._init_header()
        except BaseException:
            self.close()
            raise

    def _init_header(self):
        file = self._file
        st = os.fstat(file.fileno())
        _check(stat.S_ISREG(st.st_mode), "Expected a regular VDI file")
        header = _at(file, 0, 512)
        magic, version, length, kind = struct.unpack_from("<4I", header, 64)
        _check(magic == 0xBEDA107F and version == 0x10001, "Expected VDI version 1.1")
        _check(length >= 384, "VDI header too short")
        _check(kind in (1, 2) and header[424:456] == bytes(32),
               "Only standalone dynamic or fixed VDIs are supported")
        table, self._data = struct.unpack_from("<II", header, 340)
        self.sector_size, = struct.unpack_from("<I", header, 360)
        self.size, self.block_size, extra, count, allocated = struct.unpack_from("<Q4I", header, 368)
        bs, sector = self.block_size, self.sector_size
        _check(sector in (512, 4096) and self.size > 0 and self.size % sector == 0,
               "Invalid logical disk or sector size")
        _check(sector <= bs <= (64 << 20) and not bs & (bs-1) and not extra,
               "Unsupported VDI block format")
        _check(count == (self.size + bs - 1) // bs and count <= 16_777_216
               and allocated <= count, "Invalid block counts")
        _check(table >= 72 + length and table % sector == self._data % sector == 0
               and table + 4*count <= self._data
               and self._data + allocated*bs <= st.st_size, "Invalid VDI physical layout")
        self._map = _at(file, table, 4*count)
        seen = bytearray(allocated)
        for (physical,) in struct.iter_unpack("<I", self._map):
            if physical >= 0xFFFFFFFE:
                _check(kind == 1, "Fixed VDI contains a missing block")
                continue
            _check(physical < allocated and not seen[physical], "Invalid or aliased VDI block")
            seen[physical] = 1
        _check(all(seen), "Unreferenced VDI block")

    def _fetch(self, pos, size):
        chunks = []
        while size:
            logical, within = divmod(pos, self.block_size)
            physical, = struct.unpack_from("<I", self._map, logical*4)
            n = min(size, self.block_size - within)
            if physical >= 0xFFFFFFFE:
                chunks.append(bytes(n))
            else:
                offset = self._data + physical*self.block_size + within
                chunks.append(_at(self._file, offset, n))
            pos += n
            size -= n
        return b"".join(chunks)

    def close(self):
        if hasattr(self, "_file"):
            self._file.close()
        super().close()


@dataclass(frozen=True)
class Partition:
    index: int
    start: int
    size: int
    type_guid: uuid.UUID
    guid: uuid.UUID
    name: str
    attributes: int


class PartitionStream(_ByteStream):
    """Read-only partition slice. Keep the parent disk open while reading."""
    def __init__(self, disk, part):
        super().__init__()
        _check(part.start >= 0 and part.size > 0 and part.start + part.size <= disk.size,
               "Invalid partition range")
        self._disk = disk
        self._start = part.start
        self.size = part.size
        self.sector_size = disk.sector_size

    def _fetch(self, pos, size):
        return _at(self._disk, self._start + pos, size)


def gpt_partitions(stream, sector_size=None):
    """Return all used GPT entries in slot order after checking both GPT copies."""
    return read_gpt(stream, sector_size)[1]


def read_gpt(stream, sector_size=None):
    """Return the disk UUID and partitions from a verified pair of GPT tables."""
    saved = stream.tell()
    try:
        ss = sector_size or getattr(stream, "sector_size", 512)
        size = stream.seek(0, os.SEEK_END)
        _check(ss in (512, 4096) and not size % ss, "Invalid GPT geometry")
        last = size // ss - 1

        def table(at, peer):
            block = _at(stream, at*ss, ss)
            sig, rev, hlen, crc, reserved, here, other, first, final, guid, entries, count, width, ecrc = (
                struct.unpack_from("<8sIIIIQQQQ16sQIII", block))
            _check(sig == b"EFI PART" and rev == 0x10000 and 92 <= hlen <= ss and not reserved,
                   "Invalid GPT header")
            _check(zlib.crc32(block[:16] + bytes(4) + block[20:hlen]) == crc, "GPT header CRC mismatch")
            _check(here == at and other == peer and 1 < first <= final < last and any(guid),
                   "Invalid GPT header locations or GUID")
            total = count * width
            _check(width >= 128 and not width & (width-1) and count > 0 and total <= (16 << 20),
                   "Invalid GPT entry count or width")
            end = entries + (total + ss - 1) // ss
            _check((2 <= entries and end <= first) if at == 1 else (final < entries and end <= last),
                   "GPT table overlaps usable space or header")
            raw = _at(stream, entries*ss, total)
            _check(zlib.crc32(raw) == ecrc, "GPT entries CRC mismatch")
            return first, final, guid, width, raw

        primary = table(1, last)
        _check(primary == table(last, 1), "GPT copies differ")
        first, final, disk_id, width, data = primary
        parts, ids = [], set()
        for index, offset in enumerate(range(0, len(data), width), 1):
            kind, pid, begin, end, attrs, label = struct.unpack_from("<16s16sQQQ72s", data, offset)
            if not any(kind):
                continue
            _check(any(pid) and pid not in ids and first <= begin <= end <= final,
                   f"Invalid GPT partition {index}")
            ids.add(pid)
            name = label.decode("utf-16-le").split("\0", 1)[0]
            parts.append(Partition(index, begin*ss, (end-begin+1)*ss, uuid.UUID(bytes_le=kind),
                                   uuid.UUID(bytes_le=pid), name, attrs))
        stop = 0
        for part in sorted(parts, key=lambda p: p.start):
            _check(part.start >= stop, "Overlapping GPT partitions")
            stop = part.start + part.size
        return uuid.UUID(bytes_le=disk_id), parts
    finally:
        stream.seek(saved)
