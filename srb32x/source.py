"""Readers for the 32X big-endian WAD container and its mixed-endian payloads."""
from dataclasses import dataclass
from pathlib import Path
import re
import struct
import zipfile


def decompress(data: bytes, expected=None) -> bytes:
    """LZEXE stream with eager descriptor reload, including overlapping copies."""
    src = iter(data)
    out = bytearray()
    limit = expected if expected is not None else 16 * 1024 * 1024

    def word():
        return next(src) | next(src) << 8

    def bit():
        nonlocal bits
        result = bits & 1
        bits >>= 1
        if bits == 1:
            bits = word() | 0x10000
        return result

    try:
        bits = word() | 0x10000
        while len(out) <= limit:
            if bit():
                out.append(next(src))
                continue
            if bit():
                lo, hi = next(src), next(src)
                distance = 8192 - (lo | (hi & 248) << 5)
                length = (hi & 7) + 2
                if length == 2:
                    length = next(src) + 1
                    if length == 1:
                        if expected is not None and len(out) != expected:
                            raise ValueError(f"expected {expected} bytes, got {len(out)}")
                        return bytes(out)
            else:
                length = 2 + 2 * bit() + bit()
                distance = 256 - next(src)
            if distance > len(out):
                raise ValueError("invalid LZEXE back-reference")
            for _ in range(length):
                out.append(out[-distance])
    except StopIteration:
        raise ValueError("truncated LZEXE data") from None
    raise ValueError("expanded data exceeds size limit")


@dataclass(frozen=True)
class Lump:
    name: str
    size: int
    compressed: bool
    raw: memoryview

    def read(self):
        if not self.compressed:
            return bytes(self.raw)
        try:
            return decompress(self.raw, self.size)
        except ValueError as exc:
            raise ValueError(f"{self.name}: {exc}") from exc


def directory(data):
    # The executable also contains the literal "IWAD" in its validation code.
    for match in re.finditer(b"[IP]WAD", data):
        start = match.start()
        wad = memoryview(data)[start:]
        if len(wad) < 12:
            continue
        count, offset = struct.unpack_from(">II", wad, 4)
        end = offset + count * 16
        if not (0 < count < 65536 and 12 <= offset and end <= len(wad)):
            continue
        entries = list(struct.iter_unpack(">II8s", wad[offset:end]))
        bounds = sorted({p for p, _, _ in entries} | {len(wad), offset})
        stops = dict(zip(bounds, bounds[1:]))
        result = []
        for pos, size, name in entries:
            compressed = bool(name[0] & 128)
            name = (bytes([name[0] & 127]) + name[1:]).split(b"\0")[0].decode("ascii")
            stop = stops.get(pos, pos) if compressed else pos + size
            if (stop > len(wad) or size > 16 * 1024 * 1024
                    or (size and (pos < 12 or stop <= pos or (pos < end and stop > offset)))):
                raise ValueError(f"{name} exceeds archive bounds")
            result.append(Lump(name, size, compressed, wad[pos:stop]))
        return result
    raise ValueError("no big-endian WAD found in input")


def load(path: Path):
    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as z:
            files = [f for f in z.infolist() if f.filename.lower().endswith((".32x", ".bin", ".wad"))
                     and not Path(f.filename).name.startswith("._")]
            if len(files) != 1 or files[0].file_size > 64 * 1024 * 1024:
                raise ValueError("expected one .32x, .bin, or .wad (at most 64 MiB) in ZIP")
            return directory(z.read(files[0]))
    return directory(path.read_bytes())


def group(lumps, prefix):
    names = [l.name for l in lumps]
    start = names.index(prefix + "_START") + 1
    return lumps[start:names.index(prefix + "_END", start)]


def _fields(body):
    # Quotes can enclose spaces and semicolons. An empty value must
    # never consume the key on the following line.
    pairs = re.finditer(r'(?m)^[ \t]*(\w+)[ \t]*=[ \t]*("[^"\r\n]*"|[^"\s;]+)', body)
    return {m[1].lower(): m[2].strip('"') for m in pairs}


def metadata(lumps):
    info = next((l for l in lumps if l.name == "DMAPINFO"), None)
    if not info:
        raise ValueError("missing DMAPINFO")
    result = {}
    for name, title, body in re.findall(
        r'(?im)^\s*map\s+"?(MAP\w\w)"?\s+"([^"\r\n]+)"\s*\{([^}]*)\}',
        info.read().decode("latin1")
    ):
        fields = _fields(body)
        fields["title"] = title
        result[name.upper()] = fields
    if not result:
        raise ValueError("no map definitions in DMAPINFO")
    return result


def gameinfo(lumps):
    """DMAPINFO's gameinfo block, with lowercase keys: the songs it plays
    outside the maps' own and the title and credits settings."""
    info = next((l for l in lumps if l.name == "DMAPINFO"), None)
    block = info and re.search(r"(?im)^\s*gameinfo\s*\{([^}]*)\}", info.read().decode("latin1"))
    if not block:
        raise ValueError("missing DMAPINFO gameinfo")
    return _fields(block.group(1))


MAP_LUMPS = "THINGS LINEDEFS LDFLAGS SIDEDEFS SIDETEX VERTEXES SEGS SSECTORS NODES SECTORS REJECT BLOCKMAP".split()


def maps(lumps):
    result = {}
    for i, marker in enumerate(lumps):
        if not re.fullmatch("MAP[A-Z0-9]{2}", marker.name):
            continue
        parts = lumps[i+1:i+1+len(MAP_LUMPS)]
        if [p.name for p in parts] != MAP_LUMPS:
            raise ValueError(f"{marker.name}: unexpected 32X map layout")
        result[marker.name] = {p.name: p for p in parts}
    return result
