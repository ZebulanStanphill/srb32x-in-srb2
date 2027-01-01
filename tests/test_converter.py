from array import array
from collections import Counter
import os
import plistlib
import re
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import xml.etree.ElementTree as ET
import zipfile
import zlib

from srb32x import __main__ as cli
from srb32x.__main__ import CHARACTER_LUA, CHARACTER_PACK, ELEMENTAL_PACK, LEVEL_PACK, build, SLOTS, split, write_pk3
from srb32x.art import (STAGGERED, _sky_levels, SHADOW_STEPS, TITLE_SHADOW, _wide_sky_rows, castle_tiles, flat_rows, gradient, overlay, patch,
                        player_frame, sign_badge, png, png_size, sky_layers, sky_mix, sky_rows, sky_tiles, title_glyph)
from srb32x.art import chunk as png_chunk
from srb32x.audio import (COPIES, PLAYABLE, PWM_CENTER, PWM_CHANNELS, PWM_MAX, PWM_MIN, RESTORED, audio, cartridge_plays, clock_ratio,
                          decode_adpcm, drum_bank, extend, join_loop, load_gme, music_id, percussion, playable, song_layout, split_music,
                          supports_ssg_eg, synth, wav_format)
from srb32x import chsel, conti, inter, nitat, recat, spec8
from srb32x.demo import inputs, poses, robots
from srb32x.musicdef import bpm, gd3, musicdef, ogg_seconds, onsets
from srb32x.geometry import FOF_LINES, LIGHT_LEVELS, chain_paths, convert_map, expand_reject, light_level, records, signed12
from srb32x.skies import FLASHES, _indices, _patch, _trim_layers
from srb32x.source import decompress, directory, gameinfo, group, load, Lump, maps, metadata
from srb32x.sky_colors import shaders
from srb32x.thumbnails import read_png, render, thumbnail
from srb32x import offscreen, thumbnails

ROOT = Path(__file__).resolve().parents[1]


def srb2_brightness(level, distance, wall, opengl):
    """Approximate SRB2 2.2.15 brightness factor for a sector light.

    Software follows r_main.c's scalelight and zlight tables at 90 degrees.
    Each COLORMAP row is close to 1/32 darker. OpenGL follows the
    GLSL_DOOM_COLORMAP shader with its wall and floor fudges."""
    if opengl:
        start, scale = (1.05, 2.2) if wall else (1.06, 1.15)
        row = max((15 - min(15, level/17)) * 4 * start
                  - 160 / (min(127, distance/16) + 1) * 0.5 * scale, (155 - level) * 0.26)
        return 1 - min(31, max(0, int(row // 1) + 0.5)) / 32
    start = (31 - (level >> 3)) * 2
    if wall:
        dim = min(47, int(5120 / distance)) // 2
    else:
        dim = 160 // (min(127, int(distance) >> 4) + 1) // 2
    return 1 - max(0, min(31, start - dim)) / 32


def mean_brightness(level):
    distances = [96 * 16 ** (k/23) for k in range(24)]
    return sum(srb2_brightness(level, d, wall, gl) for d in distances
               for wall in (True, False) for gl in (False, True)) / (4*len(distances))


def read_pwad(data):
    kind, count, pos = struct.unpack_from("<4sII", data)
    assert kind == b"PWAD" and pos + count*16 == len(data)
    return {key.rstrip(b"\0").decode(): data[offset:offset+size]
            for offset, size, key in struct.iter_unpack("<II8s", data[pos:])}


def extended_nodes(m):
    """A map's ZDoom extended nodes: the added 16.16 vertices, each
    subsector's seg count, the segs as (v1, v2, line, side), and the nodes
    as (partition, right box, left box, right child, left child)."""
    data = m["NODES"]
    assert data[:4] == b"XNOD"
    original, count = struct.unpack_from("<II", data, 4)
    assert original == len(m["VERTEXES"]) // 4
    extra = list(struct.iter_unpack("<ii", data[12:12+8*count]))
    at = 12 + 8*count
    count, = struct.unpack_from("<I", data, at)
    sizes = list(struct.unpack_from(f"<{count}I", data, at+4))
    at += 4 + 4*count
    count, = struct.unpack_from("<I", data, at)
    segs = [struct.unpack_from("<IIHB", data, at+4+11*i) for i in range(count)]
    at += 4 + 11*count
    count, = struct.unpack_from("<I", data, at)
    tree = []
    for i in range(count):
        node = struct.unpack_from("<12h2I", data, at+4+32*i)
        tree.append((node[:4], node[4:8], node[8:12], *node[12:]))
    assert at + 4 + 32*count == len(data)
    return extra, sizes, segs, tree


def tiny_wad(lumps, prefix=b""):
    """A big-endian 32X WAD with the given (name, data) lumps after `prefix`."""
    body, entries = b"", b""
    for name, data in lumps:
        entries += struct.pack(">II8s", 12+len(body), len(data), name.encode())
        body += data
    return prefix + struct.pack(">4sII", b"IWAD", len(lumps), 12+len(body)) + body + entries


DMAPINFO = b"""map MAP01 "Greenflower"
{
    act = 1
    music = "VGM_GFZ1"
}
map MAP60 "Special Stage 1"
{
    music = "VGM_SPEC"
}
"""


def read_musicdef(text):
    """Each entry of a MUSICDEF lump, read as SRB2 2.2.15 reads the 2.2.0
    syntax (s_sound.c ReadMusicDefFields): the first word after the key,
    with underscores for spaces."""
    entries = {}
    for line in text.decode().splitlines():
        words = line.split(" ")
        if words[0].lower() == "lump":
            entry = entries[words[1].lower()] = {}
        elif words[0]:
            value = re.split(r"[ =]+", line[len(words[0]):].strip(" ="))[0]
            entry[words[0].lower()] = value.replace("_", " ")
    return entries


def tiny_vgm(commands=b"", **tags):
    """A VGM header, the commands and their end, and a GD3 tag with the
    given fields."""
    strings = "".join(tags.get(key, "") + "\0" for key in (
        "track", "track_jp", "game", "game_jp", "system", "system_jp",
        "author", "author_jp", "date", "ripper", "notes")).encode("utf-16-le")
    data = bytearray(64)
    data[:4] = b"Vgm "
    body = commands + b"\x66"
    struct.pack_into("<I", data, 0x14, 64+len(body)-0x14)
    struct.pack_into("<I", data, 0x34, 64-0x34)
    return bytes(data) + body + b"Gd3 " + struct.pack("<II", 0x100, len(strings)) + strings


def rows(frames, count, drums=4):
    """VGM commands for count rows of the given length in 60 Hz frames, each
    rounded down to a whole frame as the cartridge's tracks are, with an FM
    key-on on every row and a 32X drum on every `drums`th."""
    commands, frame = bytearray(), 0
    for row in range(count):
        start = int(row*frames)
        commands += b"\x62" * (start-frame)
        frame = start
        # Channel 1 keys off and on again. A second key-on is no new note.
        commands += b"\x52\x28\x00\x52\x28\xf0\x52\x28\xf0"
        if row % drums == 0:
            commands += b"\x95\x00\x02\x40\x80"
    return bytes(commands + b"\x62"*30)


def tiny_ogg(seconds):
    """The first and last Ogg pages' fields that give a track's length."""
    head = b"\x01vorbis" + bytes(5) + struct.pack("<I", 44100)
    end = round(seconds*44100)
    return b"OggS" + bytes(24) + head + bytes(16) + b"OggS\0\0" + struct.pack("<q", end)


def converter(*args, path="", **env):
    """Run the converter's command line with only `path` on PATH."""
    return subprocess.run([sys.executable, "-m", "srb32x", *map(str, args)], cwd=ROOT, capture_output=True,
                          text=True, env={**{k: v for k, v in os.environ.items() if k != "SRB32X_GME"},
                                          "PATH": path, **env})


def png_chunks(data):
    chunks = {}
    pos = 8
    while pos < len(data):
        size, tag = struct.unpack_from(">I4s", data, pos)
        chunks[tag] = data[pos+8:pos+8+size]
        pos += 12+size
    return chunks


def png_row(chunks, y):
    """Read an unfiltered scanline as palette indices or RGB bytes."""
    width, height, depth, kind = struct.unpack_from(">IIBB", chunks[b"IHDR"])
    pixels = zlib.decompress(chunks[b"IDAT"])
    stride = len(pixels)//height
    assert pixels[y*stride] == 0
    row = pixels[y*stride+1:(y+1)*stride]
    if kind == 2:
        return row
    assert kind == 3 and len(row) == (width*depth+7)//8
    return bytes((v >> shift) & ((1 << depth)-1)
                 for v in row for shift in range(8-depth, -1, -depth))[:width]


class CodecTests(unittest.TestCase):
    def test_packed_portrait_rows(self):
        from srb32x.art import _encode_png, _pack_row
        for depth in (1, 2, 4):
            colors = bytes(range(3*(1 << depth)))
            row = bytes(i % (1 << depth) for i in range(19))
            data = _encode_png(len(row), 1, depth, 3, png_chunk(b"PLTE", colors),
                               b"\0" + _pack_row(row, depth))
            self.assertEqual(read_png(data)[2], [b"".join(colors[3*i:3*i+3] for i in row)])

    def test_sign_alignment(self):
        face = [bytearray(55) for _ in range(48)]
        for row in face:
            row[23] = 157
        for menu, x, y in ((True, 33, 5), (False, 29, 0)):
            badge = sign_badge(face, menu)
            self.assertEqual([row[x] for row in badge[y:]], [157]*48)

    def test_staggered_bayer(self):
        # A single row realizes every blend ratio even on a one-line shade.
        for i, row in enumerate(STAGGERED):
            self.assertEqual(sorted(row), list(range(16)))
            self.assertEqual(row[4:]+row[:4], STAGGERED[(i+1) % 4])

    def test_sky_mix_rejects_brightness_outliers(self):
        # A sparse dot can match the sunset's hue yet stand out sharply.
        red = bytes((255, 63, 63))
        for target, stray in ((57, 0), (69, 127)):
            with self.subTest(target=target):
                color = bytes((255, target, target))
                other = bytes((255, stray, stray))
                self.assertEqual(sky_mix(color, (red, other)), (red, red, 0))

        # Keep useful intermediate shades when the dots are close in luma.
        lighter = bytes((255, 79, 79))
        self.assertEqual(sky_mix(bytes((255, 67, 67)), (red, lighter)), (red, lighter, 4))

    def test_sky_mix_rejects_stray_hues(self):
        # Rotate the Techno Hill example through all three primaries.
        for shift in range(3):
            def rotate(*rgb):
                return bytes(rgb[shift:] + rgb[:shift])

            target, base = rotate(8, 8, 172), rotate(0, 0, 172)
            stray, tint = rotate(72, 0, 159), rotate(32, 32, 172)
            self.assertEqual(sky_mix(target, (base, stray)), (base, base, 0))
            self.assertEqual(sky_mix(target, (base, tint)), (base, tint, 4))

    def test_sky_shader(self):
        # Two pairs of held scanlines, then a second segment and a blue tail.
        table = (bytes([0, 0, 1, 0, 0, 0, 0, 2, 0])
                 + struct.pack(">BBBhhhBB", 72, 0, 159, 243, 0, -538, 1, 1)
                 + struct.pack(">BBBhhhBBH", 88, 0, 120, 0, 1, 0, 2, 0, 31 << 10))
        tables = {k: table for k in ("SKY1C1", "SKY21C1", "SKY22C1", "SKY4C1", "SKY5C1", "SKY6C1")}
        tables.update({f"SKY{i}P1": bytes(64) for i in (1, 4, 5, 6, 21, 22)})
        tables["PLAYPALS"] = bytes(768)
        lookup = {k: Lump(k, len(v), False, memoryview(v)) for k, v in tables.items()}
        files = shaders(lookup)
        for stage, key in (("VERTEX", "X32V"), ("FRAGMENT", "X32F")):
            self.assertIn(f"GLSL {stage}\nSky = {key}\n".encode(), files["SHADERS"])
            self.assertTrue(files["Shaders/sh_"+key].startswith(b"#version 120"))
            post = "X32P"+key[-1]
            self.assertIn(f"GLSL {stage}\nPalettePostprocess = {post}\n".encode(), files["SHADERS"])
            self.assertTrue(files["Shaders/sh_"+post].startswith(b"#version 120"))
            for shader in (key, post):
                self.assertNotIn(b"// SKY_", files["Shaders/sh_"+shader])
        # The postprocess target is global. The compatibility build must
        # neither claim that slot nor emit tags into somebody else's pass.
        fallback = shaders(lookup, palette_sky=False)
        self.assertEqual(set(fallback), {"SHADERS", "Shaders/sh_X32V", "Shaders/sh_X32F"})
        self.assertNotIn(b"PalettePostprocess", fallback["SHADERS"])
        self.assertIn(b"bool normalPalette() { return false; }", fallback["Shaders/sh_X32V"])
        fragment = files["Shaders/sh_X32F"]
        self.assertIn(b"vec3 sky4(float y, float flash)", fragment)
        self.assertIn(b"vec3 sky21(float y)", fragment)
        self.assertIn(b"vec3 sky22(float y)", fragment)
        for number in (1, 21, 22, 5, 6):
            self.assertIn(f"vec3 tiles{number}(".encode(), fragment)
            self.assertIn(f"tiles{number}(rgb5,".encode(), fragment)
        self.assertIn(b"floor((y-0.)/2.)*vec3(243.,0.,-538.)", fragment)
        self.assertIn(b"else if(y < 7.)", fragment)
        self.assertIn(b"else return vec3(0.,0.,255.)", fragment)
        # marshw.c moves each 5-bit channel (31-c)*n/31 toward white.
        self.assertEqual(set(gradient(table, 31)), {b"\xff\xff\xff"})
        self.assertEqual(gradient(table, 9)[-1], bytes([74, 74, 255]))

    def test_cartridge_flat_rotation(self):
        # Asymmetric pixels distinguish a clockwise quarter turn from the
        # opposite turn and from a transpose. The ROM's top-left texel
        # ends up top-right, as a frozen-camera probe of the cartridge shows.
        for index in (7, 46, 77, 78, 108):
            self.assertEqual(flat_rows(index, b"abcdefghi"), [b"gda", b"heb", b"ifc"])
        for index in (9, 76, 79, 80):
            self.assertEqual(flat_rows(index, b"abcdefghi"), [b"abc", b"def", b"ghi"])
        with self.assertRaises(ValueError):
            flat_rows(77, b"abc")

    def test_demo_tracks(self):
        for name, start in (("MAP01", (-48, -272, 0)), ("MAP04", (-1184, 5728, 512)),
                            ("MAP61", (-1600, 1600, 64))):
            track = list(poses(name, 900))
            self.assertEqual(len(track), 1050)
            self.assertEqual(track[0][:3], start)
            self.assertTrue(all(3 <= p[9] <= 17 or 21 <= p[9] <= 25 or 31 <= p[9] <= 33
                                for p in track))
            for a, b in zip(track, track[1:]):
                self.assertLess(max(abs(a[k]-b[k]) for k in (0, 1, 2, 4, 5, 6)), 80)

    def test_demo_robot_paths(self):
        # MAP04's robot 9, a Buzz Bomber, flies on every cartridge tick from
        # tick 252. Its 35 Hz path must move on every tic, the one in seven
        # without a cartridge tick included, and match the capture on each
        # tic that falls on a cartridge tick.
        kind, rows = list(robots("MAP04", 900))[9]
        self.assertEqual(kind, "MT_GOLDBUZZ")
        capture = {}
        for row in (Path(__file__).parents[1] / "srb32x/routes/MAP04-robots.csv").read_text().splitlines():
            tick, robot, _, x, y, z, angle = map(int, row.split(","))
            if robot == 9:
                capture[tick] = (x, y, z, angle)
        flight = [row for row in rows if 300 <= row[0] <= 340]
        self.assertEqual([row[0] for row in flight], list(range(300, 341)))
        for a, b in zip(flight, flight[1:]):
            self.assertNotEqual(a[1:4], b[1:4])
        exact = [row for row in flight if row[0]*30 % 35 == 0 and row[0]*30//35 in capture]
        self.assertGreaterEqual(len(exact), 3)
        for row in exact:
            self.assertEqual(row[1:], capture[row[0]*30//35])

    def test_demo_button_runs(self):
        header = b"IDMO\0\x04" + struct.pack(">H", 261)
        data = header + bytes([1, 255, 4, 17, 2, 128])
        self.assertEqual(inputs(data), ("MAP04", bytes([1]*259 + [17]*2)))
        for bad in (b"", data[:-1], data[:-2], data+b"\0", header+b"\1\xff\x0a\x80"):
            with self.assertRaises(ValueError):
                inputs(bad)

    def test_rom_header_and_bounds(self):
        image = b"IWAD" + bytes(20) + struct.pack(">4sIIII8s", b"IWAD", 1, 12, 28, 3, b"TEST") + b"xyz"
        self.assertEqual(directory(image)[0].read(), b"xyz")
        with self.assertRaises(ValueError):
            directory(image[:-1])

        # A lump cannot borrow missing data from the WAD header or
        # directory, even if the resulting slice fits inside the file.
        for start, size in ((0, 1), (12, 1), (27, 2)):
            bad = struct.pack(">4sIIII8s", b"IWAD", 1, 12, start, size, b"TEST") + b"xyz"
            with self.assertRaisesRegex(ValueError, "TEST exceeds archive bounds"):
                directory(bad)

    def test_dmapinfo_values(self):
        data = b'''gameinfo {
    endText = "unused for now"
    credit = "one; two";
    next = ""
}
map "MAP01" "Greenflower" {
    note = "two words"
    empty =
    music = VGM_GFZ1;
}
'''
        lumps = directory(tiny_wad([("DMAPINFO", data)]))
        self.assertEqual(gameinfo(lumps), {"endtext": "unused for now", "credit": "one; two", "next": ""})
        self.assertEqual(metadata(lumps)["MAP01"], {"title": "Greenflower", "note": "two words",
                                                   "music": "VGM_GFZ1"})

    def test_lzexe(self):
        # One literal followed by a distance-one short copy and end marker.
        self.assertEqual(decompress(b"\x41\0A\xff\0\0\0", 3), b"AAA")
        with self.assertRaises(ValueError):
            decompress(b"\x41\0A\xff\0\0\0", 4)
        with self.assertRaises(ValueError):
            decompress(b"\0\0\xff")
        with self.assertRaises(ValueError):
            decompress(b"\x01")

    def test_sparse_palette_preserves_pixels_and_transparency(self):
        palette = bytes(range(256))*3
        for masked, row in [(True, b"\xfe\x00\x05"), (True, b"\xfe\x05"), (False, b"\xfe\x05")]:
            data = png([row], palette, transparent=masked, zoom=2)
            chunks = png_chunks(data)
            colors = chunks[b"PLTE"]
            self.assertEqual(len(colors), 9 if masked else 6)
            self.assertEqual(chunks.get(b"tRNS"), b"\0" if masked else None)
            scanline = png_row(chunks, 0)
            self.assertEqual(scanline, png_row(chunks, 1))
            self.assertEqual([colors[i*3:i*3+3] for i in scanline],
                             [palette[i*3:i*3+3] for i in row for _ in range(2)])
            if masked:
                self.assertEqual([i == 0 for i in scanline], [i == 0 for i in row for _ in range(2)])

    def test_empty_png(self):
        for rows, zoom, wide in (([], 1, 1), ([b""], 1, 1), ([b"x"], 0, 1), ([b"x"], 1, 0)):
            with self.assertRaisesRegex(ValueError, "dimensions"):
                png(rows, bytes(768), zoom=zoom, wide=wide)

    def test_png_depth_selection(self):
        palette = bytes(range(256))*3
        for count, depths in [(2, [1, 2, 4, 8]), (3, [2, 4, 8]), (16, [4, 8]), (17, [8])]:
            row = bytes(x % count for x in range(37))
            rows = [row, row[::-1]]
            with mock.patch("srb32x.art.png_size", wraps=png_size) as score:
                result = png(rows, palette, origin=(-2, 3))
            candidates = [call.args[0] for call in score.call_args_list]
            self.assertEqual([data[24] for data in candidates], depths)
            for data in candidates:
                chunks = png_chunks(data)
                self.assertEqual(struct.unpack(">ii", chunks[b"grAb"]), (-2, 3))
                self.assertEqual([png_row(chunks, y) for y in range(2)], rows)
            with tempfile.TemporaryDirectory() as folder:
                output = Path(folder)/"out.pk3"
                write_pk3({"image.png": result}, output)
                with zipfile.ZipFile(output) as z:
                    size = z.getinfo("image.png").compress_size
                    self.assertEqual(z.read("image.png"), result)
            # Raw ZIP deflate omits the two-byte zlib header and four-byte checksum.
            self.assertEqual(size, min(min(len(d), len(zlib.compress(d))-6) for d in candidates))

    def test_patch_and_mirror(self):
        header = struct.pack(">HHhhHBBHB", 1, 3, -1, 2, 10, 1, 2, 0, 255)
        rows, origin = patch(header, b"ab")
        self.assertEqual((rows, origin), ([b"\0", b"a", b"b"], (-1, 2)))
        self.assertEqual(player_frame("PLAYD2H8"), "WALKA2E8")
        self.assertEqual(player_frame("PLAYa1"), "EDGEA1")
        with self.assertRaises(ValueError):
            patch(header, b"a")

    def test_title_glyph_recasts_shadow_at_seams(self):
        # A 6x6 square face with the drop shadow LTFNT gives its letters.
        S = TITLE_SHADOW
        face = {(y, x) for y in range(6) for x in range(6)}
        square = [bytearray(3 if (y, x) in face else S if any(
            (y-dy, x-dx) in face for dx, dy in SHADOW_STEPS) else 0 for x in range(8)) for y in range(8)]
        square[7][7] = 0  # An artist's choice the rule would not make.
        font = {"Q": [bytes(row) for row in square]}
        self.assertEqual(title_glyph(font, [("Q", 0, 0, 8, 8, 0)], height=8), font["Q"])
        # Keep only the left half. Its cut edge casts a new shadow and the
        # shadow of the discarded half disappears.
        half = title_glyph(font, [("Q", 0, 0, 3, 8, 0)], height=8)
        self.assertEqual(half[0], b"\3\3\3\0\0")
        self.assertEqual(half[1][3:], bytes([S, 0]))
        self.assertEqual([row[3:] for row in half[2:6]], [bytes([S, S])]*4)
        self.assertEqual(half[6:], [bytes([S]*5), bytes([0, S, S, S, S])])
        # Shorter glyphs sit on the baseline of the cap-height canvas.
        dot = {"!": [b"\3\0", bytes([S, S])]}
        self.assertEqual(title_glyph(dot, [("!", 0, 0, 2, 2, 1)], height=4)[2:],
                         [b"\0\3\0", bytes([0, S, S])])

    def test_thumbnail_reduction(self):
        palette = bytes(3) + bytes([255, 0, 0, 0, 0, 255, 128, 0, 128]) + bytes(756)
        # Red left half, blue right half, at the 4:3 capture size.
        rgb = [b"\xff\0\0"*165 + b"\0\0\xff"*155]*240
        rows = thumbnail(320, 240, rgb, palette)
        self.assertEqual((len(rows[0]), len(rows)), (160, 100))
        # Column 49 of 96 averages both halves. Stretching to 160 doubles it.
        self.assertEqual(rows[0], b"\1"*82 + b"\3"*2 + b"\2"*76)
        self.assertTrue(all(row == rows[0] for row in rows))

    def test_screenshot_decoding(self):
        def encode(kind, channels, lines):
            raw = b""
            for mode, line in lines:
                raw += bytes([mode]) + line
            header = struct.pack(">IIBBBBB", len(lines[0][1])//channels, len(lines), 8, kind, 0, 0, 0)
            extra = png_chunk(b"PLTE", bytes(range(9))) if kind == 3 else b""
            return (b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", header) + extra
                    + png_chunk(b"IDAT", zlib.compress(raw)) + png_chunk(b"IEND", b""))
        # Sub, Up and Paeth filters over an RGB screenshot.
        data = encode(2, 3, [(1, b"\x10\x20\x30\x01\x01\x01"), (2, b"\x01\x01\x01\x02\x02\x02"),
                             (4, b"\x00\x00\x00\x00\x00\x00")])
        self.assertEqual(read_png(data), (2, 3, [b"\x10\x20\x30\x11\x21\x31",
                                                 b"\x11\x21\x31\x13\x23\x33",
                                                 b"\x11\x21\x31\x13\x23\x33"]))
        indexed = encode(3, 1, [(0, b"\x00\x02"), (3, b"\x00\x01")])
        self.assertEqual(read_png(indexed)[2], [b"\0\1\2\6\7\x08", b"\0\1\2\6\7\x08"])
        for bad, reason in (
                (data[:-1], "truncated"),
                (data[:-12], "incomplete"),
                (data[:-1]+bytes([data[-1]^1]), "checksum"),
                (encode(2, 3, [(5, b"abc")]), "filter"),
                (encode(2, 3, [(0, b"abc"), (0, b"ab")]), "scanline"),
                (encode(3, 1, [(0, b"\x03")]), "color index")):
            with self.assertRaisesRegex(ValueError, reason):
                read_png(bad)

    @unittest.skipIf(os.name == "nt", "the stand-in engine is a script with a shebang line")
    def test_special_stage_capture(self):
        # A stand-in engine that saves one screenshot per camera.
        palette = bytes(range(256))*3
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            (folder/"srb2.pk3").write_bytes(b"")
            engine = folder/"srb2"
            # SRB2 saves 8-bit indexed screenshots in the software renderer.
            image = png([bytes(range(256))+bytes(64)]*240, palette)
            engine.write_text(f"""#!{sys.executable}
import os, sys
from pathlib import Path
args = sys.argv
assert Path("srb2.pk3").exists() and os.environ["SDL_VIDEODRIVER"] == "dummy"
assert os.environ["HOME"] == args[args.index("-home")+1]
script = Path(args[args.index("-file")+2]).read_text()
out = Path(args[args.index("+screenshot_folder")+1])
for i in range(int(os.environ.get("SHOTS", script.count("MAPY")))):
    (out/f"srb2{{i:04}}.png").write_bytes({image!r})
""")
            engine.chmod(0o755)
            # The session gets the library that keeps SRB2's error box off
            # screen where the system supports one.
            with mock.patch.object(thumbnails, "environment", wraps=offscreen.environment) as env:
                files = render(engine, folder/"draft.pk3", palette, SLOTS)
            preload = env.call_args.args[1]
            if sys.platform == "darwin" or sys.platform.startswith("linux"):
                self.assertTrue(Path(next(iter(preload.values()))).name.startswith("preload."))
            self.assertEqual(sorted(files), [f"Graphics/MAPY{i}P.png" for i in range(6)])
            for data in files.values():
                self.assertEqual(struct.unpack_from(">II", data, 16), (160, 100))
            with (mock.patch.dict(os.environ, SHOTS="5"), mock.patch.object(thumbnails, "build_preload"),
                  self.assertRaisesRegex(ValueError, "5 of 6")):
                render(engine, folder/"draft.pk3", palette, SLOTS)
            # Without a compiler the capture warns and goes on.
            unavailable = offscreen.PreloadUnavailable("no C compiler")
            with (mock.patch.object(thumbnails, "build_preload", side_effect=unavailable),
                  mock.patch("sys.stderr") as stderr):
                self.assertEqual(len(render(engine, folder/"draft.pk3", palette, SLOTS)), 6)
            self.assertIn("no C compiler", "".join(c.args[0] for c in stderr.write.call_args_list))

    def test_boss_overlay_uses_world_origins(self):
        vehicle = ([b"\x01\x02", b"\x03\x04"], (1, 1))
        pilot = ([b"\x05\x06", b"\0\x07"], (0, 2))
        self.assertEqual(overlay(vehicle, pilot),
                         ([b"\0\x05\x06", b"\x01\x02\x07", b"\x03\x04\0"], (1, 2)))

    def test_vgm_percussion_and_loop(self):
        data = bytearray(128)
        data[:4] = b"Vgm "
        struct.pack_into("<I", data, 52, 76)
        struct.pack_into("<I", data, 28, 128-28)
        data += bytes([0x52, 0x2b, 0, 0x95, 1, 1, 64, 128, 0x77, 0x66])
        struct.pack_into("<I", data, 4, len(data)-4)
        music, ticks, loop, events = split_music(data)
        self.assertEqual((ticks, loop, events), (8, 0, [(0, 1, 64, 128)]))
        # DAC off means FM channel 6 stays available.
        self.assertEqual(music[128:], bytes([0x52, 0x2b, 0, 0x77, 0x66]))
        self.assertEqual(struct.unpack_from("<I", music, 28)[0]+28, 128)
        pcm = percussion(events, {1: [256, -256]}, ticks)
        # sh2_mixer.s scales left by ((255-pan)*vol*64)>>10 and right by
        # (pan*vol*64)>>10, shifts the 16-bit product >> 16 into 10-bit PWM
        # units, and normalizes by PWM_CENTER (515).
        lv = ((255 - 128) * 64 * 64) >> 10
        rv = (128 * 64 * 64) >> 10
        expected = tuple(v / PWM_CENTER for v in (
            (256 * lv) >> 16, (256 * rv) >> 16,
            (-256 * lv) >> 16, (-256 * rv) >> 16,
            0, 0, 0, 0,
        ))
        for got, want in zip(struct.unpack("<8f", pcm), expected):
            self.assertAlmostEqual(got, want, places=6)

    def test_tempo(self):
        """A track's tempo comes from its note grid, four rows a beat, also
        where a row is not a whole number of frames."""
        # Rows of 6 1/2 frames, 7 and 6 in turn: 3600/26 BPM.
        self.assertEqual(onsets(tiny_vgm(rows(6.5, 4)))[:4], [0, 6*735, 13*735, 19*735])
        self.assertAlmostEqual(bpm(tiny_vgm(rows(6.5, 64))), 3600/26, delta=0.02)
        self.assertAlmostEqual(bpm(tiny_vgm(rows(5.75, 64))), 3600/23, delta=0.02)
        # Rows of 5 frames, a drum every four: 180 BPM, not half of it.
        self.assertAlmostEqual(bpm(tiny_vgm(rows(5, 64))), 180, delta=0.02)
        # Rows of 9 1/2 frames with a drum every other row, as in the speed
        # shoes, are eighths. Four would make 94.7 BPM.
        self.assertAlmostEqual(bpm(tiny_vgm(rows(9.5, 64, 2))), 3600/19, delta=0.02)
        self.assertIsNone(bpm(tiny_vgm()))
        self.assertAlmostEqual(bpm(tiny_vgm(b"\x62"*1000 + rows(5, 64))), 180, delta=0.02)
        for invalid in (tiny_vgm()[:64], tiny_vgm(b"\x52")[:65]):
            with self.assertRaises(ValueError):
                onsets(invalid)
        with self.assertRaises(ValueError):
            onsets(tiny_vgm(b"\x00"))

    def test_sound_test_entries(self):
        """MUSICDEF names every track from DMAPINFO, in campaign order, on the
        pack's Sound Test page, with SRB2's own entries untouched."""
        dmapinfo = b"""gameinfo
{
    titleMus = "VGM_NTRO"
    intermissionMus = "VGM_ACLR"
    victoryMus = "VGM_CRED"
    endMus = "VGM_SS"
    xtlifeMus = "VGM_1UP"
    invincMus = "VGM_INVC"
    sneakerMus = "VGM_SHOE"
    drowningMus = "VGM_DRWN"
    emeraldMus = "VGM_CHAO"
    gameoverMus = "VGM_OVER"
}
map "MAP01" "Greenflower"
{
    act = 1
    music = "VGM_GFZ1"
}
map "MAP03" "Greenflower"
{
    act = 3
    music = "VGM_BOSS"
    afterBossMusic = "VGM_GFZ1"
}
map "MAP10" "Castle Eggman"
{
    act = 1
    music = "VGM_CEZ1"
}
map "MAP60" "Special Stage 1"
{
    music = "VGM_SS"
}
"""
        songs = {"VGM_NTRO": tiny_vgm(), "VGM_GFZ1": tiny_vgm(rows(6.5, 64), track="Greenflower Zone 1"),
                 "VGM_BOSS": tiny_vgm(), "VGM_CEZ1": tiny_vgm(author="Arrow, Clairebun"),
                 "VGM_SS": tiny_vgm(track="Special Stage (Old)", author="NotQutieHere"),
                 "VGM_CRED": tiny_vgm(author="SNick!, Arr. by John Tay"),
                 **{name: tiny_vgm() for name in ("VGM_ACLR", "VGM_1UP", "VGM_INVC", "VGM_SHOE",
                                                  "VGM_DRWN", "VGM_CHAO", "VGM_OVER")}}
        self.assertEqual(gd3(songs["VGM_SS"]), {"track": "Special Stage (Old)", "author": "NotQutieHere"})

        def lumps(extra=()):
            entries = [("DMAPINFO", dmapinfo), ("68_START", b""), *songs.items(), *extra, ("68_END", b"")]
            return [Lump(name, len(data), False, memoryview(data)) for name, data in entries]

        course, special, hidden = ["MAP01", "MAP03", "MAP10"], ["MAP60"], {"MAP10": "X7"}
        lengths = {"32ACLR": 5.2, "321UP": 3.317, "32INVC": 22.5, "32DRWN": 13.684,
                   "32CHAO": 3.85, "32OVER": 11.472, "32SHOE": 25.75}
        files = {f"Music/O_{music_id(name)}.ogg": tiny_ogg(lengths.get(music_id(name), 60))
                 for name in songs}
        self.assertAlmostEqual(ogg_seconds(files["Music/O_32ACLR.ogg"]), 5.2, places=4)
        with mock.patch("srb32x.musicdef.decompress", lambda data: data):
            rendered = musicdef(lumps(), files, course, special, hidden)
        entries = read_musicdef(rendered)
        self.assertEqual(list(entries), ["32ntro", "32gfz1", "32boss", "32cez1", "32ss", "32cred", "32aclr",
                                         "321up", "32invc", "32shoe", "32drwn", "32chao", "32over"])
        self.assertEqual([e["title"] for e in entries.values()], [
            "32X Title Screen", "32X Greenflower 1", "32X Boss", "32X Castle Eggman 1", "32X Special Stage",
            "32X Credits", "32X Act Clear", "32X 1-Up", "32X Invincibility", "32X Speed Shoes",
            "32X Drowning", "32X Chaos Emerald", "32X Game Over"])
        # The VGM tags' track names and authors, spelled as on the
        # cartridge's tracking card. Untagged tracks credit no one.
        self.assertEqual({k: e["alttitle"] for k, e in entries.items() if "alttitle" in e},
                         {"32gfz1": "Greenflower Zone 1", "32ss": "Special Stage (Old)"})
        self.assertEqual({k: e["authors"] for k, e in entries.items() if "authors" in e},
                         {"32cez1": "Arrow, Clairebun", "32ss": "NotQuiteHere",
                          "32cred": "SNick!, Arr. by John Tay"})
        for name, entry in entries.items():
            self.assertEqual(entry["soundtestpage"], "1", name)
            self.assertEqual(entry["soundtestcond"], "X7" if name == "32cez1" else "0", name)
            # Songs played once stop there, the looping speed shoes do not.
            once = name in ("32aclr", "321up", "32invc", "32drwn", "32chao", "32over")
            self.assertEqual(entry.get("stoppingtime"), f"{lengths[name.upper()]:.3f}" if once else None, name)
        # A track without notes keeps SRB2's 120 BPM.
        self.assertEqual({k: e["bpm"] for k, e in entries.items() if "bpm" in e}, {"32gfz1": "138.47"})
        with mock.patch("srb32x.musicdef.decompress", lambda data: data):
            with self.assertRaises(ValueError):
                musicdef(lumps([("VGM_NEW", tiny_vgm())]), files, course, special, hidden)
            songs["VGM_BOSS"] = tiny_vgm(track="SRB2_BOSS")
            with self.assertRaises(ValueError):
                musicdef(lumps(), files, course, special, hidden)

        # Optional 32X menu, Continue, and Intermission tracks slot cleanly into MUSICDEF.
        songs["VGM_BOSS"] = tiny_vgm()
        arr = chsel.ARRANGERS
        tracks_with_extra = {
            **songs,
            "VGM_CHSEL": tiny_vgm(rows(6, 64), track="Get ready!", author=f"clairebun, {arr}"),
            "VGM_RECAT": tiny_vgm(rows(7.5, 64), track="Record Attack", author=f"clairebun, {arr}"),
            "VGM_NITA": tiny_vgm(rows(20 / 3, 64), track="NiGHTS Mode", author=f"clairebun, Arrow, {arr}"),
            "VGM_SPEC8": tiny_vgm(rows(43 / 8, 64), track="Marathon Run", author=f"clairebun, {arr}"),
            "VGM_CONT": tiny_vgm(rows(7, 32), track="Continue?", author=f"clairebun, {arr}"),
            "VGM_INTER": tiny_vgm(rows(7.5, 64), track="Intermission", author=f"clairebun, Masato Nakamura, {arr}"),
        }
        files_with_extra = {
            **files,
            "Music/O_32CHSL.ogg": tiny_ogg(50.526),
            "Music/O_32RECA.ogg": tiny_ogg(80.633),
            "Music/O_32NITA.ogg": tiny_ogg(45.333),
            "Music/O_32SPC8.ogg": tiny_ogg(154.800),
            "Music/O_32CONT.ogg": tiny_ogg(11.731),
            "Music/O_32INTR.ogg": tiny_ogg(94.000),
        }
        rendered = musicdef(lumps(), files_with_extra, course, special, hidden, tracks_with_extra)
        entries = read_musicdef(rendered)
        self.assertEqual(list(entries)[:6], ["32ntro", "32chsl", "32reca", "32nita", "32spc8", "32gfz1"])
        self.assertEqual(list(entries)[-3:], ["32over", "32cont", "32intr"])
        self.assertEqual(entries["32chsl"]["title"], "32X Character Select")
        self.assertEqual(entries["32chsl"]["alttitle"], "Get ready!")
        self.assertEqual(entries["32chsl"]["authors"], f"clairebun, {arr}")
        self.assertEqual(entries["32chsl"]["soundtestpage"], "1")
        self.assertEqual(entries["32chsl"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32chsl"])
        self.assertAlmostEqual(float(entries["32chsl"]["bpm"]), 150.0, delta=0.05)
        self.assertEqual(entries["32reca"]["title"], "32X Record Attack")
        self.assertEqual(entries["32reca"]["alttitle"], "Record Attack")
        self.assertEqual(entries["32reca"]["authors"], f"clairebun, {arr}")
        self.assertEqual(entries["32reca"]["soundtestpage"], "1")
        self.assertEqual(entries["32reca"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32reca"])
        self.assertAlmostEqual(float(entries["32reca"]["bpm"]), 120.0, delta=0.05)
        self.assertEqual(entries["32nita"]["title"], "32X NiGHTS Mode")
        self.assertEqual(entries["32nita"]["alttitle"], "NiGHTS Mode")
        self.assertEqual(entries["32nita"]["authors"], f"clairebun, Arrow, {arr}")
        self.assertEqual(entries["32nita"]["soundtestpage"], "1")
        self.assertEqual(entries["32nita"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32nita"])
        self.assertAlmostEqual(float(entries["32nita"]["bpm"]), 135.0, delta=0.05)
        self.assertEqual(entries["32spc8"]["title"], "32X Marathon Run")
        self.assertEqual(entries["32spc8"]["alttitle"], "Marathon Run")
        self.assertEqual(entries["32spc8"]["authors"], f"clairebun, {arr}")
        self.assertEqual(entries["32spc8"]["soundtestpage"], "1")
        self.assertEqual(entries["32spc8"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32spc8"])
        self.assertAlmostEqual(float(entries["32spc8"]["bpm"]), 83.72, delta=0.05)
        self.assertEqual(entries["32cont"]["title"], "32X Continue")
        self.assertEqual(entries["32cont"]["alttitle"], "Continue?")
        self.assertEqual(entries["32cont"]["authors"], f"clairebun, {arr}")
        self.assertEqual(entries["32cont"]["soundtestpage"], "1")
        self.assertEqual(entries["32cont"]["soundtestcond"], "0")
        self.assertEqual(entries["32cont"]["stoppingtime"], "11.731")
        self.assertEqual(entries["32intr"]["title"], "32X Intermission")
        self.assertEqual(entries["32intr"]["alttitle"], "Intermission")
        self.assertEqual(entries["32intr"]["authors"], f"clairebun, Masato Nakamura, {arr}")
        self.assertEqual(entries["32intr"]["soundtestpage"], "1")
        self.assertEqual(entries["32intr"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32intr"])
        self.assertAlmostEqual(float(entries["32intr"]["bpm"]), 120.0, delta=0.05)

    def test_separate_menu_music_guards_gameplay(self):
        script = (Path(__file__).resolve().parents[1] / "srb32x" / "separate.lua").read_text(encoding="utf-8")
        self.assertRegex(
            script,
            r"local function owns_title\(\)\s+return gamestate != GS_LEVEL and titlemap and level\.which\(titlemap\) == \"title\"\s+end",
        )
        for src, dst in (("_title", "32NTRO"), ("_chsel", "32CHSL"), ("_recat", "32RECA"),
                         ("_nitat", "32NITA"), ("spec8", "32SPC8")):
            self.assertRegex(
                script,
                re.compile(rf'name == "{src}".*?if owns_title\(\) then\s+return "{dst}"', re.S),
            )
        self.assertRegex(
            script,
            re.compile(r'name == "_inter" and inter and gamestate == GS_INTERMISSION and converted\(\) then\s+return "32INTR"', re.S),
        )

    def test_looping_stereo_percussion(self):
        events = [(4, 1, 64, 0), (2, 1, 64, 255)]
        drums = {1: [256, 512]}
        # The left drum rings one PWM sample past the end. The first pass
        # stays clean. The second pass starts with the tail over the drum
        # at the loop point, and the loop moves forward to match.
        ticks, loop, events = extend(events, drums, 6, 2)
        self.assertEqual((ticks, loop, events[2:]), (8, 4, [(6, 1, 64, 255)]))
        pcm = percussion(events, drums, ticks)
        # sh2_mixer.s crossfades linearly in 10-bit PWM units: a hard-panned
        # hit plays at ((255*64*64)>>10) on its side and 0 on the other.
        hard = (255 * 64 * 64) >> 10
        s1, s2 = (256 * hard) >> 16, (512 * hard) >> 16
        expected = (0, 0, 0, s1, s1, s2, s2, s1)
        self.assertEqual(tuple(round(v * PWM_CENTER) for v in struct.unpack("<8f", pcm)), expected)
        # A jingle played once simply ends after the tail.
        self.assertEqual(extend([(4, 1, 64, 0)], drums, 6, None)[:2], (8, None))

    def test_loop_skips_intro_tails(self):
        # A long hit just before the source loop point (PWM sample 2) rings
        # 3 samples into the loop, past the 1-sample tail at the end. Only
        # the first pass has it, so the loop must start after it ends:
        # 6 ticks later, not the 2 the end tail alone would need.
        drums = {1: [16384]*4, 2: [4096]*2}
        events = [(2, 1, 64, 128), (11, 2, 64, 128)]
        ticks, loop, events = extend(events, drums, 12, 4)
        self.assertEqual((ticks, loop, events[2:]), (18, 10, []))
        pcm = struct.unpack("<18f", percussion(events, drums, ticks))
        lv = ((255 - 128) * 64 * 64) >> 10
        hit, tail = (16384 * lv) >> 16, (4096 * lv) >> 16
        # The jump from the end back to sample 5 lands after the intro hit,
        # on the loop's own last hit.
        self.assertEqual([round(v * PWM_CENTER) for v in pcm[::2]], [0, hit, hit, hit, hit, tail, tail, 0, 0])

    def test_percussion_pwm_rail_and_voice_limit(self):
        # S_Update clamps the 10-bit PWM sum to [PWM_MIN, PWM_MAX] centered
        # at PWM_CENTER (515), matching [-513, +517] around center. Use
        # distinct drum IDs so S_AllocateChannel does not deduplicate them.
        drums = {1: [30000], 2: [30000], 3: [30000], 4: [-30000], 5: [-30000], 6: [-30000],
                 7: [4096] * 4, 8: [8192] * 4}
        hi_pcm = struct.unpack("<2f", percussion([(0, i, 64, 128) for i in (1, 2, 3)], drums, 2))
        lo_pcm = struct.unpack("<2f", percussion([(0, i, 64, 128) for i in (4, 5, 6)], drums, 2))
        self.assertEqual([round(v * PWM_CENTER) for v in hi_pcm], [PWM_MAX - PWM_CENTER] * 2)
        self.assertEqual([round(v * PWM_CENTER) for v in lo_pcm], [PWM_MIN - PWM_CENTER] * 2)

        # S_AllocateChannel rejects duplicate identical drums at the same
        # instant unless the new hit is louder, in which case it overlays.
        rv = (128 * 64 * 64) >> 10
        one = (4096 * rv) >> 16
        dup_quiet = struct.unpack("<8f", percussion([(0, 7, 64, 128), (0, 7, 32, 128)], drums, 8))
        self.assertEqual(round(dup_quiet[1] * PWM_CENTER), one)
        dup_loud = struct.unpack("<8f", percussion([(0, 7, 32, 128), (0, 7, 64, 128)], drums, 8))
        self.assertEqual(round(dup_loud[1] * PWM_CENTER), one)

        # All 8 equal-priority drum slots busy: a 9th hit at sample 1 steals
        # slot 0 (truncating the earliest voice at sample 1).
        eight = [(0, 7, 32, 128)] + [(0, 10 + i, 32, 128) for i in range(PWM_CHANNELS - 1)]
        bank = {7: [4096] * 4, 8: [8192] * 4, **{10 + i: [4096] * 4 for i in range(PWM_CHANNELS - 1)}}
        ninth = eight + [(2, 8, 32, 128)]
        rv32 = (128 * 32 * 64) >> 10
        s3, s4 = (4096 * rv32) >> 16, (8192 * rv32) >> 16
        mixed = struct.unpack("<8f", percussion(ninth, bank, 8))
        self.assertEqual([round(v * PWM_CENTER) for v in mixed[1::2]],
                         [PWM_CHANNELS * s3, (PWM_CHANNELS - 1) * s3 + s4,
                          (PWM_CHANNELS - 1) * s3 + s4, (PWM_CHANNELS - 1) * s3 + s4])

    def test_join_loop_declicks_only_end(self):
        # Continuous VGM rendering already contains pass 2 across [ticks..total];
        # join_loop must preserve everything except the final 128-sample wrap.
        total, loop = 400, 200
        samples = [i for i in range(total) for _ in (0, 1)]
        raw = array("h", samples)
        if sys.byteorder == "big":
            raw.byteswap()
        out = array("h", join_loop(raw.tobytes(), loop, total))
        if sys.byteorder == "big":
            out.byteswap()
        self.assertEqual(len(out), 2 * total)
        self.assertEqual(list(out[:2 * (total - 128)]), samples[:2 * (total - 128)])
        # Final sample blends 128/129 toward sample loop-1 (199).
        self.assertEqual(out[-1], round(399 + (199 - 399) * 128 / 129))

    def test_cartridge_drum_formats(self):
        # S_SetChannelData plays PCM and IMA ADPCM and silences the rest,
        # including MS ADPCM, the format of the THZ1 open hi-hat. It also
        # needs the data chunk's header within the first 60 bytes.
        def wav(fmt, extensible=False, data=b"\0\0\x10\x00", extra=b""):
            body = struct.pack("<HHIIHH", 0xfffe if extensible else fmt, 1, 22050, 44100, 2, 16)
            if extensible:
                body += struct.pack("<HHI", 22, 16, 4) + struct.pack("<I", fmt) + bytes.fromhex("00001000800000aa00389b71")
            body += extra
            fmt_chunk = b"fmt " + struct.pack("<I", len(body)) + body
            chunk = b"data" + struct.pack("<I", len(data)) + data
            return b"RIFF" + struct.pack("<I", 4+len(fmt_chunk)+len(chunk)) + b"WAVE" + fmt_chunk + chunk
        self.assertEqual(wav_format(wav(0x11)), 0x11)
        self.assertEqual(wav_format(wav(1, extensible=True)), 1)
        self.assertEqual(wav_format(wav(2)), 2)
        self.assertIsNone(wav_format(b"\x10\0\0\0raw"))
        self.assertEqual(set(PLAYABLE), {1, 0x11})
        # A 20-byte format chunk puts the data header at byte 40, a 36-byte
        # one at 56, both within reach. The 40-byte extensible header puts
        # it at 60, just past the cartridge's scan.
        self.assertTrue(cartridge_plays(wav(0x11)))
        self.assertTrue(cartridge_plays(wav(1, extra=bytes(20))))
        self.assertFalse(cartridge_plays(wav(0x11, extra=bytes(24))))
        self.assertFalse(cartridge_plays(wav(1, extensible=True)))
        self.assertFalse(cartridge_plays(wav(2)))
        self.assertFalse(cartridge_plays(b"\x10\0\0\0raw"))
        names = [("DS_START", b""), ("DRKICK1", wav(1)), ("DRMSAD1", wav(2)), ("DRRAW", b"\x02\0raw"),
                 ("DRSNARE1", wav(1, extra=bytes(20))), ("DRTOM1", wav(1, extensible=True)), ("DS_END", b"")]
        lumps = [Lump(k, len(v), False, memoryview(v)) for k, v in names]
        drums = drum_bank(lumps)
        self.assertEqual(sorted(drums), [1, 4])
        self.assertEqual(list(drums[1]), [0, 16])
        events = [(0, 1, 60, 128), (0, 2, 60, 128), (2, 3, 60, 128), (4, 4, 60, 128), (5, 5, 60, 128)]
        self.assertEqual(playable(events, drums), [events[0], events[3]])

    def test_reject_matrix(self):
        # Upper triangle for three sectors, only sectors zero and two occluded.
        self.assertEqual(expand_reject(b"\x04", 3), b"\x44\x00")
        with self.assertRaises(ValueError):
            expand_reject(b"\x00", 4)

    def test_light_levels(self):
        # r_local.h HWLIGHT: one colormap row for every 16 light levels,
        # each about 1/16 darker, at any distance.
        self.assertEqual(len(LIGHT_LEVELS), 16)
        self.assertEqual([light_level(n) for n in (255, 240, 239, 184, 144, 112, 0)],
                         [255, 255, 228, 192, 176, 160, 79])
        self.assertEqual(list(LIGHT_LEVELS), sorted(set(LIGHT_LEVELS), reverse=True))
        for row, level in enumerate(LIGHT_LEVELS):
            cartridge = 1 - row/16
            self.assertAlmostEqual(mean_brightness(level), cartridge, delta=0.035)
            if 4 <= row <= 12:
                # SRB2 used to show the cartridge levels about half as bright.
                self.assertLess(mean_brightness(255 - 16*row - 8), cartridge - 0.1)

    def test_map_expansion(self):
        self.assertEqual(signed12(0xfff), -1)
        data = {
            "VERTEXES": struct.pack(">hhhh", 0, -8, 32, 24),
            "LINEDEFS": struct.pack(">4H", 0, 1, 0, 0),
            "LDFLAGS": struct.pack(">HBB", 32, 232, 4),
            "SIDEDEFS": struct.pack("<HBBH", 0, 0, 254, 0xffff),
            "SIDETEX": bytes([1, 2, 3]),
            "SECTORS": struct.pack("<hh5Bx", -16, 160, 1, 255, 192, 1, 4),
            "THINGS": (struct.pack("<hhHHH", 1, 2, 90, 1, 7)
                       + struct.pack("<hhHHH", 4, 5, 0, 523 | 0x1000, 0)
                       + struct.pack("<hhHHH", 6, 7, 0, 300, 1)),
            "SEGS": struct.pack(">8H", 0, 1, 0, 0, 1, 0, 5, 0),
            "SSECTORS": struct.pack(">6H", 0, 0, 1, 0, 2, 0),
            "NODES": struct.pack(">4h4H", 0, -8, 32, 32, 32768, 32769, 0, 0),
            "REJECT": b"\0",
        }
        parts = {k: Lump(k, len(v), False, memoryview(v)) for k, v in data.items()}
        lumps = read_pwad(convert_map("X2", parts, {1:b"T", 2:b"M", 3:b"B"},
                                      {1:b"F", 255:b"F_SKY1"}, set()))
        self.assertEqual(struct.unpack("<7H", lumps["LINEDEFS"]), (0, 1, 4, 302, 4, 0, 0))
        self.assertEqual(struct.unpack_from("<hh", lumps["SIDEDEFS"]), (-1, -2))
        self.assertEqual(lumps["SIDEDEFS"][4:28:8], b"TBM")
        self.assertEqual(list(struct.iter_unpack("<hhHHH", lumps["THINGS"])),
                         # The cartridge floats rings at z 0 by 24 units; SRB2 does that via Ambush.
                         # It reads no other flag on rings.
                         [(1, 2, 90, 1, 0), (6, 7, 0, 300, 8)])
        self.assertEqual(struct.unpack_from("<HH", lumps["SECTORS"], 20), (200, 0x2000))
        # ZDoom extended nodes in NODES alone, built from the cartridge's segs.
        self.assertEqual((lumps["SEGS"], lumps["SSECTORS"]), (b"", b""))
        extra, sizes, segs, tree = extended_nodes(lumps)
        self.assertEqual((extra, sizes, segs), ([], [1, 1], [(0, 1, 0, 0), (1, 0, 0, 1)]))
        self.assertEqual(tree, [((0, -8, 32, 32), (24, -8, 0, 32), (24, -8, 0, 32), 0x80000000, 0x80000001)])

        # An internal line with only back segs needs both pieces on
        # the front too, even when the cartridge split it.
        one = parts.copy()
        vertices = data["VERTEXES"] + struct.pack(">hh", 16, 8)
        back = struct.pack(">8H", 1, 2, 1, 0, 2, 0, 1, 0)
        one["VERTEXES"] = Lump("VERTEXES", len(vertices), False, memoryview(vertices))
        one["SEGS"] = Lump("SEGS", len(back), False, memoryview(back))
        rebuilt = read_pwad(convert_map("X2", one, {1:b"T", 2:b"M", 3:b"B"},
                                       {1:b"F", 255:b"F_SKY1"}, set()))
        _, sizes, restored, _ = extended_nodes(rebuilt)
        self.assertEqual(sizes, [2, 2])
        self.assertCountEqual(restored, [(1, 2, 0, 1), (2, 0, 0, 1), (0, 2, 0, 0), (2, 1, 0, 0)])

        # The same byte on an unaudited map must still produce a warning.
        for slot, code, known in (("X5", 158, True), ("X7", 158, False), ("X5", 253, False)):
            flags = struct.pack(">HBB", 0x41, code, 64)
            parts["LDFLAGS"] = Lump("LDFLAGS", 4, False, memoryview(flags))
            warnings = set()
            converted = convert_map(slot, parts, {1:b"T", 2:b"M", 3:b"B"},
                                    {1:b"F", 255:b"F_SKY1"}, warnings)
            self.assertEqual(read_pwad(converted)["THINGS"][10:-2], data["THINGS"][10:-2])
            self.assertEqual(read_pwad(converted)["THINGS"][-2:], b"\x08\x00")
            line = read_pwad(converted)["LINEDEFS"]
            self.assertEqual(struct.unpack("<7H", line), (0, 1, 0x45, 0, 64, 0, 0))
            expected = set() if known else {f"{slot}: disabled unknown line special {code}"}
            self.assertEqual(warnings, expected)

        # P_PlayerInSpecialSector only kills in specials 6 and 7, and
        # only 6 tilts the camera. Specials SRB2 reads as pits stay safe.
        for special, expected in ((6, 7), (7, 0), (13, 0)):
            sector = struct.pack("<hh5Bx", -16, 160, 1, 255, 192, special, 4)
            parts["SECTORS"] = Lump("SECTORS", len(sector), False, memoryview(sector))
            converted = read_pwad(convert_map("X5", parts, {1:b"T", 2:b"M", 3:b"B"},
                                              {1:b"F", 255:b"F_SKY1"}, set()))
            self.assertEqual(struct.unpack_from("<H", converted["SECTORS"], 22)[0], expected)

        # Raised things keep their height and horizontal springs stay on the floor.
        things = (struct.pack("<hhHHH", 1, 2, 90, 1, 0)
                  + struct.pack("<hhHHH", 0, 0, 0, 300, 16 | 8)
                  + struct.pack("<hhHHH", 0, 0, 0, 558, 8))
        parts["THINGS"] = Lump("THINGS", len(things), False, memoryview(things))
        # A 16-unit conveyor scrolls 2*16 units per 30 Hz tick. SRB2 moves
        # (offset/32) units per 35 Hz tick when ML_EFFECT6 is set. The
        # texture scroll carries nothing. world.lua moves only players.
        vertices = struct.pack(">hhhh", 0, 0, 16, 0)
        parts["VERTEXES"] = Lump("VERTEXES", 8, False, memoryview(vertices))
        flags = struct.pack(">HBB", 0, 251, 4)
        parts["LDFLAGS"] = Lump("LDFLAGS", 4, False, memoryview(flags))
        belts = {}
        converted = read_pwad(convert_map("X5", parts, {1:b"T", 2:b"M", 3:b"B"},
                                          {1:b"F", 255:b"F_SKY1"}, set(), conveyors=belts))
        self.assertEqual([t[4] for t in struct.iter_unpack("<hhHHH", converted["THINGS"])], [0, 16, 0])
        line = struct.unpack("<7H", converted["LINEDEFS"])
        self.assertEqual((line[2] & 8192, line[3], line[5]), (8192, 510, 1))
        self.assertEqual(struct.unpack_from("<h", converted["SIDEDEFS"], 30)[0], 878)
        self.assertEqual(struct.unpack_from("<h", converted["SIDEDEFS"], 0)[0], -1)
        self.assertEqual(belts, {0: (32, 0)})

        # Crushers run in lifts.lua at the cartridge rate: half the line
        # length in quarter units per tick up, an eighth of it down.
        for code, top in ((61, 160), (62, 160)):
            flags = struct.pack(">HBB", 0, code, 4)
            parts["LDFLAGS"] = Lump("LDFLAGS", 4, False, memoryview(flags))
            movers = []
            converted = read_pwad(convert_map("X5", parts, {1:b"T", 2:b"M", 3:b"B"},
                                              {1:b"F", 255:b"F_SKY1"}, set(), movers=movers))
            line, helper = struct.iter_unpack("<7H", converted["LINEDEFS"])
            self.assertEqual(line[3], 0)
            self.assertEqual(movers, [f"{{0,{code},{8 << 14},{2 << 14},-15,{top}}}"])
            # An idle Thwomp on the moved sector's own boundary makes SRB2
            # interpolate both planes. Its tag matches no sector.
            self.assertEqual(helper, (0, 1, 4, 251, 32767, 1, 2))
            sides = list(struct.iter_unpack("<hh8s8s8sH", converted["SIDEDEFS"]))
            self.assertEqual(sides[1:], [(0, 0, b"-\0\0\0\0\0\0\0", b"-\0\0\0\0\0\0\0",
                                          b"-\0\0\0\0\0\0\0", 0)]*2)

    def test_middle_texture_flag(self):
        """Line flag 512 is the cartridge's ML_MIDTEXTUREBLOCK, a solid front
        middle in P_TryMove (p_move.c:244-291). SRB2's ML_MIDSOLID does that
        only on lines without a special, and on water means FOF_COLORMAPONLY."""
        def convert(bits, code, middle, offset=0, tag=0, back=0):
            # The segs belong to a two-sided line 0. A one-sided line to
            # test follows it, and its middle shares the sidedef.
            lines, flags = [(0, 1, 0, back)], [(bits, code, tag)]
            if back == 65535:
                lines, flags = [(0, 1, 0, 0)] + lines, [(0, 0, 0)] + flags
            data = {
                "VERTEXES": struct.pack(">hhhh", 0, -8, 32, 24),
                "LINEDEFS": b"".join(struct.pack(">4H", *line) for line in lines),
                "LDFLAGS": b"".join(struct.pack(">HBB", *f) for f in flags),
                "SIDEDEFS": struct.pack("<HBBH", 0, 0, offset & 255, (offset >> 8 & 15) << 12),
                "SIDETEX": bytes([1, middle, 3]),
                "SECTORS": struct.pack("<hh5Bx", -16, 160, 1, 255, 192, 0, tag),
                "THINGS": struct.pack("<hhHHH", 1, 2, 90, 1, 0),
                "SEGS": struct.pack(">8H", 0, 1, 0, 0, 1, 0, 5, 0),
                "SSECTORS": struct.pack(">6H", 0, 0, 1, 0, 2, 0),
                "NODES": struct.pack(">4h4H", 0, -8, 32, 32, 32768, 32769, 0, 0),
                "REJECT": b"\0",
            }
            parts = {k: Lump(k, len(v), False, memoryview(v)) for k, v in data.items()}
            m = read_pwad(convert_map("X5", parts, {0: b"Z", 1: b"T", 2: b"M", 3: b"B"},
                                      {1: b"F", 255: b"F_SKY1"}, set(), wall_heights={2: 64}))
            line = struct.unpack_from("<7H", m["LINEDEFS"], 14*(len(lines)-1))
            middle = struct.unpack_from("<8s", m["SIDEDEFS"], 30*line[5]+20)[0].rstrip(b"\0")
            return line[2], line[3], middle

        # A two-sided fence keeps it, as SRB2's ML_MIDSOLID, with its pegging.
        self.assertEqual(convert(512 | 16, 0, 2), (512 | 16 | 4, 0, b"M"))
        # Water and one-sided walls lose it.
        self.assertEqual(convert(512, 120, 2, tag=4, back=65535)[:2], (0, 120))
        self.assertEqual(convert(512, 0, 2, back=65535), (0, 0, b"M"))
        # The cartridge draws no two-sided middle of texture 0 but collides
        # with it, so SRB2 gets a transparent wall of that size.
        self.assertEqual(convert(512, 0, 0)[2], b"XWCLEAR")
        self.assertEqual(convert(0, 0, 0)[2], b"-")
        # ML_DONTPEGBOTTOM, SRB2's ML_MIDPEG, pegs the middle to the floor:
        # 100 units up it shows, 100 units down it is left out.
        self.assertEqual(convert(16, 0, 2, 100)[2], b"M")
        self.assertEqual(convert(16, 0, 2, -100)[2], b"-")
        self.assertEqual(convert(0, 0, 2, 100)[2], b"-")
        self.assertEqual(convert(0, 0, 2, -100)[2], b"M")

    def test_shared_sky_patch(self):
        data = _patch([bytes([c, 255, c]) for c in (7, 8, 255, 0)])
        w, h, x, y, left, center, right = struct.unpack_from("<4H3I", data)
        self.assertEqual((w, h, x, y), (3, 4, 0, 0))
        self.assertEqual(left, right)
        self.assertEqual(data[center], 255)
        # Two opaque posts. Index zero is white in SRB2, not a hole.
        self.assertEqual(data[left:center], bytes([0, 2, 0, 7, 8, 0, 3, 1, 0, 0, 0, 255]))

    def test_hidden_sky_rows(self):
        # The front plane moves faster and has a hole just before its
        # opaque tail. Test both sides of zero and a partial step.
        heights = [-4, -1, 0, 2, 4]
        layers = [(-1, 4, [b"ab"]*1026),
                  (2, 2, [b"c\xff", b"\xffd"]+[b"ef"]*1024),
                  (6, 1, [b"\xffg"]+[b"hi"]*1024)]

        def render(z):
            image = bytearray(2048)
            for top, step, rows in layers:
                for y, row in enumerate(rows, top+z//step):
                    if 0 <= y < 1024:
                        for x, pixel in enumerate(row):
                            if pixel != 255:
                                image[2*y+x] = pixel
            return image

        expected = [render(z) for z in heights]
        _trim_layers(layers, heights)
        self.assertEqual([render(z) for z in heights], expected)
        self.assertEqual([len(rows) for _, _, rows in layers], [6, 7, 1022])

    def test_wide_sky_alignment(self):
        # A turn starts 160 source pixels into the plane. Pin every fifth
        # source pixel, including the first one after the texture wraps.
        row = list(range(256))
        panorama, = _wide_sky_rows([row])
        self.assertEqual(len(panorama), 1024)
        self.assertEqual(panorama[::4], [(160 + 5*i) % 256 for i in range(256)])
        # Exercise every position of a one-pixel mast within a five-column
        # group, including the seam. A crossbar must not break the mast.
        mast = [None]*256
        mast[159] = 1
        bar = mast.copy()
        bar[157:162] = [1]*5
        top, middle, bottom = _wide_sky_rows([mast, bar, mast])
        self.assertEqual(top.count(1), 5)
        self.assertEqual(top, bottom)
        self.assertTrue(all(middle[x] for x, pixel in enumerate(top) if pixel))

    def test_sky_alignment(self):
        # At angle zero the center samples column 128. Put a single
        # pixel there one line above the console's waterline.
        data = bytearray(struct.pack(">BBH", 0, 128, 0)*1024 + b"\x01")
        struct.pack_into(">BBH", data, 128*4, 1, 127, 0)
        lumps = {"SKY": Lump("SKY", len(data), False, memoryview(data))}
        palette = b"".join(bytes([i])*3 for i in range(256))
        for level, offset, waterline in (("30", -52, 13), ("1", -30, 8)):
            info = dict(mapnumber=level, skyoffsety=offset, skytopcolor=2, skybottomcolor=3)
            rows = list(sky_rows(lumps, "SKY", palette, info))
            self.assertEqual(len(rows), 1024)
            self.assertEqual(len(rows[0]), 1024)
            line = len(rows)//2+waterline
            self.assertEqual(rows[line-1][:2], [bytes([1])*3, bytes([2])*3])
            self.assertEqual(rows[line][0], bytes([3])*3)

    def test_character_split(self):
        """32X Sonic's skin, portrait, Lua and named sounds leave the level
        files. A sound both packs' Lua names stays in both."""
        source = Path(__file__).resolve().parents[1] / "srb32x"
        files = {"Sounds/DSX3262.wav": b"jump", "Sounds/DSX32NGS.wav": b"no lock",
                 "Sounds/DSX32B6.wav": b"zoom", "Sounds/DSX324A.wav": b"enemy",
                 "Music/O_32LIFE.ogg": b"life", "Sounds/DSPOP.wav": b"pop", "Graphics/X32CHAR.png": b"portrait",
                 "Lua/enemies.lua": b"freeslot('sfx_x324a','sfx_x32b6')"}
        graphics = {"Skins/32X/STNDA1.png": b"stand", "Sprites/XOSSA1.png": b"crawla"}
        character = split(files, graphics)
        self.assertEqual(set(files), {"Sounds/DSX32B6.wav", "Sounds/DSX324A.wav", "Sounds/DSPOP.wav",
                                      "Lua/enemies.lua"})
        self.assertEqual(character["Music/O_32LIFE.ogg"], b"life")
        self.assertEqual(character["Sounds/DSX32B6.wav"], files["Sounds/DSX32B6.wav"])
        for key in ("Sounds/DSX3262.wav", "Sounds/DSX32NGS.wav", "Graphics/X32CHAR.png",
                    "Skins/32X/STNDA1.png", "SOC/32XSONIC.soc", *CHARACTER_LUA):
            self.assertIn(key, character)
        self.assertNotIn("Sprites/XOSSA1.png", character)
        self.assertEqual(character["Skins/32X/S_SKIN"], (source / "S_SKIN").read_bytes())
        keys = list(character)
        self.assertLess(keys.index("Skins/32X/S_SKIN"), keys.index("Skins/32X/STNDA1.png"))
        soc = character["SOC/32XSONIC.soc"].decode()
        self.assertIn("TagTextColor = SKINCOLOR_RED", soc)
        self.assertIn("TagOutlineColor = SKINCOLOR_YELLOW", soc)
        self.assertIn("OppositeColor = SKINCOLOR_YELLOW", soc)
        # The layout of SRB2's own descriptions (characters.pk3 SOC/Characters.txt).
        text = soc.split("PlayerText = ")[1].split("\n#\n")[0]
        self.assertEqual(text.split("\n\n")[0], "^532X Sonic^0 is slower, but easier to handle. "
                         "He jumps higher than most characters and can lock onto targets.")
        self.assertIn("Press Spin before impact to cancel lock-on but preserve momentum.", text)
        self.assertEqual([p.split("\n")[0][:11] for p in text.split("\n\n")],
                         ["^532X Sonic", "^5Ability:^", "^5Tip:^0 Ho"])

    def test_character_lua_needs_no_level_pack(self):
        """The character pack's Lua names nothing only the level pack defines,
        and the level pack reaches it only through rawget."""
        source = Path(__file__).resolve().parents[1] / "srb32x"
        for name in CHARACTER_LUA.values():
            text = (source / name).read_text()
            self.assertNotRegex(text, r"spstage_start|sstage_start|MT_XMBROWN|SPR_X|campaign\(", name)
            self.assertNotRegex(text, r"(?<!rawget\(_G,\")x32level\b(?!\")", name)
        for name in ("campaign.lua", "enemies.lua", "objects.lua", "secrets.lua", "world.lua", "demo.lua"):
            text = (source / name).read_text()
            self.assertNotRegex(text, r"(?<!rawget\(_G,\")x32sonic\b(?!\")", name)
            self.assertNotIn("sfx_x32ngs", text, name)

    def test_output_is_a_directory(self):
        result = subprocess.run([sys.executable, "-m", "srb32x", "missing.zip", "-o", "build/SCL_SRB32X.pk3"],
                                cwd=Path(__file__).resolve().parents[1], capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn(f"-o names a directory: the converter writes {CHARACTER_PACK}, "
                      f"{LEVEL_PACK}, and {ELEMENTAL_PACK}", result.stderr)

    def test_elemental_without_rom_or_audio_tools(self):
        with tempfile.TemporaryDirectory() as folder:
            result = converter("--elemental-only", "-o", folder)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("SRB32X Elemental Shield", result.stdout)
            pack = Path(folder)/"L_SRB32X-Elemental-Shield.pk3"
            self.assertEqual(list(Path(folder).iterdir()), [pack])
            with zipfile.ZipFile(pack) as archive:
                self.assertEqual(archive.namelist(), ["Lua/elemental.lua"])
                self.assertEqual(archive.read("Lua/elemental.lua"),
                                 b"local standalone = true\n" + (ROOT/"srb32x/elemental.lua").read_bytes())
            result = converter("--elemental-only", "--release-version", "1.2.0", "-o", folder)
            self.assertEqual(result.returncode, 0, result.stderr)
            release = Path(folder)/"L_SRB32X-Elemental-Shield_v1.2.0.pk3"
            self.assertEqual(release.read_bytes(), pack.read_bytes())

            result = converter("--elemental-only", "--release-version", "v1.2.0-rc.1", "-o", folder)
            self.assertEqual(result.returncode, 0, result.stderr)
            prerelease = Path(folder)/"L_SRB32X-Elemental-Shield_v1.2.0-rc.1.pk3"
            self.assertEqual(prerelease.read_bytes(), pack.read_bytes())

    def test_release_filenames(self):
        # Exercise the build path without a cartridge or audio tools.
        with tempfile.TemporaryDirectory() as folder:
            argv = ["srb32x", "demo.zip", "--release-version", "v1.2.3", "-o", folder]
            with (mock.patch.object(sys, "argv", argv), mock.patch.object(cli, "load"),
                  mock.patch.object(cli, "check_tools"), mock.patch.object(cli, "build", return_value=({}, {}, set())),
                  mock.patch("builtins.print")):
                cli.main()
            self.assertEqual({f.name for f in Path(folder).iterdir()}, {
                "SL_SRB32X_v1.2.3.pk3", "CL_SRB32X-Sonic_v1.2.3.pk3", "L_SRB32X-Elemental-Shield_v1.2.3.pk3"})

        for invalid in ("v", "1", "v1", "1.0", "v1.0", "01.0.0", "1.0.0-01", "1_2_3", "1/2/3", "1.0.0 beta"):
            result = converter("--elemental-only", "--release-version", invalid)
            self.assertEqual(result.returncode, 2, invalid)
            self.assertIn("--release-version", result.stderr)

    def test_load_archives(self):
        """load() reads a raw image or the one ROM in a ZIP and rejects the rest."""
        wad = tiny_wad([("DMAPINFO", DMAPINFO), ("PLAYPALS", bytes(768))],
                       # Executable code before the WAD also names an IWAD.
                       prefix=b"\0"*16 + b"IWAD" + b"\xff"*12)
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)

            def archive(name, members):
                path = folder/name
                with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
                    for member, data in members:
                        z.writestr(member, data)
                return path
            raw = folder/"SRB32X.32x"
            raw.write_bytes(wad)
            good = [raw,
                    # A README and a macOS resource fork beside the ROM.
                    archive("demo.zip", [("README.txt", b"x"), ("__MACOSX/._SRB32X_v0.2a.32x", b"fork"),
                                         ("SRB32X_v0.2a.32x", wad)]),
                    archive("upper.zip", [("rom/SRB32X.BIN", wad)]),
                    archive("wad.zip", [("srb32x.wad", wad)])]
            for path in good:
                lumps = load(path)
                self.assertEqual([(l.name, l.size) for l in lumps], [("DMAPINFO", len(DMAPINFO)),
                                                                     ("PLAYPALS", 768)], path.name)
                self.assertEqual(lumps[0].read(), DMAPINFO)
            big = folder/"big.zip"
            with zipfile.ZipFile(big, "w", zipfile.ZIP_DEFLATED) as z:
                z.writestr("SRB32X.32x", wad + bytes(64*1024*1024))
            for path in (archive("empty.zip", []), archive("readme.zip", [("README.txt", b"x")]),
                         archive("two.zip", [("a.32x", wad), ("b.32x", wad)]),
                         archive("nested.zip", [("inner.zip", good[1].read_bytes())]), big):
                with self.assertRaisesRegex(ValueError, r"expected one \.32x, \.bin, or \.wad", msg=path.name):
                    load(path)
            junk = folder/"junk.32x"
            junk.write_bytes(b"IWAD" + bytes(100))
            with self.assertRaisesRegex(ValueError, "no big-endian WAD"):
                load(junk)
            cut = folder/"cut.32x"
            cut.write_bytes(wad[:-20])
            with self.assertRaisesRegex(ValueError, "no big-endian WAD"):
                load(cut)

    def test_inspect_needs_no_audio_tools(self):
        with tempfile.TemporaryDirectory() as folder:
            source = Path(folder)/"demo.zip"
            with zipfile.ZipFile(source, "w") as z:
                z.writestr("SRB32X_v0.2a.32x", tiny_wad([("DMAPINFO", DMAPINFO)]))
            result = converter("--inspect", source)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.splitlines(), ["MAP01 -> MAPX1 Greenflower VGM_GFZ1",
                                                          "MAP60 -> MAPY0 Special Stage 1 VGM_SPEC"])
            # A conversion checks for FFmpeg first, which also decodes the
            # sound effects, and writes nothing without it.
            out = Path(folder)/"out"
            result = converter(source, "-o", out)
            self.assertEqual(result.returncode, 2)
            self.assertIn("FFmpeg is required", result.stderr)
            self.assertFalse(out.exists())
            result = converter("--inspect", Path(folder)/"missing.zip")
            self.assertEqual(result.returncode, 2)
            self.assertIn("conversion failed: [Errno 2]", result.stderr)

    def test_engine_checked_before_conversion(self):
        """A bad --engine fails at once, before the source is even read."""
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            app = folder/"Sonic Robo Blast 2.app"
            (app/"Contents"/"MacOS").mkdir(parents=True)
            text = folder/"srb2.txt"
            text.write_text("not a program")
            for engine, message in ((folder/"none", "no SRB2 executable at"),
                                    (folder, "is a directory; pass the SRB2 executable"),
                                    (text, "is not executable"),
                                    (app, "is an app without Contents/MacOS/srb2")):
                result = converter("missing.zip", "--engine", engine)
                self.assertEqual(result.returncode, 2, engine)
                self.assertIn("error: --engine: ", result.stderr)
                self.assertIn(message, result.stderr)
            # The bundle names its executable. SRB2's data is in Resources.
            program = app/"Contents"/"MacOS"/"SRB2"
            program.write_text("#!/bin/sh\n")
            program.chmod(0o755)
            with open(app/"Contents"/"Info.plist", "wb") as plist:
                plistlib.dump({"CFBundleExecutable": "SRB2"}, plist)
            result = converter("missing.zip", "--engine", app)
            self.assertIn(f"no srb2.pk3 in {(app/'Contents'/'Resources').resolve()}; pass --engine-data",
                          result.stderr)
            (app/"Contents"/"Resources").mkdir()
            (app/"Contents"/"Resources"/"srb2.pk3").write_bytes(b"")
            self.assertEqual(offscreen.resolve_engine(app), (program.resolve(), (app/"Contents"/"Resources").resolve()))
            # Only now does the converter read the source.
            result = converter(folder/"missing.zip", "--engine", app)
            self.assertIn("conversion failed: [Errno 2]", result.stderr)
            with self.assertRaisesRegex(ValueError, r"no srb2.pk3 in .*data$"):
                offscreen.resolve_engine(program, folder/"data", "--data")

    def test_engine_bundle_with_damaged_metadata(self):
        with tempfile.TemporaryDirectory() as folder:
            app = Path(folder)/"SRB2.app"
            contents = app/"Contents"
            (contents/"MacOS").mkdir(parents=True)
            (contents/"Resources").mkdir()
            (contents/"Resources"/"srb2.pk3").touch()
            program = contents/"MacOS"/"srb2"
            program.touch(mode=0o755)
            for data in (b'<?xml version="1.0"?><plist>', plistlib.dumps([]),
                         plistlib.dumps({"CFBundleExecutable": 123}),
                         plistlib.dumps({"CFBundleExecutable": "../other"})):
                with self.subTest(data=data):
                    (contents/"Info.plist").write_bytes(data)
                    self.assertEqual(offscreen.resolve_engine(app),
                                     (program.resolve(), (contents/"Resources").resolve()))
            program.unlink()
            result = converter("missing.zip", "--engine", app)
            self.assertEqual(result.returncode, 2)
            self.assertIn("is an app without Contents/MacOS/srb2", result.stderr)

    def test_pk3_order(self):
        files = {"Maps/A": b"", "Textures/B": b"", "Maps/C": b"",
                 "Skins/32X/S_SKIN": b"", "Skins/32X/DEADA0": b""}
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)/"out.pk3"
            write_pk3(files, output)
            with zipfile.ZipFile(output) as z:
                self.assertEqual(z.namelist()[:2], ["Maps/A", "Maps/C"])
                self.assertEqual(z.namelist()[2], "Skins/32X/S_SKIN")

    def test_chsel_generator_and_cli_data_validation(self):
        """Synthetic unit tests for srb32x/chsel.py without a ROM or SRB2."""
        chime = chsel.make_chime_sample()
        self.assertEqual(len(chime), 11025)
        self.assertGreater(max(map(abs, chime)), 2000)
        self.assertTrue(all(v % 32 == 0 for v in chime))
        self.assertEqual(chime, chsel.make_chime_sample())

        # extend_orch_hits() copies the caller's bank without mutating it.
        base_drums = {
            18: array("h", [1000] * 12000),
            19: array("h", [900] * 12000),
            26: array("h", [800] * 33000),
        }
        snapshot = {k: array("h", v) for k, v in base_drums.items()}
        extended = chsel.extend_orch_hits(base_drums)
        self.assertEqual(base_drums, snapshot)
        self.assertEqual(extended[chsel.CHIME_SLOT], chime)
        for slot in (18, 19, 26):
            self.assertEqual(extended[slot], base_drums[slot])
        for slot in (chsel.HIT1_EXT, chsel.HIT2_EXT, chsel.HIT4_EXT):
            self.assertEqual(len(extended[slot]), int(22050 * 0.82))

        # Minimal synthetic MIDI exercising compose(), verify(), GD3, and BPM.
        def vlq(n):
            out = [n & 0x7f]
            n >>= 7
            while n:
                out.append(0x80 | (n & 0x7f))
                n >>= 7
            return bytes(reversed(out))

        def track(name, events):
            body = bytearray(b"\x00\xff\x03" + vlq(len(name)) + name.encode("latin1"))
            cur = 0
            for tick, msg in sorted(events, key=lambda e: e[0]):
                body += vlq(tick - cur) + msg
                cur = tick
            body += b"\x00\xff\x2f\x00"
            return b"MTrk" + struct.pack(">I", len(body)) + bytes(body)

        ppqn = 4
        bass_ev = []
        perc_ev = []
        for bar in range(32):
            for beat in range(4):
                t = (bar * 4 + beat) * ppqn
                bass_ev.extend([(t, bytes([0x90, 47, 100])), (t + 2, bytes([0x80, 47, 0]))])
                perc_ev.extend([(t, bytes([0x99, 36, 110])), (t + 1, bytes([0x89, 36, 0]))])
                perc_ev.extend([(t, bytes([0x99, 42, 100])), (t + 1, bytes([0x89, 42, 0]))])
        midi = b"MThd" + struct.pack(">IHHH", 6, 1, 2, ppqn) + track("Bass", bass_ev) + track("!Percussion", perc_ev)

        ids = {"DRKICK2": 15, "DRHIT1": 18, "DRHIT2": 19, "DRHIT4": 26,
               "DRCHIME1": 23, "DRSNARE2": 16, "DRSNARE3": 28, "DRCLAP1": 20,
               "DROHAT1": 17, "DRTMBRN1": 22, "DRCYMCR1": 1, "DRTOM1": 4,
               "DRTOM5": 8, "DRTOM6": 9, "DRBONGO1": 13, "DRBONGO2": 14}
        synth_drums = {i: array("h", [0] * 4000) for i in ids.values()}
        synth_drums[23] = chime
        vgm = chsel.compose(midi, ids)
        chsel.verify(vgm, synth_drums)
        self.assertEqual(vgm, chsel.compose(midi, ids))
        self.assertEqual(gd3(vgm)["track"], "Get ready!")
        self.assertEqual(gd3(vgm)["author"], f"clairebun, {chsel.ARRANGERS}")
        self.assertAlmostEqual(bpm(vgm), 150.0, delta=0.05)

        # --engine-data without --engine validates music.pk3 up front.
        with tempfile.TemporaryDirectory() as folder:
            result = converter("missing.zip", "--engine-data", folder)
            self.assertEqual(result.returncode, 2)
            self.assertIn("--engine-data: no music.pk3", result.stderr)

    def test_conti_generator_synthetic(self):
        """Synthetic unit tests for srb32x/conti.py without a ROM or SRB2."""
        def vlq(n):
            out = [n & 0x7f]
            n >>= 7
            while n:
                out.append(0x80 | (n & 0x7f))
                n >>= 7
            return bytes(reversed(out))

        def track(name, events):
            body = bytearray(b"\x00\xff\x03" + vlq(len(name)) + name.encode("latin1"))
            cur = 0
            for tick, msg in sorted(events, key=lambda e: e[0]):
                body += vlq(tick - cur) + msg
                cur = tick
            body += b"\x00\xff\x2f\x00"
            return b"MTrk" + struct.pack(">I", len(body)) + bytes(body)

        ppqn = 960
        tempo_ev = [(0, b"\xff\x51\x03\x07\xc2\x3a")]
        bass_ev = [(0, bytes([0x90, 41, 110])), (480, bytes([0x80, 41, 0]))]
        vibe_ev = [
            (0, bytes([0x91, 72, 100])), (320, bytes([0x81, 72, 0])),
            (0, bytes([0x91, 84, 100])), (320, bytes([0x81, 84, 0])),
        ]
        piano_ev = []
        for ofs, key in ((0, 60), (55, 63), (107, 65), (222, 69)):
            piano_ev.extend([(ofs, bytes([0x92, key, 100])), (1920, bytes([0x82, key, 0]))])
        perc_ev = [
            (0, bytes([0x99, 36, 127])), (160, bytes([0x89, 36, 0])),
            (0, bytes([0x99, 76, 105])), (160, bytes([0x89, 76, 0])),
            (480, bytes([0x99, 39, 127])), (640, bytes([0x89, 39, 0])),
            (960, bytes([0x99, 81, 127])), (1120, bytes([0x89, 81, 0])),
            (960, bytes([0x99, 84, 100])), (1120, bytes([0x89, 84, 0])),
        ]
        midi = (
            b"MThd" + struct.pack(">IHHH", 6, 1, 5, ppqn)
            + track("Transport", tempo_ev)
            + track("!Percussion", perc_ev)
            + track("Acoustic Bass Rig", bass_ev)
            + track("Protection Vibe", vibe_ev)
            + track("Upright in a Hall", piano_ev)
        )
        drum_names = [
            "DRCYMCR1", "DRKICK1", "DRSNARE1", "DRTOM1", "DRTOM2", "DRTOM3", "DRTOM4",
            "DRTOM5", "DRTOM6", "DRTIMB1", "DRCONGA1", "DRCONGA2", "DRBONGO1", "DRBONGO2",
            "DRKICK2", "DRSNARE2", "DROHAT1", "DRHIT1", "DRHIT2", "DRCLAP1", "DRHIT3",
            "DRTMBRN1", "DRCHIME1", "DRTMPNI1", "DRTMPNI2", "DRHIT4", "DRHIT5", "DRSNARE3",
        ]
        lumps = [Lump("DS_START", 0, False, memoryview(b""))]
        lumps += [Lump(name, 0, False, memoryview(b"")) for name in drum_names]
        lumps.append(Lump("DS_END", 0, False, memoryview(b"")))
        base_drums = {i: array("h", [12000 if k < 200 else 0 for k in range(4000)])
                      for i, name in enumerate(drum_names, 1) if name not in ("DRHIT3", "DRCHIME1")}
        snapshot = {k: array("h", v) for k, v in base_drums.items()}
        vgm, bank = conti.build(midi, lumps, base_drums=base_drums)
        self.assertEqual(base_drums, snapshot)
        self.assertEqual(vgm, conti.build(midi, lumps, base_drums=base_drums)[0])
        self.assertEqual(gd3(vgm)["track"], "Continue?")
        self.assertEqual(gd3(vgm)["author"], f"clairebun, {chsel.ARRANGERS}")
        extra_slots = bank.keys() - base_drums.keys()
        self.assertEqual(len(extra_slots), 7)
        self.assertIn(conti.TREE, extra_slots)
        self.assertTrue(all(x % 32 == 0 for slot in extra_slots for x in bank[slot]))

    def test_recat_generator_synthetic(self):
        """Synthetic unit tests for srb32x/recat.py without a ROM or SRB2."""
        def vlq(n):
            out = [n & 0x7f]
            n >>= 7
            while n:
                out.append(0x80 | (n & 0x7f))
                n >>= 7
            return bytes(reversed(out))

        def track(name, events):
            body = bytearray(b"\x00\xff\x03" + vlq(len(name)) + name.encode("latin1"))
            cur = 0
            for tick, msg in sorted(events, key=lambda e: e[0]):
                body += vlq(tick - cur) + msg
                cur = tick
            body += b"\x00\xff\x2f\x00"
            return b"MTrk" + struct.pack(">I", len(body)) + bytes(body)

        def note_pair(t, dur, ch, key, vel=120):
            return [(t, bytes([0x90 | ch, key, vel])), (t + dur, bytes([0x80 | ch, key, 0]))]

        # Repeat bars 0-7 at bars 32-39 so the synthetic MIDI matches the real loop parity.
        bass_ev, brass_ev, brass2_ev, piano_ev, guitar_ev, strings_ev, saw_ev, sq_ev, org_ev, perc_ev = (
            [], [], [], [], [], [], [], [], [], []
        )
        for measure in (0, 32):
            base = 1920 + 3840 * measure
            bass_ev += note_pair(base, 480, 0, 40)
            brass_ev += note_pair(base, 720, 1, 64)
            brass2_ev += note_pair(base, 720, 2, 57)
            piano_ev += note_pair(base, 480, 3, 60) + note_pair(base, 480, 3, 64)
            guitar_ev += note_pair(base + 480, 240, 4, 55) + note_pair(base + 480, 240, 4, 59)
            strings_ev += note_pair(base, 960, 5, 67) + note_pair(base, 960, 5, 71)
            perc_ev += note_pair(base, 240, 9, 36, 127) + note_pair(base + 960, 240, 9, 40, 120)
        bar16 = 1920 + 3840 * 16
        saw_ev += [(bar16, b"\xe6\x00\x44"), (bar16, b"\xb6\x01\x40")] + note_pair(bar16, 960, 6, 72)
        bar24 = 1920 + 3840 * 24
        sq_ev += note_pair(bar24, 960, 7, 76)
        org_ev += note_pair(bar24, 960, 8, 60) + note_pair(bar24, 960, 8, 67)
        midi = (
            b"MThd" + struct.pack(">IHHH", 6, 1, 11, 960)
            + track("Tempo", [(0, b"\xff\x51\x03\x07\xa1\x20")])
            + track("Bass", bass_ev)
            + track("Brass", brass_ev)
            + track("Brass 2", brass2_ev)
            + track("Piano", piano_ev)
            + track("Guitar", guitar_ev)
            + track("Strings", strings_ev)
            + track("Saw", saw_ev)
            + track("Square", sq_ev)
            + track("Organ", org_ev)
            + track("Percussion", perc_ev)
        )
        drum_names = [
            "DRCYMCR1", "DRKICK1", "DRSNARE1", "DRTOM1", "DRTOM2", "DRTOM3", "DRTOM4",
            "DRTOM5", "DRTOM6", "DRTIMB1", "DRCONGA1", "DRCONGA2", "DRBONGO1", "DRBONGO2",
            "DRKICK2", "DRSNARE2", "DROHAT1", "DRHIT1", "DRHIT2", "DRCLAP1", "DRHIT3",
            "DRTMBRN1", "DRCHIME1", "DRTMPNI1", "DRTMPNI2", "DRHIT4", "DRHIT5", "DRSNARE3",
        ]
        lumps = [Lump("DS_START", 0, False, memoryview(b""))]
        lumps += [Lump(name, 0, False, memoryview(b"")) for name in drum_names]
        lumps.append(Lump("DS_END", 0, False, memoryview(b"")))
        base_drums = {i: array("h", [12000 if k < 200 else 0 for k in range(2000)])
                      for i, name in enumerate(drum_names, 1) if name not in ("DRHIT3", "DRCHIME1")}
        snapshot = {k: array("h", v) for k, v in base_drums.items()}
        vgm = recat.build(midi, lumps, base_drums=base_drums)
        self.assertEqual(base_drums, snapshot)
        self.assertEqual(vgm, recat.build(midi, lumps, base_drums=base_drums))
        self.assertEqual(gd3(vgm)["track"], "Record Attack")
        self.assertEqual(gd3(vgm)["author"], f"clairebun, {chsel.ARRANGERS}")
        with tempfile.TemporaryDirectory() as folder:
            pk3 = Path(folder) / "music.pk3"
            with zipfile.ZipFile(pk3, "w") as archive:
                archive.writestr("Music/D__CHSEL", b"MThd")
            with self.assertRaisesRegex(ValueError, "no Music/D__RECAT"):
                recat.load_midi(pk3)

    def test_nitat_generator_synthetic(self):
        """Synthetic unit tests for srb32x/nitat.py without a ROM or SRB2."""
        def vlq(n):
            out = [n & 0x7f]
            n >>= 7
            while n:
                out.append(0x80 | (n & 0x7f))
                n >>= 7
            return bytes(reversed(out))

        def track(name, events):
            body = bytearray(b"\x00\xff\x03" + vlq(len(name)) + name.encode("latin1"))
            cur = 0
            for tick, msg in sorted(events, key=lambda e: e[0]):
                body += vlq(tick - cur) + msg
                cur = tick
            body += b"\x00\xff\x2f\x00"
            return b"MTrk" + struct.pack(">I", len(body)) + bytes(body)

        def note_pair(t, dur, ch, key, vel=120):
            return [(t, bytes([0x90 | ch, key, vel])), (t + dur, bytes([0x80 | ch, key, 0]))]

        drum_ev = note_pair(0, 120, 9, 40, 100) + note_pair(960, 120, 9, 57, 100)
        bass_ev, spikey_ev, lead_ev, lead2_ev, p1_ev, p2_ev, bell_ev, pad_ev = (
            [], [], [], [], [], [], [], []
        )
        # Repeat bar 0 at bar 24 so synthetic MIDI satisfies exact loop register parity.
        for measure in (0, 24):
            base = 1920 + 3840 * measure
            drum_ev += (
                note_pair(base, 240, 9, 35, 127)
                + note_pair(base + 960, 240, 9, 40, 127)
                + note_pair(base + 3600, 120, 9, 42, 127)
            )
            bass_ev += note_pair(base, 480, 0, 36)
            lead_ev += note_pair(base + 480, 480, 2, 72)
            lead2_ev += note_pair(base + 480, 480, 3, 60)
            for s in range(4):
                t = base + s * 240
                p1_ev += note_pair(t, 200, 4, 48)
                p2_ev += note_pair(t, 200, 7, 60)
                bell_ev += note_pair(t, 200, 5, 72)
        bar8 = 1920 + 3840 * 8
        for k in (60, 65, 67, 72):
            pad_ev += note_pair(bar8, 3840 * 8, 6, k, 100)
        bar16 = 1920 + 3840 * 16
        for k in (60, 63, 67, 70):
            pad_ev += note_pair(bar16, 3840 * 8, 6, k, 100)
        spikey_ev += note_pair(bar16, 480, 1, 36) + note_pair(bar16, 480, 1, 48)
        drum_ev += note_pair(bar16, 240, 9, 53, 127) + note_pair(bar16 + 480, 240, 9, 59, 127)

        midi = (
            b"MThd" + struct.pack(">IHHH", 6, 1, 10, 960)
            + track("Transport", [(0, b"\xff\x51\x03\x06\xc8\x1c")])
            + track("Drumkit", drum_ev)
            + track("Bass", bass_ev)
            + track("SpikeyGrand", spikey_ev)
            + track("Lead", lead_ev)
            + track("Lead 2", lead2_ev)
            + track("Synthetic Pluck", p1_ev)
            + track("Synthetic Pluck", p2_ev)
            + track("Dynamic Synth Bell", bell_ev)
            + track("Ageless Exposition", pad_ev)
        )
        drum_names = [
            "DRCYMCR1", "DRKICK1", "DRSNARE1", "DRTOM1", "DRTOM2", "DRTOM3", "DRTOM4",
            "DRTOM5", "DRTOM6", "DRTIMB1", "DRCONGA1", "DRCONGA2", "DRBONGO1", "DRBONGO2",
            "DRKICK2", "DRSNARE2", "DROHAT1", "DRHIT1", "DRHIT2", "DRCLAP1", "DRHIT3",
            "DRTMBRN1", "DRCHIME1", "DRTMPNI1", "DRTMPNI2", "DRHIT4", "DRHIT5", "DRSNARE3",
        ]
        lumps = [Lump("DS_START", 0, False, memoryview(b""))]
        lumps += [Lump(name, 0, False, memoryview(b"")) for name in drum_names]
        lumps.append(Lump("DS_END", 0, False, memoryview(b"")))
        base_drums = {i: array("h", [12000 if k < 200 else 0 for k in range(2000)])
                      for i, name in enumerate(drum_names, 1) if name not in ("DRHIT3", "DRCHIME1")}
        snapshot = {k: array("h", v) for k, v in base_drums.items()}
        vgm = nitat.build(midi, lumps, base_drums=base_drums)
        self.assertEqual(base_drums, snapshot)
        self.assertEqual(vgm, nitat.build(midi, lumps, base_drums=base_drums))
        self.assertEqual(gd3(vgm)["track"], "NiGHTS Mode")
        self.assertEqual(gd3(vgm)["author"], f"clairebun, Arrow, {chsel.ARRANGERS}")
        with tempfile.TemporaryDirectory() as folder:
            pk3 = Path(folder) / "music.pk3"
            with zipfile.ZipFile(pk3, "w") as archive:
                archive.writestr("Music/D__CHSEL", b"MThd")
            with self.assertRaisesRegex(ValueError, "no Music/D__NITAT"):
                nitat.load_midi(pk3)

    def test_spec8_generator_synthetic(self):
        """Synthetic unit tests for srb32x/spec8.py without a ROM or SRB2."""
        def vlq(n):
            out = [n & 0x7f]
            n >>= 7
            while n:
                out.append(0x80 | (n & 0x7f))
                n >>= 7
            return bytes(reversed(out))

        def track(name, events):
            body = bytearray(b"\x00\xff\x03" + vlq(len(name)) + name.encode("latin1"))
            cur = 0
            for tick, msg in sorted(events, key=lambda e: e[0]):
                body += vlq(tick - cur) + msg
                cur = tick
            body += b"\x00\xff\x2f\x00"
            return b"MTrk" + struct.pack(">I", len(body)) + bytes(body)

        def note_pair(t, dur, ch, key, vel=120):
            return [(t, bytes([0x90 | ch, key, vel])), (t + dur, bytes([0x80 | ch, key, 0]))]

        perc_ev, bass_ev, bass2_ev, s1_ev, s2_ev, pulse_ev, sq_ev, sw_ev, sw3_ev, piano_ev, fx_ev = (
            [], [], [], [], [], [], [], [], [], [], []
        )
        pulse_ev += note_pair(0, 960, 3, 72, 90)
        # Repeat bars 4-5 at bars 52-53 so the transition stream matches identically.
        for measure in (4, 52):
            base = 3840 * measure
            perc_ev += note_pair(base, 240, 9, 36, 127) + note_pair(base + 480, 240, 9, 42, 127)
            bass_ev += note_pair(base, 480, 0, 33, 127)
            bass2_ev += note_pair(base + 63, 480, 13, 33, 127)
            for k in (34, 49, 68):
                sw_ev += note_pair(base, 3840 * 2, 5, k, 100)
                sw3_ev += note_pair(base + 960, 3840, 10, k, 100)
        bar20 = 3840 * 20
        s1_ev += note_pair(bar20, 480, 1, 45, 100)
        s2_ev += note_pair(bar20, 480, 2, 57, 100)
        sq_ev += note_pair(bar20, 960, 4, 69, 100)
        piano_ev += note_pair(bar20, 480, 6, 57, 100)
        fx_ev += note_pair(0, 3840, 7, 57, 100)

        midi = (
            b"MThd" + struct.pack(">IHHH", 6, 1, 16, 960)
            + track("Transport", [(0, b"\xff\x51\x03\x0a\xe6\x2d")])
            + track("Swell ", [])
            + track("Percussion", perc_ev)
            + track("Bass", bass_ev)
            + track("Bass 2", bass2_ev)
            + track("Strings 1", s1_ev)
            + track("Strings 2", s2_ev)
            + track("Pulse", pulse_ev)
            + track("Square", sq_ev)
            + track("Sweep", sw_ev)
            + track("Sweep 3", sw3_ev)
            + track("Concert Piano", piano_ev)
            + track("FX", fx_ev)
            + track("FX 2", [])
            + track("FX 3", [])
            + track("Angelic Choir", [])
        )
        drum_names = [
            "DRCYMCR1", "DRKICK1", "DRSNARE1", "DRTOM1", "DRTOM2", "DRTOM3", "DRTOM4",
            "DRTOM5", "DRTOM6", "DRTIMB1", "DRCONGA1", "DRCONGA2", "DRBONGO1", "DRBONGO2",
            "DRKICK2", "DRSNARE2", "DROHAT1", "DRHIT1", "DRHIT2", "DRCLAP1", "DRHIT3",
            "DRTMBRN1", "DRCHIME1", "DRTMPNI1", "DRTMPNI2", "DRHIT4", "DRHIT5", "DRSNARE3",
        ]
        lumps = [Lump("DS_START", 0, False, memoryview(b""))]
        lumps += [Lump(name, 0, False, memoryview(b"")) for name in drum_names]
        lumps.append(Lump("DS_END", 0, False, memoryview(b"")))
        base_drums = {i: array("h", [12000 if k < 200 else 0 for k in range(2000)])
                      for i, name in enumerate(drum_names, 1) if name not in ("DRHIT3", "DRCHIME1")}
        snapshot = {k: array("h", v) for k, v in base_drums.items()}
        vgm = spec8.build(midi, lumps, base_drums=base_drums)
        self.assertEqual(base_drums, snapshot)
        self.assertEqual(vgm, spec8.build(midi, lumps, base_drums=base_drums))
        self.assertEqual(gd3(vgm)["track"], "Marathon Run")
        self.assertEqual(gd3(vgm)["author"], f"clairebun, {chsel.ARRANGERS}")
        with tempfile.TemporaryDirectory() as folder:
            pk3 = Path(folder) / "music.pk3"
            with zipfile.ZipFile(pk3, "w") as archive:
                archive.writestr("Music/D__CHSEL", b"MThd")
            with self.assertRaisesRegex(ValueError, "no Music/D_SPEC8"):
                spec8.load_midi(pk3)

    def test_inter_generator_synthetic(self):
        """Synthetic unit tests for srb32x/inter.py without a ROM or SRB2."""
        drum_names = [
            "DRCYMCR1", "DRKICK1", "DRSNARE1", "DRTOM1", "DRTOM2", "DRTOM3", "DRTOM4",
            "DRTOM5", "DRTOM6", "DRTIMB1", "DRCONGA1", "DRCONGA2", "DRBONGO1", "DRBONGO2",
            "DRKICK2", "DRSNARE2", "DROHAT1", "DRHIT1", "DRHIT2", "DRCLAP1", "DRHIT3",
            "DRTMBRN1", "DRCHIME1", "DRTMPNI1", "DRTMPNI2", "DRHIT4", "DRHIT5", "DRSNARE3",
        ]
        base_drums = {i: array("h", [12000 if k < 200 else 0 for k in range(2000)])
                      for i, name in enumerate(drum_names, 1) if name not in ("DRHIT3", "DRCHIME1")}
        band = inter.Band()
        # Drive all FM lanes, FM3's four operators, PSG channels, and PWM through
        # a clean loop-aligned synthetic stream so all 215 tracked registers match.
        for lane in (0, 1, 3, 4, 5):
            band.add(lane, inter.frame(inter.PICKUP), 12, 50 + lane, inter.THUMB)
        for lane in (6, 7, 8, 9):
            band.add(lane, inter.LOOP - 30, 60, 56 + lane, inter.KEY)
            band.add(lane, inter.END - 30, 60, 56 + lane, inter.KEY)
        for ch in (0, 1):
            band.tone(ch, inter.LOOP - 20, 8, 74 + ch, 8, 0.5)
            band.tone(ch, inter.END - 20, 8, 74 + ch, 8, 0.5)
        band.hits[inter.LOOP + 15].append((15, 36, 128))
        vgm = inter.compile_vgm(band)
        self.assertEqual(inter.verify(vgm, base_drums, full=False), 1)
        self.assertEqual(gd3(vgm)["track"], "Intermission")
        self.assertEqual(gd3(vgm)["author"], f"clairebun, Masato Nakamura, {chsel.ARRANGERS}")
        with tempfile.TemporaryDirectory() as folder:
            pk3 = Path(folder) / "music.pk3"
            with zipfile.ZipFile(pk3, "w") as archive:
                archive.writestr("Music/D__CHSEL", b"MThd")
            with self.assertRaisesRegex(ValueError, "no Music/D__INTER"):
                inter.load_midi(pk3)

    def test_hud_compatibility(self):
        script = (ROOT / "srb32x" / "hud.lua").read_text()
        # Continue icons come from SPR2_XTRA frame C (index 2), not the 128x128 portrait (index 1).
        self.assertIn("skins[skin].sprites[SPR2_XTRA].numframes > 2", script)
        self.assertIn("v.getSprite2Patch(skin,SPR2_XTRA,false,2)", script)
        self.assertNotIn("v.getSprite2Patch(skin,SPR2_XTRA,false,1)", script)
        # Every disabled stock HUD item is tracked by name and gates its 32X drawer.
        self.assertIn("disabled[item] = true", script)
        for item in ("stagetitle", "score", "time", "rings", "lives", "nightsrings",
                     "coopemeralds", "intermissiontally", "intermissiontitletext",
                     "intermissionemeralds"):
            self.assertIn(f"disabled.{item}", script, item)

    def test_portrait_vector_master(self):
        svg_text = (ROOT / "assets" / "32x-sonic-portrait-master.svg").read_text(encoding="utf-8")
        root = ET.fromstring(svg_text)
        self.assertEqual(root.attrib.get("viewBox"), "0 0 1024 1024")
        self.assertNotIn("data:image", svg_text)
        self.assertFalse(root.findall(".//{http://www.w3.org/2000/svg}image"))
        ids = [el.attrib["id"] for el in root.iter() if "id" in el.attrib]
        self.assertEqual(len(ids), len(set(ids)))
        id_set = set(ids)
        for ref in re.findall(r"url\(#([^)]+)\)", svg_text):
            self.assertIn(ref, id_set)
        for el in root.iter():
            href = el.attrib.get("{http://www.w3.org/1999/xlink}href") or el.attrib.get("href")
            if href and href.startswith("#"):
                self.assertIn(href[1:], id_set)
        sprite = (ROOT / "srb32x" / "X32CHAR.png").read_bytes()
        self.assertEqual(struct.unpack_from(">II", sprite, 16), (128, 128))


# P_LoadSidedefs reads text, not textures, from the sidedefs of these
# specials, and the last linedef that uses a sidedef sets its special.
TEXT_SPECIALS = {4, 9, 14, 15, 331, 332, 333, 334, 335, 336, 413, 414, 425, 434, 442, 443,
                 447, 455, 459, 461, 463, 606}


@unittest.skipUnless(os.getenv("SRB32X_INPUT"), "set SRB32X_INPUT to test a local archive")
class DemoTests(unittest.TestCase):
    def check_nodes(self, slot, m):
        """The converter's own BSP tree, which SRB2's OpenGL renderer can cut
        into floor polygons (srb32x/nodes.py, tools/check_game.py opengl)."""
        self.assertEqual((m["SEGS"], m["SSECTORS"]), (b"", b""))
        extra, sizes, segs, tree = extended_nodes(m)
        self.assertEqual(sum(sizes), len(segs))
        self.assertNotIn(0, sizes)
        vertices = len(m["VERTEXES"])//4 + len(extra)
        lines = list(struct.iter_unpack("<7H", m["LINEDEFS"]))
        sides = [s for s, in struct.iter_unpack("<28xH", m["SIDEDEFS"])]
        for a, b, line, side in segs:
            self.assertLess(max(a, b), vertices)
            self.assertNotEqual(lines[line][5+side], 65535)
        # Even a fence textured on only one side must split the floor
        # on both sides (Greenflower 1 line 405).
        drawn = {(line, side) for _, _, line, side in segs}
        for line, side in drawn:
            front, back = lines[line][5:]
            if back != 65535 and sides[front] == sides[back]:
                self.assertIn((line, 1-side), drawn, f"MAP{slot} line {line}")
        # Each subsector and each node but the root has one parent.
        children = Counter(child for *_, right, left in tree for child in (right, left))
        self.assertEqual(len(tree), len(sizes) - 1)
        self.assertEqual(set(children.values()), {1})
        self.assertEqual(set(children), {0x80000000 | i for i in range(len(sizes))} | set(range(len(tree)-1)))
        mixed, first = 0, 0
        for size in sizes:
            mixed += len({sides[lines[line][5+side]] for _, _, line, side in segs[first:first+size]}) > 1
            first += size
        # Overlapping walls of two sectors that no seg line separates, in
        # Castle Eggman 1 (srb32x/nodes.py).
        self.assertEqual(mixed, 2 if slot == "X7" else 0, f"MAP{slot}")

    def check_blank_middles(self, slot, m, files, blank):
        """Each two-sided middle texture the converter left out lies wholly
        outside the opening of every line that uses it, between sectors that
        never move (srb32x/geometry.py hidden_middles)."""
        lines = list(struct.iter_unpack("<7H", m["LINEDEFS"]))
        sides = list(struct.iter_unpack("<hh24xH", m["SIDEDEFS"]))
        sectors = list(struct.iter_unpack("<hh20xH", m["SECTORS"]))
        uses = Counter()
        for _, _, bits, action, _, front, back in lines:
            for n in (front, back):
                if n not in blank:
                    continue
                uses[n] += 1
                self.assertNotEqual(back, 65535, f"MAP{slot} sidedef {n}")
                self.assertEqual((action, bits & 1024), (0, 0), f"MAP{slot} sidedef {n}")
                pair = (sides[front][2], sides[back][2])
                self.assertFalse(any(sectors[s][2] for s in pair), f"MAP{slot} sidedef {n}")
                low = max(sectors[s][0] for s in pair)
                high = min(sectors[s][1] for s in pair)
                height = struct.unpack(">I", files[f"Textures/{blank[n].decode()}.png"][20:24])[0]
                # SRB2 sets ML_MIDPEG on a binary map from ML_DONTPEGBOTTOM xor ML_MIDPEG.
                if bool(bits & 16) != bool(bits & 256):
                    bottom = low + sides[n][1]
                    top = bottom + height
                else:
                    top = high + sides[n][1]
                    bottom = top - height
                self.assertFalse(top > low and bottom < high, f"MAP{slot} sidedef {n}")
        self.assertEqual(set(uses), set(blank))

    def check_cartridge_walls(self, slot, source, m):
        """Preserve cartridge wall textures except where sky masks the whole side."""
        sectors = list(struct.iter_unpack("<hh8s8s6x", m["SECTORS"]))
        cart_sides = records(source, "SIDEDEFS", "<HBBH")
        cart_textures = records(source, "SIDETEX", "BBB")
        lines = list(struct.iter_unpack("<7H", m["LINEDEFS"]))
        names = [struct.unpack_from("<8s8s8s", m["SIDEDEFS"], i*30+4)
                 for i in range(len(m["SIDEDEFS"])//30)]
        special = {}
        for line in lines:
            for side in line[5:]:
                if side != 65535:
                    special[side] = line[3]
        checked, blank = 0, {}
        codes = [code for _, code, _ in struct.iter_unpack(">HBB", source["LDFLAGS"].read())]
        for i, (_, _, *cart) in enumerate(records(source, "LINEDEFS", ">4H")):
            for face, (cart_side, side) in enumerate(zip(cart, lines[i][5:])):
                if cart_side == 65535:
                    continue
                top, mid, bottom = cart_textures[cart_sides[cart_side][1]]
                got = [name.rstrip(b"\0") for name in names[side]]
                if cart[1-face] != 65535:
                    far = sectors[cart_sides[cart[1-face]][0]]
                    sky = b"F_SKY1\0\0"
                    near = sectors[cart_sides[cart_side][0]]
                    if far[0] == far[1] and far[2] == far[3] == sky and near[3] != sky:
                        self.assertEqual(got, [b"-"] * 3)
                        continue
                # A 3D floor's middle is the wall the cartridge shows on its
                # sides (test_level_geometry).
                walls = ((top, got[0]), (bottom, got[1])) + (() if codes[i] in FOF_LINES else ((mid, got[2]),))
                for k, (index, name) in enumerate(walls):
                    if index and k == 2 and name == b"-":
                        # No opening shows it (check_blank_middles).
                        blank[side] = b"XW%03d" % index
                    elif index:
                        self.assertEqual(name, b"XW%03d" % index, f"MAP{slot} line {i}")
                        checked += 1
                if top or mid or bottom:
                    self.assertNotIn(special[side], TEXT_SPECIALS, f"MAP{slot} line {i}")
        self.assertTrue(checked)
        return blank

    def check_track_lengths(self, lumps, files):
        drums = drum_bank(lumps)
        for lump in lumps:
            if not lump.name.startswith("VGM_"):
                continue
            key = f"Music/O_{music_id(lump.name)}.ogg"
            if key not in files:
                continue
            song = files[key]
            ticks, loop = song_layout(decompress(lump.read()), drums, music_id(lump.name))
            # The final Ogg page records the exact end sample. A blend must
            # not shorten a loop.
            end = struct.unpack_from("<Q", song, song.rindex(b"OggS")+6)[0]
            self.assertEqual(end, ticks, key)
            if loop is None:
                self.assertNotIn(b"LOOPSTART=", song)
            else:
                self.assertIn(f"LOOPSTART={loop}".encode(), song)

    def test_rebuild_is_byte_identical(self):
        """Two conversions, with different string hashing, write the same packs."""
        with tempfile.TemporaryDirectory() as folder:
            outputs = [Path(folder)/str(seed) for seed in (1, 2)]
            runs = [subprocess.Popen([sys.executable, "-m", "srb32x", os.environ["SRB32X_INPUT"], "-o", out],
                                     cwd=ROOT, env=dict(os.environ, PYTHONHASHSEED=str(seed)),
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
                    for seed, out in zip((1, 2), outputs)]
            for proc in runs:
                output, _ = proc.communicate()
                self.assertEqual(proc.returncode, 0, output.decode(errors="replace"))
            names = sorted(p.name for p in outputs[0].iterdir())
            self.assertEqual(names, [CHARACTER_PACK, ELEMENTAL_PACK, LEVEL_PACK])
            self.assertEqual(names, sorted(p.name for p in outputs[1].iterdir()))
            for name in names:
                first, second = ((out/name).read_bytes() for out in outputs)
                self.assertTrue(first == second, f"{name} differs between builds")

    def test_music_clock(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        data = decompress(next(lump.read() for lump in lumps if lump.name == "VGM_GFZ1"))
        gme = load_gme()
        self.assertTrue(supports_ssg_eg(gme))
        tempo = clock_ratio(gme, data)
        self.assertAlmostEqual(clock_ratio(gme, data, tempo), 1, delta=2/441000)
        # Flat PSG equalization lifts high-frequency PSG energy above libgme's
        # default -14 dB / 80 Hz PSG treble cut.
        music, _, _, _ = split_music(data)
        flat = array("h", synth(gme, music, 44100, tempo))
        damped = array("h", synth(gme, music, 44100, tempo, equalizer=(-14.0, 80.0)))
        self.assertNotEqual(flat, damped)

    def check_packs(self, levels, character):
        """Each pack holds its own half, and only the zoom sound, which the
        skin and the Facestabber both use, is in both."""
        # campaign.lua (Lua/32X.lua) runs the character pack's frame hooks
        # where the combined pack loaded player.lua.
        scripts = [k for k in levels if k.startswith("Lua/")]
        # maps.lua, which tells the pack's maps apart, runs first.
        self.assertEqual(scripts[:9], ["Lua/maps.lua", "Lua/hud.lua", "Lua/world.lua", "Lua/objects.lua",
                                       "Lua/secrets.lua", "Lua/lifts.lua", "Lua/chains.lua", "Lua/32X.lua",
                                       "Lua/enemies.lua"])
        self.assertFalse(set(scripts) & set(CHARACTER_LUA))
        self.assertEqual(levels["Lua/stomp.lua"],
                         b"local standalone = false\n" + (ROOT/"srb32x/elemental.lua").read_bytes())
        self.assertEqual([k for k in character if k.startswith("Lua/")], list(CHARACTER_LUA))
        self.assertEqual(set(levels) & set(character), {"Sounds/DSX32B6.wav"})
        self.assertEqual(levels["Sounds/DSX32B6.wav"], character["Sounds/DSX32B6.wav"])
        for key in character:
            self.assertTrue(key.startswith(("Skins/32X/", "Sounds/DSX32")) or key in {
                "Graphics/X32CHAR.png", "Music/O_32LIFE.ogg", "SOC/32XSONIC.soc", *CHARACTER_LUA}, key)
        self.assertFalse([k for k in levels if k.startswith("Skins/") or k == "Graphics/X32CHAR.png"])
        self.assertEqual(len([k for k in character if k.startswith("Skins/32X/")]), 159)
        for event, sample in re.findall(r"^(DS\w+) = (DS\w+)$", character["Skins/32X/S_SKIN"].decode(), re.M):
            self.assertIn(f"Sounds/{sample}.wav", character, event)
        # Every sound each pack's Lua frees has its sample in the same pack.
        for pack in (levels, character):
            text = b"".join(v for k, v in pack.items() if k.startswith("Lua/")).decode()
            for name in re.findall(r'freeslot\(([^)]*)\)', text):
                for sfx in re.findall(r'"sfx_(\w+)"', name):
                    if sfx.startswith("x32"):
                        self.assertIn(f"Sounds/DS{sfx.upper()}.wav", pack, sfx)
        # And so does each copy separate.lua plays for an SRB2 sound.
        table = re.search(rb"^local sounds = \{(.*)\}$", levels["Lua/separate.lua"], re.M).group(1).decode()
        copies = dict(re.findall(r"(\w+)='(\w+)'", table))
        self.assertEqual(copies["spring"], "x32b1")
        self.assertEqual(copies["splish"], "x326c")
        self.assertEqual(copies["bkpoof"], "x324e")
        self.assertEqual(copies["chchng"], "x32b0")
        self.assertEqual(copies["shldls"], "x32shl")
        self.assertEqual(copies["s3k43"], "x32elm")
        self.assertEqual(copies["wdjump"], "x32wnd")
        self.assertEqual(copies["ngskid"], "x32frc")
        self.assertEqual(copies["dwnind"], "x32cnt")
        self.assertNotIn("jump", copies)
        for copy in copies.values():
            self.assertIn(f"Sounds/DS{copy.upper()}.wav", levels, copy)

    def test_level_geometry(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        stages = maps(lumps)
        walls = {i: b"XW%03d" % i for i in range(256)}
        flats = {**{i: b"XF%03d" % i for i in range(255)}, 255: b"F_SKY1"}
        converted, seen, layouts = {}, Counter(), {}
        for name in SLOTS:
            m = read_pwad(convert_map(SLOTS[name], stages[name], walls, flats, set(), layouts=layouts))
            self.assertEqual(layouts["MAP"+SLOTS[name]], (len(m["LINEDEFS"])//14, len(m["SECTORS"])//26))
            sides = [[n.rstrip(b"\0") for n in struct.unpack_from("<8s8s8s", m["SIDEDEFS"], i+4)]
                     + [struct.unpack_from("<H", m["SIDEDEFS"], i+28)[0]]
                     for i in range(0, len(m["SIDEDEFS"]), 30)]
            converted[name] = list(struct.iter_unpack("<7H", m["LINEDEFS"])), sides, m["THINGS"]
            # Bobbing platforms keep their target's light below them.
            sectors = list(struct.iter_unpack("<hh8s8sHHH", m["SECTORS"]))
            for line in converted[name][0]:
                lights = {s[4] for s in sectors if s[6] == line[4]}
                if line[3] == 160 and lights:
                    self.assertEqual(lights, {sectors[sides[line[5]][3]][4]}, f"{name} {line}")
                    seen["bobbing"] += 1
        for name, (lines, sides, things) in converted.items():
            cart_lines = records(stages[name], "LINEDEFS", ">4H")
            cart_sides = records(stages[name], "SIDEDEFS", "<HBBH")
            textures = records(stages[name], "SIDETEX", "BBB")
            for i, ((bits, code, _), (*_, front, back)) in enumerate(zip(
                    struct.iter_unpack(">HBB", stages[name]["LDFLAGS"].read()), cart_lines)):
                # Flag 512 makes the front middle solid in P_TryMove. SRB2
                # reads it so only without a special, and texture 0, which
                # the cartridge never draws on two-sided lines, needs a
                # transparent copy for its height.
                if bits & 512:
                    plain = back != 65535 and lines[i][3] == 0
                    self.assertEqual(lines[i][2] & 512, 512 if plain else 0, f"{name} line {i}")
                    seen["midsolid" if plain else f"no midsolid {code}"] += 1
                    if plain and not textures[cart_sides[front][1]][1]:
                        self.assertEqual(sides[lines[i][5]][2], b"XWCLEAR", f"{name} line {i}")
                        seen["clear"] += 1
                # p_spec.c:1741-1809: 170 is a plain solid 3D floor. 178
                # and 179 set CRUMBLE, which nothing reads, and FLOATBOB.
                if code in (170, 178, 179):
                    self.assertEqual(lines[i][3], 101 if code == 170 else 160, f"{name} line {i}")
                    seen[code] += 1
                # R_WallEarlyPrep draws texture 0 on one-sided walls.
                if back == 65535 and not code and not textures[cart_sides[front][1]][1]:
                    if lines[i][3] == 0:
                        self.assertEqual(sides[lines[i][5]][2], b"XW000", f"{name} line {i}")
                        seen["solid"] += 1
            for line in lines:
                if line[3] == 0 and line[6] != 65535:
                    self.assertNotIn(b"XW000", (sides[line[5]][2], sides[line[6]][2]))
            # Only the cartridge's flagged objects keep Ambush. SRB2 turns
            # diagonal springs 22.5 degrees with it (p_mobj.c:13355).
            for _, _, _, kind, options in struct.iter_unpack("<hhHHH", things):
                if kind in (555, 556, 557):
                    self.assertEqual(options & 15, 0, name)
                    seen["diagonal"] += 1
        self.assertTrue(all(seen[key] for key in (170, 179, "solid", "diagonal")), seen)
        self.assertEqual(seen["bobbing"], 21)
        # Techno Hill 2's water would be colormap-only with it.
        self.assertEqual((seen["midsolid"], seen["clear"], seen["no midsolid 120"]), (471, 21, 75))
        # Uppers, lowers and FOF sides of texture 0, as at Techno Hill 1 line 4008.
        lines, sides, _ = converted["MAP04"]
        self.assertEqual(sides[lines[4008][5]][2], b"XW000")
        # Height-swapping 3D floors (including water 120) show the near walls of their target.
        for name, line, texture in (("MAP02", 906, b"XW003"), ("MAP60", 68, b"XW026"),
                                    ("MAP04", 135, b"XW110"), ("MAP04", 3664, b"XW110"),
                                    ("MAP05", 5394, b"XW110"), ("MAP10", 185, b"XW077"),
                                    ("MAP10", 2577, b"XW077"), ("MAP10", 4566, b"XW122"),
                                    ("MAP01", 158, b"XW019"), ("MAP01", 449, b"XW019"),
                                    ("MAP02", 480, b"XW019"), ("MAP02", 1586, b"XW019"),
                                    ("MAP04", 4191, b"XW091"), ("MAP10", 998, b"XW019")):
            lines, sides, _ = converted[name]
            self.assertEqual(sides[lines[line][5]][2], texture, f"{name} line {line}")
        # Water ripples where its surface is a wavy flat (r_main.c IsWavyFlat).
        lines, sides, _ = converted["MAP05"]
        cart_sectors = records(stages["MAP05"], "SECTORS", "<hh5Bx")
        ripples = Counter()
        for line in lines:
            if line[3] == 120:
                ripples[9 <= cart_sectors[sides[line[5]][3]][3] <= 30, bool(line[2] & 1024)] += 1
        self.assertEqual(ripples, {(True, True): 70, (False, False): 7})

    def check_level_music(self, lookup, levels):
        """Every level's music and post-boss music follow DMAPINFO."""
        soc = levels["SOC/32X.soc"].decode()
        headers = {slot: dict(re.findall(r"^(\w+) = (.*)$", body, re.M))
                   for slot, body in re.findall(r"^Level (\w+)\n(.*?)(?=^Level |\Z)", soc, re.M | re.S)}
        cart = {name: (dict((k.lower(), v) for k, v in re.findall(r'(\w+)\s*=\s*"([^"]*)"', body)))
                for name, body in re.findall(r'map\s+"(MAP\w\w)"[^{]*\{([^}]*)\}',
                                             lookup["DMAPINFO"].read().decode("latin1"))}
        game = dict(re.findall(r'(\w+)\s*=\s*"([^"]*)"', lookup["DMAPINFO"].read().decode("latin1")))
        expected = {"X1": ("32GFZ1", None), "X2": ("32GFZ2", None), "X3": ("32BOSS", "32GFZ1"),
                    "X4": ("32THZ1", None), "X5": ("32THZ2", None), "X6": ("32BOSS", "32THZ1"),
                    "X7": ("32CEZ1", None), "XT": ("32NTRO", None),
                    **{f"Y{i}": ("32SS", None) for i in range(6)}, "XC": ("32CRED", None)}
        self.assertEqual(set(headers), set(expected))
        for name, slot in SLOTS.items():
            fields = cart[name]
            self.assertEqual(headers[slot]["Music"], music_id(fields["music"]), slot)
            self.assertEqual(headers[slot].get("MusicPostBoss"),
                             fields.get("afterbossmusic") and music_id(fields["afterbossmusic"]), slot)
            self.assertEqual(headers[slot]["MusicInter"], music_id(game["intermissionMus"]))
        self.assertEqual(headers["XC"]["Music"], music_id(game["victoryMus"]))
        for slot, (music, post) in expected.items():
            self.assertEqual((headers[slot]["Music"], headers[slot].get("MusicPostBoss")), (music, post), slot)
            for song in filter(None, (music, post)):
                self.assertIn(f"Music/O_{song}.ogg", levels)
        # The jingles SRB2 asks for by name play the cartridge's private
        # copies on the converted maps (separate.lua).
        table = re.search(rb"^local jingles = \{(.*?)\}$", levels["Lua/separate.lua"], re.M | re.S).group(1)
        jingles = dict(re.findall(r'(_\w+)="(\w+)"', table.decode()))
        for key, slot, song in (("titleMus", None, "32NTRO"), ("xtlifeMus", "_1up", "321UP"),
                                ("invincMus", "_inv", "32INVC"), ("sneakerMus", "_shoes", "32SHOE"),
                                ("drowningMus", "_drown", "32DRWN"), ("gameoverMus", "_gover", "32OVER"),
                                ("emeraldMus", None, "32CHAO")):
            self.assertEqual(music_id(game[key]), song)
            self.assertIn(f"Music/O_{song}.ogg", levels)
            if slot:
                self.assertEqual(jingles[slot], song)
        self.assertIn(b'return "32NTRO"', levels["Lua/separate.lua"])

    def check_sound_test(self, levels):
        """The Sound Test lists all 16 tracks under private names, in
        campaign order, each with a name from DMAPINFO."""
        entries = read_musicdef(levels["MUSICDEF"])
        self.assertEqual(list(entries), ["32ntro", "32gfz1", "32gfz2", "32boss", "32thz1", "32thz2", "32cez1",
                                         "32ss", "32cred", "32aclr", "321up", "32invc", "32shoe", "32drwn",
                                         "32chao", "32over"])
        self.assertEqual({f"Music/O_{name.upper()}.ogg" for name in entries},
                         {k for k in levels if k.startswith("Music/")})
        self.assertEqual([e["title"] for e in entries.values()][:7], [
            "32X Title Screen", "32X Greenflower 1", "32X Greenflower 2", "32X Boss", "32X Techno Hill 1",
            "32X Techno Hill 2", "32X Castle Eggman 1"])
        self.assertEqual({k: e["authors"] for k, e in entries.items() if "authors" in e}, {
            "32cez1": "Nerreave, Arrow, DrTapeworm, Clairebun", "32ss": "NotQuiteHere",
            "32cred": "SNick!, Arr. by John Tay"})
        self.assertEqual(entries["32cred"]["alttitle"], "Set Me Free And We Will Fly!... For Knothole Coast (Act 2)")
        self.assertEqual([k for k, e in entries.items() if e["soundtestcond"] != "0"], ["32cez1"])
        self.assertEqual(entries["32cez1"]["soundtestcond"], SLOTS["MAP10"])
        for name in ("32aclr", "321up", "32invc", "32drwn", "32chao", "32over"):
            self.assertAlmostEqual(float(entries[name]["stoppingtime"]),
                                   ogg_seconds(levels[f"Music/O_{name.upper()}.ogg"]), places=3)
        # Each track's tempo from its notes (musicdef.bpm). The long tracks
        # match the decoded Ogg's onsets to 0.1 %. The drowning jingle keeps
        # its opening tempo.
        measured = {"32ntro": 158.18, "32gfz1": 132.04, "32gfz2": 155.07, "32boss": 136.00, "32thz1": 137.01,
                    "32thz2": 136.99, "32cez1": 156.52, "32ss": 135.11, "32cred": 150.00, "32aclr": 150.04,
                    "321up": 145.11, "32invc": 160.02, "32shoe": 189.99, "32drwn": 160.43, "32chao": 125.02,
                    "32over": 179.92}
        self.assertEqual(set(measured), set(entries))
        for name, entry in entries.items():
            self.assertTrue(110 <= float(entry["bpm"]) < 220, name)
            self.assertAlmostEqual(float(entry["bpm"]), measured[name], delta=0.01, msg=name)

    def check_drum_formats(self, lumps):
        """The drum bank holds exactly the samples the cartridge can play,
        and the Techno Hill 1 hi-hat it drops."""
        drums = drum_bank(lumps)
        formats = {i: wav_format(lump.read()) for i, lump in enumerate(group(lumps, "DS"), 1)
                   if lump.name.startswith("DR")}
        plays = {i for i, lump in enumerate(group(lumps, "DS"), 1)
                 if lump.name.startswith("DR") and cartridge_plays(lump.read())}
        self.assertEqual(plays, {i for i, fmt in formats.items() if fmt in PLAYABLE})
        names = {lump.name: i for i, lump in enumerate(group(lumps, "DS"), 1)}
        self.assertEqual(RESTORED, {"DROHAT1"})
        self.assertEqual(formats[names["DROHAT1"]], 2)  # MS ADPCM
        self.assertNotIn(names["DROHAT1"], plays)
        self.assertEqual(set(drums), plays | {names["DROHAT1"]})
        # It decodes to real hi-hat audio, not silence.
        hat = drums[names["DROHAT1"]]
        self.assertGreater(len(hat), 9000)
        self.assertGreater(max(map(abs, hat)), 1000)
        song = next(lump for lump in group(lumps, "68") if lump.name == "VGM_THZ1")
        events = split_music(decompress(song.read()))[3]
        self.assertEqual(sum(e[1] == names["DROHAT1"] for e in playable(events, drums)), 164)
        self.assertEqual({fmt for fmt in formats.values()}, {0x11, 2, None})

    def check_headroom(self, files):
        """No rendered track clips when decoded."""
        for key in sorted(k for k in files if k.startswith("Music/")):
            pcm = array("f", subprocess.run(["ffmpeg", "-v", "error", "-i", "pipe:0", "-f", "f32le", "pipe:1"],
                                            input=files[key], capture_output=True, check=True).stdout)
            if sys.byteorder == "big":
                pcm.byteswap()
            peak = max(max(pcm), -min(pcm))
            self.assertLess(peak, 10**(-0.5/20), key)  # half a decibel below full scale

    def test_sky_gradient_direction(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        lookup = {l.name: l for l in lumps}
        info = metadata(lumps)
        palette = lookup["PLAYPALS"].read()[:768]
        for stage in ("MAP01", "MAP04", "MAP05", "MAP10", "MAP65"):
            name = info[stage]["sky"].upper()
            for flash in ([0, 9, 15, 19, 31] if name == "SKY4" else [0]):
                with self.subTest(sky=name, flash=flash):
                    source = gradient(lookup[name+"C1"].read(), flash)
                    _, _, rows = next(sky_layers(lookup, name, palette, info[stage], flash))
                    previous = None
                    for i, (color, row) in enumerate(zip(source, rows)):
                        self.assertEqual(row, row[:16]*64)
                        levels = tuple(map(sum, zip(*map(_sky_levels, row[:16]))))
                        if previous is not None:
                            change = _sky_levels(color)[0]-_sky_levels(source[i-1])[0]
                            for old, new in zip(previous, levels):
                                self.assertGreaterEqual(change*(new-old), -1e-12, i)
                        previous = levels

    def test_greenflower_and_special_skies(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        lookup = {l.name: l for l in lumps}
        info = metadata(lumps)
        palette = lookup["PLAYPALS"].read()[:768]

        def key(index):
            # The shader has to distinguish colors even in RGB5_A1.
            if index == 0:
                index = 252
            return tuple(v >> 3 for v in palette[3*index:3*index+3])

        for m, top, count in (("MAP01", 236, 35), ("MAP30", 241, 35), ("MAP60", 266, 35),
                              ("MAP64", 250, 3), ("MAP65", 302, 43)):
            with self.subTest(map=m):
                name = info[m]["sky"].upper()
                tiles = sky_tiles(lookup, name)
                encode = _indices(palette, tiles)
                keys = {key(i) for i in tiles.values()}
                self.assertEqual(len(keys), len(tiles))
                self.assertEqual(len(set(gradient(lookup[name+"C1"].read()))), count)
                (_, origin, rows), (rate, start, back), *front = sky_layers(
                    lookup, name, palette, info[m])
                self.assertEqual(origin, top)
                averages = {tuple(map(sum, zip(*row[:16]))) for row in rows}
                self.assertGreaterEqual(len(averages), count-1)
                if name == "SKY1":
                    self.assertEqual(encode(rows[0][0]), 137)
                    self.assertEqual(encode(rows[115][0]), 137)
                    self.assertEqual(encode(rows[116][0]), 136)
                    self.assertEqual(next(y for y, row in enumerate(back, start) if any(row)), top+232)
                    rows = rows[232:284]
                    self.assertTrue(all(c[2] > 200 for row in rows for c in row[:16]))
                else:
                    x, y, first, last = (7, 332, 128, 63) if name == "SKY5" else (0, 263, 175, 46)
                    self.assertEqual(encode(rows[0][0]), first)
                    self.assertEqual(encode(front[-1][2][-1][0]), last)
                    self.assertEqual(next(j for j, row in enumerate(back, start) if row[x]), y)
                    self.assertEqual((rate, encode(back[y-start][x])),
                                     (9, 129) if name == "SKY5" else (10, 195))
                if name == "SKY5":
                    self.assertEqual({encode(row[0]) for row in rows}, {128, 130, 132})
                else:
                    self.assertTrue(keys.isdisjoint(key(encode(c)) for row in rows for c in row[:16]))

    def test_sky_scenery_colors(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        lookup = {l.name: l for l in lumps}
        palette = lookup["PLAYPALS"].read()[:768]
        info = metadata(lumps)

        def rgb5(rgb):
            return tuple(v >> 3 for v in rgb)

        for m in ("MAP01", "MAP30", "MAP60", "MAP04", "MAP05", "MAP61", "MAP62", "MAP64", "MAP65"):
            name = info[m]["sky"].upper()
            tiles = sky_tiles(lookup, name)
            encode = _indices(palette, tiles)

            def key(color):
                index = encode(color) or 252  # White in PLAYPALS.
                return rgb5(palette[3*index:3*index+3])

            with self.subTest(map=m):
                decoded = {key(c): c for c in tiles}
                self.assertEqual(len(decoded), len(tiles))
                (ramp_rate, origin, ramp), *planes = sky_layers(lookup, name, palette, info[m])
                if name in lookup:
                    # The foreground bitmap uses PLAYPALS directly. Its
                    # colors must survive both reduced texture precision
                    # and any Genesis lookups on the same scanlines.
                    _, start, rows = planes.pop()
                    for y, row in enumerate(rows, start-origin):
                        for color in set(row) - {None}:
                            self.assertEqual(key(color), rgb5(color))
                            if name != "SKY1" or y < 284:
                                self.assertNotIn(key(color), decoded)
                for _, _, rows in planes:
                    for color in {c for row in rows for c in row if c}:
                        self.assertEqual(decoded[key(color)], color)

                # The ramp can reuse THZ cloud or hill colors outside
                # their vertical range. Check the camera extremes too.
                if name in ("SKY21", "SKY22"):
                    def scenery(y, k):
                        if name == "SKY21":
                            return (y < 500 and k[1] >= 16 and k[0] == 31) or k in ((22, 10, 10), (17, 5, 0))
                        return k[2] < 10 or (y >= 466 and k[2] == 18)

                    for y, row in enumerate(ramp, origin):
                        for k in set(map(key, row[:16])) & decoded.keys():
                            self.assertFalse(scenery(y, k))
                    heights = (-8*32, 140*32) if name == "SKY21" else (-3*128, 32*128)
                    for rate, top, rows in planes:
                        for y, row in enumerate(rows, top):
                            for k in map(key, set(row) - {None}):
                                for z in heights:
                                    offset = z//(1 << (16-rate)) - z//(1 << (16-ramp_rate))
                                    self.assertTrue(scenery(y+offset, k))

    def test_palette_sky_marks(self):
        lookup = {l.name: l for l in load(Path(os.environ["SRB32X_INPUT"]))}
        # Mirror sky_mark.glsl. Test every position in a fragment quad,
        # including the clamped ends at black and white.
        def mark(color, x, y):
            offset = (1+x, 1+2*y, 3-2*x)
            return bytes(min(251, max(0, v-2))+d for v, d in zip(color, offset))

        def restore(pixel, x, y):
            for n in (31, 14):
                shade = bytes(((v*n+127)//255)*255//n for v in pixel)
                if mark(shade, x, y) == pixel:
                    return shade

        # PLAYPALS permutes three entries but contains the same colors as
        # PLAYPAL. Check full precision and the reduced OpenGL formats.
        palette = lookup["PLAYPALS"].read()[:768]
        stock = {palette[i:i+3] for i in range(0, 768, 3)}
        for rgb in stock.copy():
            for bits in ((5, 5, 5), (5, 6, 5)):
                for bias in (0, 0.5):
                    stock.add(bytes(int((v >> (8-b))*255/((1 << b)-1)+bias) for v, b in zip(rgb, bits)))

        colors = set()
        for n in (1, 4, 5, 6, 21, 22):
            name = f"SKY{n}"
            colors.update(sky_tiles(lookup, name))
            for flash in (0, 9, 19, 15, 31) if n == 4 else (0,):
                colors.update(gradient(lookup[name+"C1"].read(), flash))
        for shadow in (True, False):
            colors.update(castle_tiles(lookup, shadow))
        for x, y in ((0, 0), (1, 0), (0, 1), (1, 1)):
            for rgb in stock:
                self.assertIsNone(restore(rgb, x, y), (rgb, x, y))
            for rgb in colors:
                tagged = mark(rgb, x, y)
                self.assertEqual(restore(tagged, x, y), rgb)
                self.assertLessEqual(max(abs(a-b) for a, b in zip(rgb, tagged)), 3)

    def test_wide_sky_shader_columns(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        lookup = {l.name: l for l in lumps}
        palette = lookup["PLAYPALS"].read()[:768]
        info = metadata(lumps)
        # Mirror sky.frag across one turn. Check every layer before
        # compositing so holes and occluded scenery are covered too.
        samples = [4*((x*205) % 256) for x in range(1280)]
        for m in ("MAP04", "MAP05", "MAP61", "MAP65"):
            name = info[m]["sky"].upper()
            with mock.patch("srb32x.art._wide_sky_rows", wraps=_wide_sky_rows) as convert:
                layers = list(sky_layers(lookup, name, palette, info[m]))
            self.assertEqual(convert.call_count, len(layers)-1)
            self.assertGreater(convert.call_count, 0)
            for call, (_, _, rows) in zip(convert.call_args_list, layers[1:]):
                for source, row in zip(call.args[0], rows):
                    self.assertEqual(len(source), 256)
                    self.assertEqual([row[x] for x in samples], (source[160:]+source[:160])*5)

    def test_techno_hill_sky_structures(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        lookup = {l.name: l for l in lumps}
        palette = lookup["PLAYPALS"].read()[:768]
        info = metadata(lumps)
        _, _, (_, _, hills), (_, _, towers) = sky_layers(lookup, "SKY21", palette, info["MAP04"])
        # Each of the five repeats needs the rear antenna and both front
        # uprights, including the rows where their crossbars meet.
        for rows, start, end, count in ((hills, 0, 20, 5), (towers, 264, 280, 5),
                                        (towers, 267, 280, 10)):
            columns = [x for x, pixel in enumerate(rows[start]) if pixel]
            self.assertEqual(len(columns), count)
            for x in columns:
                self.assertTrue(all(row[x] for row in rows[start:end]), (start, x))

        _, _, (_, _, city) = sky_layers(lookup, "SKY22", palette, info["MAP05"])
        for y in (306, 315, 318):
            self.assertEqual(city[y].count(b"\xff\x00\x00"), 5)

    def test_techno_hill_sky_colors(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        lookup = {l.name: l for l in lumps}
        palette = lookup["PLAYPALS"].read()[:768]
        info = metadata(lumps)
        # The full-color shader must not mistake gradient dots for hills.
        _, _, rows = next(sky_layers(lookup, "SKY21", palette, info["MAP04"]))
        for pixel in {c for row in rows for c in row}:
            self.assertNotIn(tuple(v >> 3 for v in pixel), {(22, 10, 10), (17, 5, 0)})

        _, _, rows = next(sky_layers(lookup, "SKY22", palette, info["MAP05"]))
        # A good average can still leave isolated purple dots in the sky.
        for r, g, b in {pixel for row in rows for pixel in row}:
            self.assertEqual(r, g)
            self.assertLess(r, b)

    def test_castle_sky(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        lookup = {l.name: l for l in lumps}
        palette = lookup["PLAYPALS"].read()[:768]
        nearest = _indices(palette)
        castle = metadata(lumps)["MAP10"]
        ramp = gradient(lookup["SKY4C1"].read())
        self.assertEqual(len(set(ramp)), 66)
        self.assertEqual(len(set(map(nearest, ramp))), 18)

        def rgb5(index):
            # Slot zero is white in the native game palette.
            if index == 0:
                return (31, 31, 31)
            return tuple(v >> 3 for v in palette[3*index:3*index+3])

        # Keep the vertex shader's probes valid at every lightning step.
        for (flash, shadow), edge in zip(((0, None), *FLASHES), (466, 466, 471, 470, None)):
            with self.subTest(flash=flash):
                layers = sky_layers(lookup, "SKY4", palette, castle, flash, shadow)
                (rate, top, rows), *planes = layers
                self.assertEqual((rate, top), (7, 286))
                if not flash:
                    averages = {tuple(map(sum, zip(*row[:16]))) for row in rows}
                    self.assertGreaterEqual(len(averages), 50)
                column = [rgb5(nearest(row[2])) for row in rows]
                self.assertEqual(column[0], (flash,)*3 if flash else (0, 0, 4))
                self.assertEqual(next((y for y, c in enumerate(column, top)
                                       if c != column[0]), None), edge)
                tiles = castle_tiles(lookup, shadow is not False)
                self.assertEqual(tiles.keys(), {c for _, _, plane in planes
                                                for row in plane for c in row if c})
                keys = {rgb5(index) for index in tiles.values()}
                self.assertEqual(len(keys), 7)
                self.assertTrue(keys.isdisjoint(rgb5(nearest(c)) for row in rows for c in row[:16]))
                rate, offset, back = planes[0]
                self.assertEqual((rate, next(y for y, row in enumerate(back, offset) if row[2])),
                                 (9, 508))
                self.assertEqual(rgb5(tiles[back[-1][2]]),
                                 (0, 11, 11) if shadow is False else (0, 3, 6))

    def test_complete_demo(self):
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        levels, character, warnings = build(lumps)
        self.assertEqual(warnings, set())
        self.check_packs(levels, character)
        files = {**levels, **character}
        stages = maps(lumps)
        for name, counts in (
            ("MAP01", {200: 1}), ("MAP02", {200: 2}),
            # The three scrolling floors in MAP05 have no tagged sector.
            # lifts.lua runs its continuous movers and crushers.
            ("MAP05", {1: 3, 20: 12, 22: 4, 32: 4, 34: 4, 140: 16, 158: 13, 226: 6, 227: 8,
                       250: 3, 53: 4, 54: 6, 61: 2}),
            ("MAP10", {252: 1}),
        ):
            original = stages[name]["LDFLAGS"].read()
            converted = read_pwad(files[f"Maps/MAP{SLOTS[name]}.wad"])["LINEDEFS"]
            seen = Counter()
            for i, (_, code, tag) in enumerate(struct.iter_unpack(">HBB", original)):
                if code in counts:
                    self.assertEqual(struct.unpack_from("<HH", converted, i*14+6), (0, tag))
                    seen[code] += 1
            self.assertEqual(seen, counts)
        self.assertEqual(files["ANIMDEFS"].splitlines()[-2:], [
            b"texture XW128 range XW129 tics 5", b"texture XW129 range XW130 tics 5"])
        contacts = files["Lua/secrets.lua"].splitlines()[0]
        self.assertIn(b"MAPX1={[1110]=true}", contacts)
        self.assertIn(b"MAPX2={[858]=true,[1172]=true}", contacts)
        self.assertEqual(struct.unpack_from(">II", files["Sprites/XMWNA0.png"], 16), (34, 58))
        for i in range(1, 7):
            width, height = struct.unpack_from(">II", files[f"Graphics/X32MSG{i}.png"], 16)
            self.assertTrue(0 < width <= 312)
            self.assertEqual(height, 8)
        lookup = {l.name: l for l in lumps}
        for key, data in shaders(lookup).items():
            self.assertEqual(files[key], data)
        chains = chain_paths(stages["MAP10"])
        self.assertEqual(len(chains), 64)
        self.assertEqual(sum(path[0]-path[1] for path in chains.values()), 143)
        self.assertIn("Lua/chains.lua", files)
        self.assertEqual(sum(bool(path[3]) for path in chains.values()), 6)
        palette = lookup["PLAYPALS"].read()[:768]
        available = tuple(palette[i:i+3] for i in range(3, 768, 3))
        for key, count in (("SKY21C1", 99), ("SKY22C1", 40)):
            colors = set(gradient(lookup[key].read()))
            self.assertEqual(len(colors), count)
            mixes = set()
            for rgb in colors:
                a, b, n = sky_mix(rgb, available)
                mixes.add(tuple((x*(16-n)+y*n)//16 for x, y in zip(a, b)))
            self.assertGreaterEqual(len(mixes), count*0.95)
        # At +128 units the gradient, far clouds, lower hills and towers
        # move by 1, 1, 2 and 4 pixels respectively in Techno Hill Act 1.
        plans = {m: tuple(map(int, data.split(","))) for m, data in
                 re.findall(r"(MAP..)=[{]([0-9,-]+)[}]", files["Lua/skies.lua"].decode())}
        self.assertEqual(set(plans), {"MAPX4", "MAPX5", "MAPX7", "MAPY1", "MAPY3", "MAPY4", "MAPY5"})
        self.assertEqual(plans["MAPX4"][1:], plans["MAPY1"][1:])
        # Only Castle Eggman has lightning. Special Stage 4 shares its sky.
        self.assertEqual(plans["MAPX7"][1:5], plans["MAPY3"][1:])
        self.assertEqual([len(plan) for plan in plans.values()].count(6), 1)
        defs, strips = {}, {}
        for line in files["TEXTURES"].decode().splitlines():
            number, width, body = re.fullmatch(r"Texture SKY(\d+), (\d+), 1024 [{](.*)[}]", line).groups()
            strips[int(number)] = re.findall(r"Patch (\w+), 0, (-?\d+)", body)
            parts = {key: int(y) for key, y in strips[int(number)]}
            for key in parts:
                self.assertEqual(int(width), 512 if re.match(r"X[45](F\d)?L", key) else 1024)
                self.assertEqual(struct.unpack_from("<H", files["Patches/"+key])[0], int(width))
            defs[int(number)] = parts
        for base, first, step, low, high, *flash in plans.values():
            self.assertIn(base, defs)
            for n in range(first, first+high-low+1):
                self.assertEqual(defs[n].keys(), defs[base].keys())
                for key in defs[n]:
                    self.assertIn("Patches/"+key, files)
            bands = high-low+1
            for v in range(4 if flash else 0):
                # Each flash set keeps the offsets and swaps the lit layers.
                for i in range(bands):
                    lit = strips[flash[0]+v*bands+i]
                    self.assertEqual([y for _, y in lit], [y for _, y in strips[first+i]])
                    self.assertNotEqual(lit, strips[first+i])
                    self.assertTrue(all("Patches/"+key in files for key, _ in lit))
        # SKY4MD selects shadow mode in VDP register 12. Every Castle
        # Eggman tile has low priority, so the planes show at half level.
        castle = metadata(lumps)["MAP10"]
        dark, lit = (list(sky_layers(lookup, "SKY4", palette, castle, shadow=mode))
                     for mode in (None, False))
        self.assertEqual(dark[0], lit[0])
        for (_, _, a), (_, _, b) in zip(dark[1:], lit[1:]):
            pairs = [(x, y) for ra, rb in zip(a, b) for x, y in zip(ra, rb) if y]
            self.assertTrue(pairs)
            self.assertTrue(all(x == bytes(v//2 for v in y) for x, y in pairs))
        # Distant strikes keep the Genesis planes in shadow. Close ones
        # light them for three ticks (p_tick.c P_Weather).
        castle_sky = plans["MAPX7"]
        bands = castle_sky[4]-castle_sky[3]+1
        normal = {k[-3:]: k for k in defs[castle_sky[1]]}
        for v, shadowed in ((0, True), (1, True), (2, False), (3, False)):
            keys = [k for k, _ in strips[castle_sky[5]+v*bands]]
            planes = [k for k in keys if k[-2] in "12"]
            self.assertEqual(all(k == normal[k[-3:]] for k in planes), shadowed)
            self.assertTrue(all(k != normal[k[-3:]] for k in keys if k[-2] == "0"))
        for slot, shifts in (("MAPX4", [1, 1, 2, 4]), ("MAPX5", [0, 0, 1]),
                             ("MAPX7", [0, 1, 1]), ("MAPY4", [1, 1, 2, 4]), ("MAPY5", [1, 2, 4])):
            _, first, step, low = plans[slot][:4]
            zero = first-low
            for key, y in defs[zero].items():
                self.assertEqual(defs[zero+128//step][key]-y, shifts[int(key[-2])], key)
        # No PNG decoding on a renderer switch. Each fixed texture must
        # cover the full height, even where two strips reuse one patch.
        fixed = {}
        for number in (3201, 3230, 3260, 3262):
            self.assertNotIn(f"Textures/SKY{number}.png", files)
            y = 0
            fixed[number] = {}
            for key, offset in strips[number]:
                self.assertEqual(int(offset), y)
                fixed[number][y] = key
                y += struct.unpack_from("<H", files["Patches/"+key], 2)[0]
            self.assertEqual(y, 1024)
        # The first dithered line is now the first color change in SKY1C1.
        # The same 160-line patch starts there at all three horizons.
        self.assertEqual(fixed[3201][352], fixed[3230][357])
        self.assertEqual(fixed[3201][352], fixed[3260][382])
        self.assertNotEqual(fixed[3201][512], fixed[3230][517])
        self.assertNotIn("PLAYPAL", files)
        gameplay, title = files["Lua/world.lua"].split(b"-- The 32X title")
        self.assertNotIn(b"fadeScreen", gameplay)
        self.assertIn(b"v.fadeScreen(0,10-2*(t/3))", title)
        self.assertIn(b"TitlePicsName = X32IN\n", levels["SOC/32X.soc"])
        self.assertIn("Graphics/X32IN01.png", files)
        for i in range(2, 13):
            self.assertEqual(files[f"Graphics/X32IN{i:02}.png"], files["Graphics/X32IN01.png"])
        self.assertNotEqual(files["Graphics/X32IN13.png"], files["Graphics/X32IN01.png"])
        self.assertIn("Graphics/X32RING.png", files)
        self.assertIn(b'v.draw(40,8,v.cachePatch("X32RING"))', title)
        self.assertIn(b"DemoDelayTime = 53", levels["SOC/32X.soc"])
        start = read_pwad(files["Maps/MAPXT.wad"])["THINGS"]
        self.assertEqual(struct.unpack_from("<H", start, 4)[0], 68)
        songs = [data for name, data in levels.items() if name.startswith("Music/")]
        self.assertEqual(len(songs), 16)
        self.check_track_lengths(lumps, files)
        self.check_level_music(lookup, levels)
        self.check_sound_test(levels)
        self.check_drum_formats(lumps)
        self.check_headroom(files)
        # Private copies of the effects the scripts start in SRB2's place,
        # and level-pack copies of effects 32X Sonic also freeslots.
        self.assertEqual(character["Sounds/DSX32AIR.wav"], levels["Sounds/DSX32A9.wav"])
        self.assertEqual(levels["Sounds/DSX32TUP.wav"], levels["Sounds/DSX32B2.wav"])
        for level_copy, char_copy in (("X32SHL", "X3235"), ("X32ELM", "X3243"),
                                      ("X32WND", "X32WDJ"), ("X32FRC", "X32NGS"),
                                      ("X32CNT", "X32DWN")):
            self.assertEqual(levels[f"Sounds/DS{level_copy}.wav"], character[f"Sounds/DS{char_copy}.wav"])
        self.assertEqual(set(COPIES.values()),
                         {"X32AIR", "X32TUP", "X32SHL", "X32ELM", "X32WND", "X32FRC", "X32CNT"})
        self.assertNotIn("ExtraLifeTics", levels["SOC/32X.soc"].decode())
        for song in songs:
            self.assertTrue(song.startswith(b"OggS"))
            self.assertEqual(song[28:35], b"\x01vorbis")
            self.assertEqual(struct.unpack_from("<BI", song, 39), (2, 44100))
            self.assertNotIn(b"LOOPMS=", song)
        self.assertEqual(character["Music/O_32LIFE.ogg"], levels["Music/O_321UP.ogg"])
        for key, sample in (("32GFZ1", 183902), ("32GFZ2", 297092),
                            ("32BOSS", 1100295), ("321UP", 735)):
            track = files[f"Music/O_{key}.ogg"]
            self.assertIn(f"LOOPPOINT={sample}".encode(), track)
            self.assertIn(f"LOOPSTART={sample}".encode(), track)
        self.assertNotIn(b"LOOPPOINT=", files["Music/O_32ACLR.ogg"])
        self.assertNotIn(b"LOOPSTART=", files["Music/O_32ACLR.ogg"])
        self.assertIn("Skins/32X/STNDA1.png", files)
        self.assertEqual(files["Lua/world.lua"].split(b"local wallscrollers", 1)[0].count(b"]={"), 23)
        self.assertEqual(struct.unpack_from(">II", files["Graphics/X32CHAR.png"], 16), (128, 128))
        expected_portrait = (Path(__file__).resolve().parents[1] / "srb32x" / "X32CHAR.png").read_bytes()
        self.assertEqual(files["Graphics/X32CHAR.png"], expected_portrait)
        self.assertEqual(files["Skins/32X/XTRAB0.png"], expected_portrait)
        master_portrait = Path(__file__).resolve().parents[1] / "assets" / "32x-sonic-portrait-master.svg"
        master_root = ET.fromstring(master_portrait.read_text(encoding="utf-8"))
        self.assertEqual(master_root.attrib.get("viewBox"), "0 0 1024 1024")
        self.assertNotIn("data:image", master_portrait.read_text(encoding="utf-8"))
        self.assertFalse(master_root.findall(".//{http://www.w3.org/2000/svg}image"))
        self.assertEqual(struct.unpack_from(">II", files["Skins/32X/XTRAA0.png"], 16), (32, 32))
        for key, size, grab in (("Skins/32X/LIFEA0.png", (16, 16), (8, 12)),
                                ("Skins/32X/SIGNA0.png", (70, 53), (35, 49)),
                                ("Skins/32X/SIGNB0.png", (62, 48), (31, 44)),
                                ("Sprites/XIGNF0.png", (76, 78), (38, 74))):
            raw = files[key]
            self.assertEqual(struct.unpack_from(">II", raw, 16), size, key)
            pos = raw.index(b"grAb")
            self.assertEqual(struct.unpack_from(">ii", raw, pos+4), grab, key)
        original = read_png(files["Sprites/XIGND0.png"])[2]
        eggman = read_png(files["Sprites/XIGNA0.png"])[2]
        blank = read_png(files["Sprites/XIGNF0.png"])[2]
        green = {palette[i*3:i*3+3] for i in range(96, 112)}
        for y, row in enumerate(blank):
            for x in range(76):
                i = x*3
                pixel = row[i:i+3]
                panel = 6 <= x <= 69 and 8 <= y <= 45
                self.assertEqual(pixel in green, panel, (x, y))
                if not panel:
                    # No mustache on the sides, quills above, or chin below.
                    rail = original if 8 <= y <= 45 else eggman
                    self.assertEqual(pixel, rail[y][i:i+3], (x, y))
        # The red X sits above the 2 and 3 on both box spines, while the
        # finger interrupts five red pixels and six shadow pixels on both.
        red = palette[37*3:38*3]
        gold = palette[65*3:66*3]
        glove = {(8, y) for y in range(21, 26)} | {(9, 20)} | {(9, y) for y in range(22, 27)}
        for frame, left, top in (("A", 35, 49), ("B", 31, 44)):
            rows = read_png(files[f"Skins/32X/SIGN{frame}0.png"])[2]
            x = 3*(left-30)
            self.assertEqual(rows[top-35][x:x+3], red)
            self.assertEqual(rows[top-35][x+21:x+24], red)
            self.assertEqual(rows[top-3][x+18:x+21], red)
            self.assertEqual(rows[top-2][x+21:x+24], palette[31*3:32*3])
            for gx, gy in glove:
                px, py = gx + left - 31, gy + top - 44
                self.assertEqual(rows[py][3*px:3*px+3], original[gy+1][3*(gx+4):3*(gx+5)], (frame, gx, gy))
            # Stripes reach the first row of each panel at the left edge.
            self.assertEqual(rows[0 if frame == "A" else 7][:3], gold)
            if frame == "A":
                self.assertNotEqual(rows[1][:3], gold)  # zigzag cutout
                self.assertEqual(rows[6][-6:-3], gold)
                for y, row in enumerate(rows[:49]):
                    inset = (0, 1, 2, 3, 3, 2, 1)[y % 7]
                    for i in range(inset):
                        self.assertNotEqual(row[3*i:3*i+3], gold)
                        self.assertNotEqual(row[3*(69-i):3*(70-i)], gold)
        # The entire portrait must align, even where it crosses the rim.
        branded = read_png(files["Sprites/XIGNE0.png"])[2]
        badge = read_png(files["Skins/32X/SIGNB0.png"])[2]
        self.assertEqual(branded[49:], original[49:])
        for y, row in enumerate(badge, 1):
            self.assertEqual(branded[y][:18], original[y][:18])
            self.assertEqual(branded[y][210:], original[y][210:])
            for x in range(6, 70):
                i = 3*x
                pixel = row[i-21:i-18] if 7 <= x <= 68 else palette[:3]
                if pixel != palette[:3]:
                    expected = pixel
                elif 8 <= y <= 45:
                    expected = gold if (x+y-83) % 15 < 9 else palette[222:225]
                else:
                    continue
                self.assertEqual(branded[y][i:i+3], expected, (x, y))
        self.assertNotEqual(files["Graphics/X32C0.png"], files["Graphics/X32C24.png"])
        for key in ("M_HAND5", "TAILWAG6", "KFIST7", "SBLINK3", "KBLINK2", "TBLINK2"):
            self.assertIn(f"Graphics/{key}.png", files)
        for key in ("XFRTA0", "XINGG0", "XIGNA0", "XIGND0", "XUS1A0", "XWR2J0", "XYSRA1"):
            self.assertIn(f"Sprites/{key}.png", files)
        for source in ("B1", "33", "3D", "3C", "62", "AB"):
            effect = files[f"Sounds/DSX32{source}.wav"]
            samples = decode_adpcm(lookup["S3K_"+source].read())
            self.assertEqual(effect[44:], struct.pack(f"<{len(samples)}h", *samples))
            self.assertNotIn(f"Sounds/DSS3K{source}.wav", files)
            self.assertEqual(struct.unpack_from("<HH", effect, 20), (1, 1))
        # Every effect and track is private, including the 1-up.
        self.assertEqual([k for k in files if k.startswith("Sounds/") and not k.startswith("Sounds/DSX32")], [])
        self.assertEqual([k for k in files if k.startswith("Music/") and not k.startswith("Music/O_32")], [])
        for event in ("SPRING", "SPRONG", "ITEMUP", "POP", "STRPST", "DMPAIN", "TOKEN",
                      "S3K33", "SPLISH", "BKPOOF", "CHCHNG"):
            self.assertNotIn(f"Sounds/DS{event}.wav", files)
        for event in ("JUMP", "SPIN", "SPNDSH", "SKID", "GASP", "THOK", "ZOOM", "DROWN",
                      "NGSKID", "WDJUMP", "DWNIND", "SHLDLS", "S3K4A", "S3K43"):
            self.assertNotIn(f"Sounds/DS{event}.wav", files)
        for event, sample in re.findall(r"^(DS\w+) = (DS\w+)$", files["Skins/32X/S_SKIN"].decode(), re.M):
            self.assertTrue(sample.startswith("DSX32"), event)
            self.assertIn(f"Sounds/{sample}.wav", files)
        for i in range(64):
            self.assertIn(f"Graphics/X32C{i}.png", files)
        for key in ("X32BRACK", "X32ZZRD", "X32ZZBL", "X32ZIGBL", "X32ZIGRD",
                    "X32YBTOT", "SLIDGAME", "SLIDOVER", "X32F065", "X32MINUS"):
            self.assertIn(f"Graphics/{key}.png", files)
        # The HUD graphics have private names, which only srb32x/hud.lua draws, on the 32X maps.
        from srb32x.art import HUD_GRAPHICS
        self.assertEqual([k for k in files if k[9:-4] in HUD_GRAPHICS], [])
        # The title cards draw these in the level-title font, which v0.2a lacks.
        for char in "123456?":
            data = files[f"Graphics/X32F{ord(char):03}.png"]
            self.assertEqual(struct.unpack_from(">I", data, 20)[0], 20)
        self.assertNotIn("Graphics/X32F048.png", files)
        # Only a build with --engine photographs the special stages.
        self.assertEqual(sorted(k for k in files if re.fullmatch(r"Graphics/MAP..P\.png", k)),
                         [f"Graphics/MAPX{i}P.png" for i in range(1, 8)])
        for i in range(1, 5):
            self.assertEqual(files[f"Graphics/X32ARRO{i}.png"], files[f"Graphics/X32ARRO{i+4}.png"])
        for key, width in (("XUS1A0", 74), ("XSTAA0", 142), ("XANRA0", 40),
                           ("XFZCA0", 70), ("XOM1A0", 16), ("XASRA0", 28)):
            self.assertEqual(struct.unpack_from(">I", files[f"Sprites/{key}.png"], 16)[0], width)
        source = Path(__file__).resolve().parents[1] / "srb32x"
        self.assertEqual(levels["Lua/32X.lua"], (source / "campaign.lua").read_bytes())
        for key, name in CHARACTER_LUA.items():
            self.assertEqual(character[key], (source / name).read_bytes())
        self.assertEqual(files["Lua/enemies.lua"], (source / "enemies.lua").read_bytes())
        self.assertEqual(files["Lua/objects.lua"], (source / "objects.lua").read_bytes())
        self.assertEqual(files["Lua/smooth.lua"], (source / "smooth.lua").read_bytes())
        # Its PostThinkFrame hook must follow every script that steps a 30 Hz
        # object there, and precede the title replays that drive robots.
        scripts = [k for k in files if k.startswith("Lua/")]
        for name in ("world", "objects", "32X", "enemies"):
            self.assertLess(scripts.index(f"Lua/{name}.lua"), scripts.index("Lua/smooth.lua"))
        self.assertLess(scripts.index("Lua/smooth.lua"), scripts.index("Lua/demo.lua"))
        # Each enemy or shield frame must have either a single view or all eight
        # rotations, including the other half of mirrored patch names.
        for prefix, frames in {
            "XOSS": 3, "XPOS": 3, "XISH": 2, "XUZZ": 2, "XBUZ": 2, "XETN": 1,
            "XRET": 1, "XSHL": 2, "XRCH": 3, "XBFS": 3, "XPSH": 10, "XSHI": 1,
            "XGGM": 22, "XGGN": 7,
            "XFOR": 9, "XELE": 5, "XMAG": 7, "XWND": 4, "XARM": 8,
        }.items():
            views = {chr(65+i): set() for i in range(frames)}
            for path in files:
                if path.startswith("Sprites/"+prefix):
                    suffix = Path(path).stem[4:]
                    for frame, angle in zip(suffix[::2], suffix[1::2]):
                        views[frame].add(angle)
            for frame, angles in views.items():
                self.assertIn(angles, [{"0"}, set("12345678")], prefix+frame)
        for name, width in [("XGGMA1", 124), ("XGGNA1", 140)]:
            self.assertEqual(struct.unpack_from(">I", files[f"Sprites/{name}.png"], 16)[0], width)
        self.assertEqual(files["Skins/32X/S_SKIN"], (source / "S_SKIN").read_bytes())
        soc = levels["SOC/32X.soc"].decode()
        skin = files["Skins/32X/S_SKIN"].decode().splitlines()
        self.assertEqual(soc.count("FlickyList = MT_FLICKY_01,MT_FLICKY_02,MT_FLICKY_03,MT_FLICKY_12"), 7)
        self.assertIn("thokitem = MT_NULL", skin)
        self.assertIn("spinitem = MT_NULL", skin)
        self.assertIn("NumDemos = 3", soc)
        for i, slot in enumerate(("X1", "X4", "Y1"), 1):
            demo = files[f"DEMO_{i:03}"]
            self.assertTrue(demo.startswith(b"\xf0SRB2Replay\x0f"))
            self.assertEqual(struct.unpack_from("<4sH", demo, 32),
                             (b"PLAY", 100 + (ord(slot[0])-65)*36 + int(slot[1])))
            self.assertEqual(demo[-1], 128)
            self.assertEqual(demo[-7351:-1:7], bytes([15])*1050)
        self.assertIn("DisplayName = 32X Sonic", character["SOC/32XSONIC.soc"].decode())
        self.assertNotIn("Character", soc)
        self.assertIn("realname = 32X_Sonic", skin)
        self.assertIn("hudname = 32X_Sonic", skin)
        self.assertIn("name = sonic32x", skin)
        self.assertIn("prefoppositecolor = Yellow", skin)
        # Techno Hill 3 ends in the credits unless credits.lua finds all six emeralds.
        self.assertIn("NextLevel = XC", soc.split("Level X6\n")[1].split("\n\n")[0])
        self.assertIn("LevelName = 32X Castle Eggman", soc)
        castle = soc.split("Level X7\n")[1].split("\n\n")[0]
        self.assertIn("NextLevel = XC", castle)
        # world.lua runs the cartridge lightning. SRB2's storm adds rain.
        self.assertIn("Lua.X32Lightning = true", castle)
        self.assertNotIn("Weather", soc)

        # Only the acts are in Record Attack, under their own headings.
        # Marathon skips the cards, and the title map is hidden.
        self.assertEqual(soc.count("RecordAttack = true"), 7)
        self.assertEqual(soc.count("MarathonNext = Credits"), 2)
        self.assertIn("LevelName = 32X Greenflower", soc.split("Level X1\n")[1].split("\n\n")[0])
        self.assertIn("Hidden = true", soc.split("Level XT\n")[1].split("\n\n")[0])
        # The pack's own unlocks replace SRB2's: Record Attack after
        # Greenflower 3, after the main configuration names the game data.
        self.assertLess(soc.index("GameData = srb32x.dat"), soc.index("CLEAR UNLOCKABLES"))
        for clear in ("UNLOCKABLES", "CONDITIONSETS", "EXTRAEMBLEMS"):
            self.assertIn("CLEAR "+clear, soc)
        self.assertIn("Type = RecordAttack\n", soc)
        self.assertIn("ConditionSet 1\nCondition1 = MapBeaten X3\n", soc)
        # The pack's Level Select lists only its own maps: platter 4, which
        # SRB2's maps never use. They keep 1 for a completed save slot's.
        self.assertIn("Type = LevelSelect\nVar = 4\n", soc)
        headers = {block.split("\n")[0][6:]: block for block in soc.split("\n\n") if block.startswith("Level ")}
        self.assertEqual({k for k, v in headers.items() if "LevelSelect = 5\n" in v},
                         {f"X{i}" for i in range(1, 8)} | {f"Y{i}" for i in range(6)})
        self.assertIn("LevelSelect = 0\n", headers["XT"])
        self.assertIn("LevelSelect = 0\n", headers["XC"])
        self.assertEqual({k for k, v in headers.items() if "BonusType = Boss" in v}, {"X3", "X6"})
        self.assertEqual(soc.count("BonusType = "), 2)
        # An explicit SelectHeading would be uppercased independently
        # of LevelName and make the menu repeat the zone on each tile.
        for i, zone in enumerate(["Greenflower"]*3 + ["Techno Hill"]*3 + ["Castle Eggman"], 1):
            block = headers[f"X{i}"]
            self.assertIn(f"LevelName = 32X {zone}\n", block)
            self.assertIn(f"Act = {(i-1)%3+1}\n", block)
            self.assertIn("NoZone = true", block)
            self.assertNotIn("SelectHeading", block)
        for i in range(6):
            block = headers[f"Y{i}"]
            self.assertLess(block.index("LevelName = "), block.index("SelectHeading = 32X Special Stages"))
        # Castle Eggman and each special stage stay locked until visited,
        # by silent unlockables outside the Extras menu and its checklist.
        locks = {k: re.search(r"^Unlockable = (\d+)$", v, re.M) for k, v in headers.items()}
        self.assertEqual({k: int(m[1]) for k, m in locks.items() if m},
                         {"X7": 12, **{f"Y{i}": 13+i for i in range(6)}})
        for slot, n in (("X7", 12), *((f"Y{i}", 13+i) for i in range(6))):
            self.assertIn(f"\nUnlockable {n}\nHeight = 0\nConditionSet = {n}\nType = None\nNoCecho = true\n"
                          f"\nConditionSet {n}\nCondition1 = MapVisited {slot}\n", soc)
        self.assertEqual(soc.count("Type = None\n"), 7)
        # The main configuration makes MAPY0-Y5 the special stages.
        maincfg = soc.split("\n\n")[0]
        self.assertIn("\nSStage_Start = Y0\nSMPStage_Start = Y0", maincfg)
        self.assertIn(b"MAPX6={18,19,22,", files["Lua/world.lua"])
        self.assertIn(b"MAPX7={0,40,621}", files["Lua/world.lua"])
        # Every sector shows the SRB2 level for its cartridge colormap row.
        # Lightning steps through the cartridge levels of the sky sectors.
        self.assertIn(b"local lightlevels = {" + ",".join(map(str, LIGHT_LEVELS)).encode() + b"}\n",
                      files["Lua/world.lua"])
        storms = dict(re.findall(r"(MAP..)=[{]([{][0-9,{}]*[}])[}]\n",
                                 files["Lua/world.lua"].decode().split("local stormlights = {")[1]))
        self.assertEqual(set(storms), {"MAPX7"})
        for name, slot in SLOTS.items():
            rom = list(struct.iter_unpack("<hh5Bx", stages[name]["SECTORS"].read()))
            # A bobbing platform's control sector takes its target's light.
            cart_sides = records(stages[name], "SIDEDEFS", "<HBBH")
            for (_, code, tag), (*_, front, _) in zip(struct.iter_unpack(">HBB", stages[name]["LDFLAGS"].read()),
                                                      records(stages[name], "LINEDEFS", ">4H")):
                lights = {sector[4] for sector in rom if sector[-1] == tag}
                if code == 160 and len(lights) == 1:
                    control = cart_sides[front][0]
                    rom[control] = (*rom[control][:4], *lights, *rom[control][5:])
            sectors = read_pwad(files[f"Maps/MAP{slot}.wad"])["SECTORS"]
            self.assertEqual([light for light, in struct.iter_unpack("<20xH4x", sectors)],
                             [light_level(sector[4]) for sector in rom], slot)
            if slot == "X7":
                skies = [(n, sector[4]) for n, sector in enumerate(rom) if sector[3] == 255]
                self.assertGreater(len(skies), 100)
                self.assertEqual(storms["MAPX7"], ",".join(f"{{{n},{light}}}" for n, light in skies))
        # SH-2 texel pairs: each row the cartridge selects darkens the
        # palette by close to 1/16, as LIGHT_LEVELS assumes.
        colormap = lookup["COLORMAP"].read()
        luma = [(0.299*r + 0.587*g + 0.114*b)/255 for r, g, b in struct.iter_unpack("3B", palette)]
        lit = [i for i in range(256) if luma[i] > 0.15]
        for row in range(16):
            pairs = [colormap[row*512 + 2*(i ^ 128):][:2] for i in lit]
            ratio = sum((luma[a]+luma[b])/2/luma[i] for i, (a, b) in zip(lit, pairs)) / len(lit)
            self.assertAlmostEqual(ratio, 1 - row/16, delta=0.02)
        # Belts carry twice the control line's dx/dy per cartridge tick.
        self.assertIn(b"MAPX4={[58]={4,0},[72]={0,4},", files["Lua/world.lua"])
        self.assertIn(b"[20]={0,8},", files["Lua/world.lua"])
        # The rock behind the picnic lift stays fixed, with the grass
        # still bottom-pegged. The crate face follows the moving floor.
        picnic = read_pwad(files["Maps/MAPX2.wad"])["LINEDEFS"]
        for line in (182, 1317, 1640):
            flags, = struct.unpack_from("<H", picnic, line*14 + 4)
            self.assertEqual(flags & (16 | 256), 256)
        self.assertEqual(struct.unpack_from("<H", picnic, 329*14 + 4)[0], 12)
        # Special Stage 6 lifts move both planes from their control sectors.
        self.assertIn(b"MAPY5={{20,944,944,32,0,0,1},{19,112,304,16,0,0,1}}", files["Lua/lifts.lua"])
        # Crusher: 64-unit line, 8 units up and 2 down, floor+1 to start.
        self.assertIn(b"{36,61,524288,131072,1217,1664}", files["Lua/lifts.lua"])
        # Continuous mover: 16-unit line, 4 units at most, no delay.
        self.assertIn(b"{424,0,642,586,262144,0,0}", files["Lua/lifts.lua"])
        self.assertIn("NextLevel = Credits", soc.split("Level XC\n")[1])
        self.assertIn("SkyNum = 3230", soc.split("Level XC\n")[1])
        self.assertNotIn("CreditsCutscene", soc)
        self.assertIn("MAPXC", read_pwad(files["Maps/MAPXC.wad"]))
        self.check_nodes("XC", read_pwad(files["Maps/MAPXC.wad"]))
        self.assertIn("Music/O_32CRED.ogg", files)
        self.assertNotIn("Music/O__CREDS.ogg", files)
        self.assertIn("Lua/credits.lua", files)
        for i in range(1, 13):
            card = files[f"Graphics/X32CR{i}.png"]
            self.assertEqual(struct.unpack_from(">II", card, 16), (320, 200))
        self.assertEqual(len({files[f"Graphics/X32CR{i}.png"] for i in (8, 9, 10, 11, 12)}), 5)
        # The cartridge life face doubles as SRB2's continue icon (XTRA frame C).
        self.assertIn("Skins/32X/XTRAC0.png", files)
        for i in range(1, 7):
            frames = {files[f"Graphics/X32E{i}{j}.png"] for j in range(3)}
            self.assertEqual(len(frames), 3)
            for gem in frames:
                self.assertEqual(struct.unpack_from(">II", gem, 16), (22, 22))
        self.assertEqual(soc.count("WarningTitle = true"), 2)
        self.assertEqual(soc.count("SpecialStageSpheres"), 6)
        self.assertEqual(soc.count("SpecialStageTime"), 6)
        for source_name, slot in SLOTS.items():
            m = read_pwad(files[f"Maps/MAP{slot}.wad"])
            self.assertEqual(next(iter(m)), "MAP"+slot)
            blank = self.check_cartridge_walls(slot, stages[source_name], m)
            self.check_blank_middles(slot, m, files, blank)
            self.assertEqual(len(blank), {"X1": 4, "X4": 15, "X7": 3}.get(slot, 0), f"MAP{slot}")
            if slot == "X1":
                # The grass edge OpenGL drew as a column of repeats.
                self.assertTrue(set(struct.unpack_from("<2H", m["LINEDEFS"], 769*14+10)) & set(blank))
            self.check_nodes(slot, m)
            sectors = len(m["SECTORS"]) // 26
            self.assertEqual(len(m["REJECT"]), (sectors*sectors+7)//8)
            lines = list(struct.iter_unpack("<7H", m["LINEDEFS"]))
            sides = list(struct.iter_unpack("<28xH", m["SIDEDEFS"]))
            tags = list(struct.iter_unpack("<24xH", m["SECTORS"]))
            water = [sides[line[5]][0] for line in lines if line[3] == 120]
            tints = {line[4] for line in lines if line[3] == 606}
            self.assertNotIn(0, tints)
            self.assertEqual(set(water), {i for i, (tag,) in enumerate(tags) if tag in tints})
            self.assertFalse(any(line[3] in (121, 123) for line in lines))
            if slot in ("X2", "X5"):
                # R_WallEarlyPrep shows sky through every closed sky sector,
                # including 583 behind an upper texture in Techno Hill 2.
                windows = {252} if slot == "X2" else {343, 436, 464, 583, 708, 828, 838, 860}
                horizons = {sides[r[5]][0] for r in lines if r[3] == 41}
                self.assertEqual(horizons, windows)
                # From inside, every window edge is a one-sided horizon,
                # so no other room shows through it.
                for _, _, line, side in extended_nodes(m)[2]:
                    if sides[lines[line][5+side]][0] in windows:
                        self.assertEqual((lines[line][3], side, lines[line][6]), (41, 0, 65535))
                for index in windows:
                    low, high = struct.unpack_from("<hh", m["SECTORS"], index*26)
                    self.assertEqual(low, high)
                for line in lines:
                    if line[6] != 65535 and any(sides[i][0] in windows for i in line[5:]):
                        self.assertTrue(line[2] & 1)
                        near, far = line[5:]
                        if sides[near][0] in windows:
                            near, far = far, near
                        floor, ceiling = struct.unpack_from("<hh", m["SECTORS"], sides[near][0]*26)
                        plane, = struct.unpack_from("<h", m["SECTORS"], sides[far][0]*26)
                        self.assertTrue(floor < plane < ceiling)
            if slot == "X5":
                self.assertFalse(any(line[3] == 100 for line in lines))
                self.assertEqual(sum(line[3] == 101 for line in lines), 63)
                focus = []
                for _, _, _, action, tag, side, _ in lines:
                    self.assertNotEqual(action, 422)
                    _, duration, name = struct.unpack_from("<hh8s", m["SIDEDEFS"], side*30)
                    if name == b"X32FOCUS":
                        focus.append((action, tag, duration))
                self.assertCountEqual(focus, [(443, 69, 256), (443, 81, 0), (443, 81, -1)])
                # The executors are undrawn copies of their walls. Their
                # triggers run every line of the control sector, as
                # P_LinedefExecute does on the cartridge.
                drawn = len(stages["MAP05"]["LINEDEFS"].read()) // 8
                copies = [line for line in lines if line[3] == 443]
                self.assertEqual(len(copies), 4)
                for a, b, _, _, _, side, back in copies:
                    self.assertEqual(back, 65535)
                    walls = [line for line in lines[:drawn] if line[:2] == (a, b)]
                    self.assertEqual(len(walls), 1)
                    self.assertEqual(walls[0][3], 0)
                    self.assertEqual(sides[walls[0][5]], sides[side])
                for i in (619, 1711, 2959, 4188):
                    self.assertTrue(lines[i][2] & 1024)
                    self.assertEqual(lines[i][3] // 100, 3)
            if slot == "X2":
                self.assertEqual(len(water), 20)
                self.assertIn(b"#40A0FFM", m["SIDEDEFS"])
            things = list(struct.iter_unpack("<hhHHH", m["THINGS"]))
            self.assertTrue(any(t[3] == 1 and not (t[4] & 2) for t in things))
            if slot == "X2":
                source_things = list(struct.iter_unpack("<hhHHH", stages["MAP02"]["THINGS"].read()))
                self.assertEqual(len(source_things) - len(things), 167)
                self.assertFalse(any(t[3] & 4095 == 523 for t in things))
            self.assertFalse({322, 410, 435, 760, 761, 762}.intersection(t[3] & 4095 for t in things))
            if slot == "X7":
                self.assertEqual(set(chains), {i for i,t in enumerate(things) if t[3] in (1104,1107)})
            if slot.startswith("Y"):
                goal = int(soc.split("Level "+slot+"\n")[1].split("SpecialStageSpheres = ")[1].split()[0])
                self.assertGreaterEqual(sum(t[3] & 4095 == 1706 for t in things), goal)
            if slot in ("X1", "X2", "X4", "X5", "X7"):
                self.assertIn(8192, {s[0] for s in struct.iter_unpack("<22xH2x", m["SECTORS"])})

    def test_chsel_build(self):
        """Building with SRB2's music.pk3 adds 32X Character Select, Record Attack,
        NiGHTS Mode, Marathon Run, and Continue music without altering any of the
        16 original cartridge tracks."""
        candidates = []
        if os.getenv("SRB32X_ENGINE_DATA"):
            candidates.append(Path(os.environ["SRB32X_ENGINE_DATA"]))
        candidates.append(Path("/Applications/Sonic Robo Blast 2.app/Contents/Resources"))
        music_dir = next((p for p in candidates if (p / "music.pk3").is_file()), None)
        if music_dir is None:
            self.skipTest("set SRB32X_ENGINE_DATA to an SRB2 data directory with music.pk3")
        lumps = load(Path(os.environ["SRB32X_INPUT"]))
        plain_levels, _, _ = build(lumps)
        extra_levels, _, _ = build(
            lumps,
            chsel_midi=chsel.load_midi(music_dir),
            conti_midi=conti.load_midi(music_dir),
            recat_midi=recat.load_midi(music_dir),
            nitat_midi=nitat.load_midi(music_dir),
            spec8_midi=spec8.load_midi(music_dir),
            inter_midi=inter.load_midi(music_dir),
        )
        for key in ("O_32CHSL", "O_32CONT", "O_32RECA", "O_32NITA", "O_32SPC8", "O_32INTR"):
            self.assertNotIn(f"Music/{key}.ogg", plain_levels)
            self.assertIn(f"Music/{key}.ogg", extra_levels)
        for flag in ("chsel", "conti", "recat", "nitat", "spec8", "inter"):
            self.assertIn(f"local {flag} = false\n".encode(), plain_levels["Lua/separate.lua"])
            self.assertIn(f"local {flag} = true\n".encode(), extra_levels["Lua/separate.lua"])
        # All 16 cartridge tracks remain byte-identical.
        for key, data in plain_levels.items():
            if key.startswith("Music/"):
                self.assertEqual(extra_levels[key], data, key)
        extra_keys = (
            "Music/O_32CHSL.ogg", "Music/O_32RECA.ogg", "Music/O_32NITA.ogg",
            "Music/O_32SPC8.ogg", "Music/O_32CONT.ogg", "Music/O_32INTR.ogg",
        )
        for key in extra_keys:
            track = extra_levels[key]
            self.assertTrue(track.startswith(b"OggS"), key)
            self.assertEqual(track[28:35], b"\x01vorbis", key)
            self.assertEqual(struct.unpack_from("<BI", track, 39), (2, 44100), key)
        self.assertIn(b"LOOPPOINT=64060", extra_levels["Music/O_32CHSL.ogg"])
        self.assertIn(b"LOOPSTART=64060", extra_levels["Music/O_32CHSL.ogg"])
        self.assertIn(b"LOOPPOINT=733530", extra_levels["Music/O_32RECA.ogg"])
        self.assertIn(b"LOOPSTART=733530", extra_levels["Music/O_32RECA.ogg"])
        self.assertAlmostEqual(ogg_seconds(extra_levels["Music/O_32RECA.ogg"]), 80.633, delta=0.01)
        self.assertIn(b"LOOPPOINT=117600", extra_levels["Music/O_32NITA.ogg"])
        self.assertIn(b"LOOPSTART=117600", extra_levels["Music/O_32NITA.ogg"])
        self.assertAlmostEqual(ogg_seconds(extra_levels["Music/O_32NITA.ogg"]), 45.333, delta=0.01)
        self.assertIn(b"LOOPPOINT=758520", extra_levels["Music/O_32SPC8.ogg"])
        self.assertIn(b"LOOPSTART=758520", extra_levels["Music/O_32SPC8.ogg"])
        self.assertAlmostEqual(ogg_seconds(extra_levels["Music/O_32SPC8.ogg"]), 154.800, delta=0.01)
        self.assertNotIn(b"LOOPPOINT=", extra_levels["Music/O_32CONT.ogg"])
        self.assertAlmostEqual(ogg_seconds(extra_levels["Music/O_32CONT.ogg"]), 11.731, delta=0.01)
        self.assertIn(b"LOOPPOINT=617400", extra_levels["Music/O_32INTR.ogg"])
        self.assertIn(b"LOOPSTART=617400", extra_levels["Music/O_32INTR.ogg"])
        self.assertAlmostEqual(ogg_seconds(extra_levels["Music/O_32INTR.ogg"]), 94.000, delta=0.01)
        self.check_headroom({k: extra_levels[k] for k in extra_keys})
        entries = read_musicdef(extra_levels["MUSICDEF"])
        self.assertEqual(len(entries), 22)
        self.assertEqual(list(entries)[:6], ["32ntro", "32chsl", "32reca", "32nita", "32spc8", "32gfz1"])
        self.assertEqual(list(entries)[-3:], ["32over", "32cont", "32intr"])
        arr = chsel.ARRANGERS
        self.assertEqual(entries["32chsl"]["title"], "32X Character Select")
        self.assertEqual(entries["32chsl"]["alttitle"], "Get ready!")
        self.assertEqual(entries["32chsl"]["authors"], f"clairebun, {arr}")
        self.assertEqual(entries["32chsl"]["soundtestcond"], "0")
        self.assertAlmostEqual(float(entries["32chsl"]["bpm"]), 150.0, delta=0.01)
        self.assertEqual(entries["32reca"]["title"], "32X Record Attack")
        self.assertEqual(entries["32reca"]["alttitle"], "Record Attack")
        self.assertEqual(entries["32reca"]["authors"], f"clairebun, {arr}")
        self.assertEqual(entries["32reca"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32reca"])
        self.assertAlmostEqual(float(entries["32reca"]["bpm"]), 120.0, delta=0.01)
        self.assertEqual(entries["32nita"]["title"], "32X NiGHTS Mode")
        self.assertEqual(entries["32nita"]["alttitle"], "NiGHTS Mode")
        self.assertEqual(entries["32nita"]["authors"], f"clairebun, Arrow, {arr}")
        self.assertEqual(entries["32nita"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32nita"])
        self.assertAlmostEqual(float(entries["32nita"]["bpm"]), 135.0, delta=0.02)
        self.assertEqual(entries["32spc8"]["title"], "32X Marathon Run")
        self.assertEqual(entries["32spc8"]["alttitle"], "Marathon Run")
        self.assertEqual(entries["32spc8"]["authors"], f"clairebun, {arr}")
        self.assertEqual(entries["32spc8"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32spc8"])
        self.assertAlmostEqual(float(entries["32spc8"]["bpm"]), 83.72, delta=0.05)
        self.assertEqual(entries["32cont"]["title"], "32X Continue")
        self.assertEqual(entries["32cont"]["alttitle"], "Continue?")
        self.assertEqual(entries["32cont"]["authors"], f"clairebun, {arr}")
        self.assertEqual(entries["32cont"]["soundtestcond"], "0")
        self.assertAlmostEqual(float(entries["32cont"]["stoppingtime"]), 11.731, delta=0.01)
        self.assertEqual(entries["32intr"]["title"], "32X Intermission")
        self.assertEqual(entries["32intr"]["alttitle"], "Intermission")
        self.assertEqual(entries["32intr"]["authors"], f"clairebun, Masato Nakamura, {arr}")
        self.assertEqual(entries["32intr"]["soundtestcond"], "0")
        self.assertNotIn("stoppingtime", entries["32intr"])
        self.assertAlmostEqual(float(entries["32intr"]["bpm"]), 120.0, delta=0.05)
