# SRB32X graphics and map investigation

## Follow-up on the sky windows

The fixed views in the original investigation below missed two problems that appear when turning the camera.

- **Greenflower 2.** Rotate right on the exit sill. At camera (−7428, −9858, 3040), yaw 158°, pitch −8°, OpenGL showed purple flowers through the sky.
- **Techno Hill 2.** From (−5376, 9968, 1280) in sector 464, turn clockwise toward 315°. The chase camera could enter the sky sector and lose sight of the room in both renderers. In a 144-sample comparison, the camera crossed into the sector 45 times before the fix and zero times afterward. The player positions matched.

The [converter](srb32x/geometry.py) keeps these sky sectors closed at the midpoint of the height range shared by their neighboring rooms. It removes textures from a copy of the near side and retains the blocking edges and horizon segments. This keeps the camera inside the room and closes the gap in OpenGL’s depth buffer. Castle Eggman’s three disjoint storeys still use the full height range.

## Original investigation before the window fix

I checked the v0.2a ROM, the installed level pack (byte-identical to the project build), and SRB2 2.2.15 on the MacBook. I found reproducible invisible barriers inherited from the cartridge and no confirmed converter defect. I left the map and graphics code unchanged.

### Sky colors

The saved OpenGL configuration uses shaders, nearest filtering, the sky dome, and **Palette rendering on**. In that mode you see ordered dithering. Turning **Palette rendering off** with the other three settings unchanged lets the sky shader reconstruct the cartridge ramps. This setting affects the entire game. I left the saved preferences alone.

The cartridge uses a changing BGR555 background color and separate Genesis artwork. The 4×4 Bayer pattern in `srb32x/art.py` approximates those ramps for indexed rendering. It isn't a recording of dots in the original scanline table. All 255 non-key colors from the ROM's first PLAYPALS bank match vanilla SRB2 PLAYPAL after the index permutation in `srb32x/skies.py`. The converter uses a subset per ramp, reserves colors for scenery, and embeds indexed patches. It does not replace vanilla PLAYPAL.

| ROM sky | Distinct scanline colors | Palette indices in generated ramp | Rows mixing colors |
|---|---:|---:|---:|
| Greenflower 2 | 35 | 11 | 101 of 288 |
| Techno Hill 1 | 99 | 22 | 149 of 440 |
| Techno Hill 2 | 40 | 15 | 178 of 344 |
| Castle Eggman, no flash | 66 | 31 | 64 of 276 |

Counts cover the gradient before scenery and clipping. In a 640×400 GFZ2 capture at (−7460, −9600, 3100), yaw 248°, pitch +5°, the clear sky rectangle x=90–324, y=60–154 contained 9 RGB values in Software, 9 in palette OpenGL, and 15 in shader OpenGL with palette rendering off. The first two showed dots, the third showed continuous horizontal bands. Software pixels matched PLAYPAL exactly. OpenGL output RGB values differed, so these are displayed color counts, not inferred texture indices.

### Techno Hill 2

Of 128 converted two-sided impassable lines, 105 already carry bit 1 in ROM MAP05. The other 23 border eight closed sky sectors. The cartridge rejects a zero-height neighbor and independently rejects ML_BLOCKING in [p_move.c](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_move.c#L202-L226). The converter opens those sky sectors for drawing and keeps their collision. Of the original 105, 89 have zero middle textures on both sides. 58 of those have at least 48 units of vertical overlap before checking 3D floors or approach geometry.

I tested the stock player with gravity and object collisions disabled, keeping line collision enabled. At the following zero-based lines, P_CheckPosition accepted both endpoints 40 units either side of the midpoint and P_TryMove rejected the crossing in two runs. All three have ROM flags 5, special 0, line tag 0, sector tags 0, and no middle artwork on either side.

| MAPX5 line | Midpoint and test Z | Vanilla MAP05 line and middle art |
|---|---|---|
| 392 | (6656, 7296, 1380) | 7478, THZ2N14L / THZ2N3HB |
| 1783 | (9056, 9024, 1380) | 11073, THZ2N14L / THZ2N3HB |
| 2922 | (−10320, 2304, 1232) | 16519, THBCMP1 / blank |

Vanilla endpoints match after adding (8192, 2048). A camera looking north at line 392 shows a slot with rings and a corridor beyond. The cartridge retains the obstruction while dropping the visible PC panels. Restoring PC art or removing collision would change the cartridge experience. A fourth probe at 4568 failed the far endpoint check and is inconclusive.

The 16 special-140 lines with tag 255 have no matching sector and are separate from these barriers. Flag 512 is another case. The cartridge tests the front texture's height even for invisible texture zero ([p_move.c](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_move.c#L244-L291)). The converter uses a transparent 16-unit texture to retain that collision, covered by the existing line 2033 test in `tests/fences.lua`.

### Greenflower 2 ending window

The stepped opening near the exit looks into ROM sector 252, tag 0, floor and ceiling both 3008, both sky. Lines 729, 1391, and 1597 face sectors 279, 35, and 95 with ceilings 3392, 3264, and 3136. Vanilla MAP02 has the same three blocking edges. The converter opens 252 to 3008–3392, retains collision, and routes inward-facing BSP segments to one-sided horizon lines (41). This is a sky opening.

I checked fixed views from (−7330, −9270) at Z 2860 and 3060 and (−7460, −9600) at Z 3100. Software and OpenGL showed the stepped frame and sky. The dark inverted shapes beneath the hills persisted with palette rendering off. The ROM SKY1 bitmap itself has pixels below the waterline at row 128. For example, column 568 spans rows 96–159, with the lower 32 pixels in darker colors. Empty columns such as 0 end at 128 and fill with skybottomcolor 142. No adjacent room leaked through in those views. I cannot identify a different transient artifact without the original camera path.

### Scope and verification

The Dec 20 game log loads the two packs without ReplayRecorder. There was no ~/srb2/luafiles/client/replays directory or MAPX recording in the sibling recorder project. The temporary recorder test files were vanilla MAP01 and MAP02. These probes establish reproducible locations, not the exact points the player encountered.

All engine probes used disposable homes and separate output directories. No installed files, original recordings, or settings were changed. No commit. The only file from this investigation in the project is this report.

The ROM-backed complete demo conversion, Castle sky, and sky shader unit tests all passed (3 tests in 230.53 seconds). I also decoded the installed build's extended nodes. The five sector 252 segments use lines 43, 1787, 1788, 1789, and 1634, each special 41 on side 0.
