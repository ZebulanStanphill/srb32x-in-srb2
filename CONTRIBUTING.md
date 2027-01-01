# Contributing to SRB32X in SRB2

Follow the [build instructions](README.md#rebuild) to generate all three packs from your local copy of the demo, or use `--elemental-only` to build SRB32X Elemental Shield without it. Keep ROMs and generated add-ons out of Git.

## Release filenames

Use underscores between the prefix, add-on name, and version. Use dashes between words in the add-on name. Releases use [Semantic Versioning](https://semver.org/) (`vMAJOR.MINOR.PATCH`, with an optional prerelease suffix such as `v1.0.0-rc.1`). The version belongs to the port and is independent of the cartridge demo’s version.

For example, passing `--release-version 1.0.0` or `--release-version v1.0.0` gives these names.

- `SL_SRB32X_v1.0.0.pk3`
- `CL_SRB32X-Sonic_v1.0.0.pk3`
- `L_SRB32X-Elemental-Shield_v1.0.0.pk3`

The test runner defaults to unversioned builds. Use `--levels`, `--character`, and `--elemental` to [test a release build](#running-srb2-checks).

### Preparing a release

Use [`tools/build_release.py`](tools/build_release.py) to build, verify, and stage all three versioned PK3s along with `SHA256SUMS.txt` and a draft `RELEASE_NOTES.md` in `build/release/<version>/`.

```sh
python3 tools/build_release.py v1.0.0 \
  --source /path/to/SRB32X_v0.2a.zip \
  --engine "/Applications/Sonic Robo Blast 2.app"
```

The script requires a clean working tree (pass `--allow-dirty` to override). It builds all three packs, checks ZIP integrity, Ogg Vorbis track headers, and all 13 level-select thumbnails, runs the Python unit tests (with `SRB32X_INPUT` set) and `tools/check_game.py` against the versioned build, and writes `SHA256SUMS.txt` and `RELEASE_NOTES.md`. Pass `--elemental-only` to stage only `L_SRB32X-Elemental-Shield` without a ROM, or `--skip-tests` / `--skip-game-tests` during local iteration.

After reviewing `build/release/v1.0.0/RELEASE_NOTES.md`, use [`tools/publish_release.py`](tools/publish_release.py) to validate the staged archives and checksums and create a GitHub release with `gh`.

```sh
# Validate locally and print the commands without modifying git or GitHub:
python3 tools/publish_release.py v1.0.0 --dry-run

# Upload the three PK3s and SHA256SUMS.txt to a draft GitHub release (default):
python3 tools/publish_release.py v1.0.0

# Or create and push an annotated v1.0.0 tag and publish immediately:
python3 tools/publish_release.py v1.0.0 --publish
```

By default, `publish_release.py` saves a draft release targeting `HEAD` without pushing a public tag until you publish the draft on GitHub. Pass `--push` to push the current branch if `HEAD` is not on the remote yet, or `--prerelease` to mark the release as a prerelease.

## Where to make changes

Edit the sources below and rebuild the packs to test your changes.

The character pack, `CL_SRB32X-Sonic.pk3`, holds [S_SKIN](srb32x/S_SKIN), its sprites, sounds, and 1-up music, the `CHARACTER` SOC in [`__main__.py`](srb32x/__main__.py), and [player.lua](srb32x/player.lua), [camera.lua](srb32x/camera.lua), and [sonic.lua](srb32x/sonic.lua). These must run on any map with SRB2’s own objects, so they never read the campaign’s map numbers or use the level pack’s object types or sprites. `split()` in [`__main__.py`](srb32x/__main__.py) moves the sounds the character Lua and S_SKIN name into the character pack. A sound both packs name is copied into each, as `DSX32B6` is. Neither pack frees a slot the other frees.

The optional `L_SRB32X-Elemental-Shield.pk3` contains only [elemental.lua](srb32x/elemental.lua) and uses SRB2’s own objects and sounds. The level pack, `SL_SRB32X.pk3`, includes the same script as `Lua/stomp.lua`. The converter sets a local `standalone` flag in each copy. The first copy registers the hooks, and the shared `x32elemental` table records whether the optional pack extends them to other maps.

The two core packs talk only through two globals, read with `rawget` so either pack works alone. The level pack’s [maps.lua](srb32x/maps.lua), its first script, sets `x32level` with `act()`, `stage()`, `castle()`, `which()`, and `map()`. They recognize the pack’s maps by the `Lua.X32Map` and `Lua.X32Number` keys in their level headers, never by `spstage_start` or `sstage_start`, which a later add-on’s MAINCFG can move onto SRB2’s own maps. The character pack sets `x32sonic` with its frame hook lists and `steam`, `canPickup`, `focus`, `afterimage`, and `missSound`. SRB2 runs hooks of a kind in the order they were added, so the character pack adds its PreThinkFrame, ThinkFrame, PostThinkFrame, and PlayerThink functions to `x32sonic.frames` instead of hooking them directly. Its own hooks run those lists only when `x32level` is absent. Otherwise campaign.lua runs them between the chains and the enemies, where the combined pack ran them, whichever pack loads first. New character hooks of those four kinds should use `frame()`.

| Feature | Source |
| --- | --- |
| Movement and character settings | [player.lua](srb32x/player.lua) and [S_SKIN](srb32x/S_SKIN) |
| Character Select portrait | [X32CHAR.png](srb32x/X32CHAR.png) (`128×128` in-game) and [32x-sonic-portrait-master.svg](assets/32x-sonic-portrait-master.svg) (vector master) |
| Automatic camera | [camera.lua](srb32x/camera.lua) |
| 32X Sonic’s ring scatter, pickup lockout, and bubbles | [sonic.lua](srb32x/sonic.lua) |
| Steam vents, special-stage timers, and tokens | [campaign.lua](srb32x/campaign.lua) |
| Castle Eggman chain paths and behavior | [geometry.py](srb32x/geometry.py) and [chains.lua](srb32x/chains.lua) |
| Enemies | [enemies.lua](srb32x/enemies.lua) |
| Drawing 30 Hz objects on every tic | [smooth.lua](srb32x/smooth.lua) |
| Shield layers, pickups, and effects | [objects.lua](srb32x/objects.lua) |
| Rising floors, moving floors, crushers, and the Techno Hill 2 drop | [lifts.lua](srb32x/lifts.lua) and [geometry.py](srb32x/geometry.py) |
| Conveyors and lightning | [world.lua](srb32x/world.lua), [geometry.py](srb32x/geometry.py), and [skies.py](srb32x/skies.py) |
| Sector light levels | `LIGHT_LEVELS` in [geometry.py](srb32x/geometry.py) |
| Level objects and title animation | [world.lua](srb32x/world.lua) |
| Campaign ending, credit cards, and the credits skip | [credits.lua](srb32x/credits.lua), [credits.py](srb32x/credits.py), and the level headers in [`__main__.py`](srb32x/__main__.py) |
| Sound Test entries | [musicdef.py](srb32x/musicdef.py) |
| 32X menu, Continue, and Intermission music generators | [chsel.py](srb32x/chsel.py), [recat.py](srb32x/recat.py), [nitat.py](srb32x/nitat.py), [spec8.py](srb32x/spec8.py), [conti.py](srb32x/conti.py), and [inter.py](srb32x/inter.py) |
| Special-stage thumbnail cameras | [thumbnails.py](srb32x/thumbnails.py) and [thumbnails.lua](srb32x/thumbnails.lua) |
| Added level-title glyphs | `TITLE_GLYPHS` in [art.py](srb32x/art.py) |
| Title cards, HUD, and results on the converted maps, drawn with the private `HUD_GRAPHICS` names | [hud.lua](srb32x/hud.lua) and [art.py](srb32x/art.py) |

## Regenerating title demos

The cartridge steers relative to its camera, so replaying the same inputs with a slightly different camera changes Sonic’s route. During title demos, [demo.lua](srb32x/demo.lua) corrects positions, angles, and animation using recorded tracks from v0.2a. Use the [gameplay checks](#behavior-checks) to test live physics. A correct replay can mask a movement bug.

Each `srb32x/routes/MAPxx.csv` row contains the source tic, player x/y/z and yaw, view x/y/z, yaw, and pitch, player animation state, and whether a homing attack is running (1 or 0). `MAPxx-events.csv` lists each ring and sphere the cartridge collects and each robot it destroys, as tic, cartridge object type, x/y/z, and points scored. `MAPxx-robots.csv` holds the tic, an object id, its type, x/y/z, and yaw for every robot whenever it moves, until it is destroyed. Angles use 65536 units per turn. The converter checks the IDMO hashes and interpolates the samples at 35 Hz. It combines button presses with the captured pose, height, and homing flag to cue jumps, rolls, missed locks, and homing attacks. The character pack draws the same 30 Hz afterimages during playback as it does in live play. Playback moves each robot along its path, destroys it at the recorded tic and position with the recorded score, and collects the recorded pickups. The host's own contacts, damage, dust, and splashes are suppressed. To regenerate the tracks, compile `tools/capture.c` against the [PicoDrive libretro core](https://github.com/libretro/picodrive/tree/1890c2932234c9d30f4cd3851d02228baae8f09e) with its libretro-common include directory. Run the executable with a raw v0.2a ROM path and an empty output directory. The sampler uses the v0.2a SH-2 memory layout and is optional for normal builds.

## Measuring the credit cards

`tools/cardtimes.c` links against the same PicoDrive core and takes the raw ROM path. It enters the title cheat (Up, Down, Down, Down, Up) while the logo fades in, opens **About**, and presses Mode and C, which v0.2a answers with the credits. It reads F_Ticker’s `cardTimer` and `curCard` from SDRAM 0x87e4 and 0x87e6 after every frame and prints the 60 Hz frames each card lasts. The button timing suits this core. `frames` in [credits.lua](srb32x/credits.lua) and `durations` in [the credits test](tests/credits.lua) hold the results. The additional port, track-arrangement, and Character Select artwork credits on pages 8 through 10 each use the opening card’s duration.

## Conversion details

### Maps and artwork

The reader locates the embedded WAD, follows its directory offsets, and expands LZEXE streams. Map conversion recombines split records, decodes signed texture offsets, expands the triangular visibility table, and builds new nodes from the cartridge’s segs ([`nodes.py`](srb32x/nodes.py)). SRB2 rebuilds the collision grid at load time.

The cartridge’s own tree has leaves whose segs all lie on one line and partitions along sector edges. SRB2’s Software renderer copes, but its OpenGL renderer cuts each leaf’s floor polygon from the map bounds along the node lines and then the leaf’s segs ([`hw_bsp.c`](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/hardware/hw_bsp.c)), and on those leaves it left 38 floors in Greenflower 1 without a polygon and spread the big bridge over its neighbors.

Seven lines inside sectors in Greenflower 1 and 2 have segs on only one side. On Greenflower 1 line 405, [`CutOutSubsecPoly`](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/hardware/hw_bsp.c#L443-L541) cut away the grass west of the fence in sector 151, since no seg on that side gave it a leaf of its own. For a line with the same sector on both sides and segs on only one, the converter adds a reversed copy of each seg. Lines with no segs stay out of the tree. The converter snaps the seg ends exactly onto their lines, splits them into convex single-sector leaves, and writes ZDoom extended nodes, which SRB2 reads from `NODES` alone. Two leaves in Castle Eggman 1 keep overlapping walls of two sectors that no seg line separates. SRB2 computes each seg’s texture offset from its line, which matches every cartridge offset.

OpenGL also draws a two-sided middle texture that lies wholly outside the opening as a stretched column from the opening to the texture’s edge, where Software draws nothing. The converter leaves out those middles between sectors that never move (`hidden_middles` in `geometry.py`), such as the grass edge 848 units above Greenflower 1 line 769. It pegs each middle as SRB2 does, to the higher floor with the lower-unpegged flag, which a binary map turns into ML_MIDPEG.

Line flags keep the cartridge’s meaning where SRB2 shares it. Flag 512 is the cartridge’s `ML_MIDTEXTUREBLOCK`, a solid front middle texture in `P_TryMove`, and SRB2’s `ML_MIDSOLID` on lines without a special. The converter clears it on one-sided lines and on lines with a special, where SRB2 reads it as an option, such as colormap-only water. A two-sided middle of texture 0 with the flag gets the transparent `XWCLEAR` of the same height. `enemies.lua` lets the objects the cartridge moves by momentum through those textures ([Fences and glass](FEATURES.md#fences-and-glass)).

The converter decodes the Castle Eggman chain vectors at build time.

SRB2 reads text instead of textures from the sidedefs of some line specials, including the Lua executor (443), and the last line using a sidedef sets its special. The two Techno Hill 2 executors that stand on visible walls therefore move to copies of their lines that the BSP never draws. Their triggers get SRB2’s disregard-order flag, so they run every line in the control sector, as `P_LinedefExecute` does on the cartridge. A one-sided wall needs no other flag for that.

The 32X renderer shows only sky through a closed sky sector, whatever the near side’s textures ([`R_WallEarlyPrep`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase1.c#L506-L511)). The converter keeps the window closed at the midpoint of the vertical span shared by all neighboring rooms. This keeps the chase camera out and lets the upper and lower sky walls meet in OpenGL. The converter clears all three textures on a copy of the room side so other walls can still use the original. Castle Eggman’s three storeys have no shared height, so its window spans all three. Each seg inside a window gets its own one-sided horizon line. Seen through the window, those segs extend the sky planes to the horizon and hide whatever room lies beyond. The rooms keep the original two-sided lines.

To check a texture question against the cartridge, run the ROM in an emulator with the player and the chase camera held at a chosen view, then render SRB2 from the same position, angle, and pitch. The camera sits at `0x8088` in SDRAM (`camera_t` in `p_camera.h`) and the drawn view at `0x88c0`. A patched copy of the ROM can replace a flat with a pattern of four colored quadrants. Fix the header checksum at `0x18E`, or the cartridge stops on a red screen. This probe confirmed which way the rotated flats turn.

For each indexed PNG, the converter trims the palette, reserves the transparent index when needed, and tries every bit depth that fits (1, 2, 4, or 8 bits per pixel). It compares each PNG stored directly in the PK3 and compressed with ZIP Deflate, then keeps the smallest entry.

The level-title font lacks the digits and question mark SRB2 needs. `TITLE_GLYPHS` in `art.py` lists, for each new glyph, rectangles copied from cartridge letters. Where a copied stroke meets another or ends at a cut, the converter recasts the shadow as the cartridge letters fall: on the next row directly below each face pixel and one to its right, and two rows down one or two to its right. Shadow pixels copied together with everything that casts them keep the artist’s version.

The ROM only supplies level-select pictures for campaign acts. The converter photographs the six special stages at build time. With `--engine`, the converter writes a draft level pack, runs SRB2 with `thumbnails.lua` and SDL’s dummy video and audio drivers in a temporary home directory, and adds the pictures to the final pack. Each camera in `SHOTS` (`thumbnails.py`) gives a position, angle, and downward aim. The script hides the player and holds a cutaway view there while SRB2 saves a 320×240 software screenshot. The converter averages it to 96×72, matches each pixel to the nearest cartridge palette color, and stretches the result to 160×100 exactly as for the campaign pictures. The session loads the same [preload library](#speed-parallel-sessions-and-seeds) as the test runner, at real speed and unseeded, only to keep SRB2’s error box off the screen, so a failed start ends at once with SRB2’s error in the converter’s message. `srb32x/offscreen.py` holds the code both share: the engine and data checks, which accept a macOS app, the compiler, and the session environment. To try a camera, edit `SHOTS` and rebuild with `--engine`. Use the `thumbnails` check below to confirm the pack has all 13 pictures.

See [enemies and bosses](FEATURES.md#enemies-and-bosses) for examples of 32X enemy behavior and [inactive linedef specials](FEATURES.md#inactive-linedef-specials) for the PC map actions left unused by SRB32X.

### Fixed skies

The converter flattens the fixed skies into native SRB2 patches. It aligns the strips with the first change in the artwork so the title, Greenflower, and Special Stage 1 can share their landscape at different elevations. Their lower strips retain the water color specified by each map.

### Moving skies

The converter preserves the 256- and 320-pixel sky scroll widths. For [moving skies](FEATURES.md#graphics-sound-and-presentation), `srb32x/skies.py` stores the art once as shared patches. Each SRB2 `TEXTURES` entry places those patches at the offsets for a range of camera heights. The converter checks every offset, including the map defaults, before trimming rows hidden behind opaque foreground. It uses a 512-pixel texture when both halves of every layer match. Maps with lightning get four more sets: the two distant and two close brightness steps, each applied to the gradient, with the Genesis planes lifted out of shadow for close strikes. Unchanged layers share their patches. `srb32x/skies.lua` follows the displayed view after camera and demo updates. SRB2 caches the compositions it draws, so visiting many heights uses more texture memory. Split-screen shares the primary view’s sky.

### Audio

Game Music Emu—built with the cycle-accurate Nuked OPN2 YM2612 core (`-DGME_YM2612_EMU=Nuked`)—renders FM and PSG while FFmpeg decodes the separate 32X ADPCM bank. `load_gme()` probes YM2612 SSG-EG support at startup and rejects GENS-only builds, because Techno Hill 2 and Castle Eggman 1 rely on SSG-EG modulation. `synth()` sets a flat SN76489 PSG equalizer (`treble = 0.0`, `bass = 16.0`) via `gme_set_equalizer()` so Game Music Emu does not apply its default −14 dB / 80 Hz treble cut to the PSG alone, and a pair of test tones calibrates Game Music Emu to the VGM clock. The drum bank keeps only the drums the cartridge’s mixer plays: PCM and IMA ADPCM whose data chunk header starts within the first 60 bytes, the only part of the header [`S_SetChannelData`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marssound.c#L1088-L1146) scans. It silences the rest. The open hi-hat `DROHAT1`, which only Techno Hill 1 calls, fails both: it is MS ADPCM, and its 50-byte format chunk puts the data chunk at byte 70. The bank keeps it anyway, as `RESTORED` in `audio.py`, an intentional change. In PicoDrive the 68000 relays all of Techno Hill 1’s hi-hat hits to the SH-2, and the 32X output of the attract demo is bit-identical with the hi-hat’s format tag changed. Re-encoded as IMA ADPCM with a short header, the hi-hat sounds from its first call. `percussion()` emulates the cartridge’s SH-2 PWM mixer: eight concurrent channels with [`S_AllocateChannel`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marssound.c#L990-L1085) duplicate-instant rejection and equal-priority voice stealing, linear stereo panning and fixed-point scaling (`((255 − pan) × volume × 64) >> 10` and `(pan × volume × 64) >> 10`, shifted `>> 16`) from [`sh2_mixer.s`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/sh2_mixer.s#L174-L245), and [`S_Update`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marssound.c#L950-L960)’s 10-bit PWM rail clamp (`2..1032`, centered at `515`). The converter keeps the drum bank at 22.05 kHz, mixes the two streams with +1.5 dB of gain and a zero-latency lookahead limiter at −2.16 dBFS so isolated transients do not clip after codec overshoot while matching SRB2’s music loudness, and encodes stereo Ogg Vorbis at 44.1 kHz. Track renders run in parallel across CPU cores and write into the archive in deterministic order. Drum samples can ring past the end of a track. For looping tracks, the converter synthesizes the VGM continuously across the loop boundary into a second pass until the longest tail ends—preserving live YM2612 envelopes, LFO, SSG-EG, and PSG state—and moves the loop point forward by the same length. Drums hit just before the source loop point can ring into the loop too, and only the first pass has them, so the loop point also moves past their tails. The jump back then lands where the same drums ring as at the end. A 128-sample blend joins the final 2.9 milliseconds of the file to the audio immediately preceding the final loop point. This smooths the Ogg wrap without changing the beat or shortening the track. Tracks that play once end with silence after the last tail. Looping tracks store the loop point in 44.1 kHz samples in both `LOOPPOINT` and `LOOPSTART`.

`srb32x/chsel.py`, `srb32x/recat.py`, `srb32x/nitat.py`, `srb32x/spec8.py`, `srb32x/conti.py`, and `srb32x/inter.py` generate strict 60 Hz (`0x62`-only) VGM 1.60 arrangements of SRB2’s Character Select (`Music/D__CHSEL`), Record Attack (`Music/D__RECAT`), NiGHTS Mode (`Music/D__NITAT`), Marathon Run (`Music/D_SPEC8`), Continue (`Music/D__CONTI`), and Intermission (`Music/D__INTER`) tracks from `music.pk3` whenever `--engine` or `--engine-data` is provided. All six use YM2612 Channel 3 Extended Mode, SN76489 Tone-3-clocked white noise, and the 32X PWM drum bank (leaving stock ROM slots untouched—`recat.py`, `nitat.py`, `spec8.py`, and `inter.py` add no extra PWM slots at all—and verifying <= 8 concurrent PWM voices) and render through the same `audio.render()` pipeline without modifying the 16 cartridge tracks. You can also run `python3 -m srb32x.chsel`, `python3 -m srb32x.recat`, `python3 -m srb32x.nitat`, `python3 -m srb32x.spec8`, `python3 -m srb32x.conti`, or `python3 -m srb32x.inter` with `SRB32X_v0.2a.zip /path/to/music.pk3` directly to inspect or audition each track on its own.

`musicdef.py` writes the `MUSICDEF` lump in the 2.2.0 syntax of SRB2’s own, one word per value with underscores for spaces, and refuses a value that would not survive it or SRB2’s field sizes. It takes each title from `DMAPINFO` and fails if a track has none or two, and the alternative titles and authors from the GD3 tags of the VGM files. Its `Stoppingtime` for each song played once is the length of the encoded track, read from the last Ogg page. Its `BPM` for each track comes from `bpm()`, which reads the onsets of the VGM file’s FM key-ons and drum hits at the 44.1 kHz VGM clock the Ogg tracks play at. It picks the tempo between 110 and 220 BPM whose beats, eighths, and sixteenths those onsets keep to most closely, then refines it on the sixteenths of the whole track. On the decoded tracks longer than 20 seconds, the periodicity of the audio’s onsets at the sixteenths agrees with it to 0.03 % and their autocorrelation over a bar to 0.2 %. The archive test holds each track’s value.

## Format references

The enemy implementation follows the [cartridge actor and animation definitions](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/info.c), [enemy routines](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c), and [contact rules](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c).

The technical references include the [32X map record definitions](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/doomdata.h), [32X level loader](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_setup.c), [player behavior](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c), [chase camera](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_camera.c), [WAD appender](https://github.com/dgrove727/srb32x-wad-appender), and SRB2's [PK3](https://www.wiki.srb2.org/wiki/PK3) and [level header](https://www.wiki.srb2.org/wiki/Level_header) documentation.

## Tests

### Converter

```sh
python3 -m unittest -v
SRB32X_INPUT=/path/to/SRB32X_v0.2a.zip python3 -m unittest -v
```

The first command runs synthetic codec, geometry, light level, Sound Test, and PK3 ordering tests, and checks that a title demo robot path moves on every tic and matches its capture on cartridge ticks. The second also builds the real archive and checks map coverage, sector light levels against the ROM's colormap, start flags, visibility table sizes, exits, each level’s music and post-boss music against `DMAPINFO`, the Sound Test entries, the drum formats, that no decoded track clips, sphere availability, sky alignment, the node structure, the middle textures left out, Techno Hill gradient coverage, water isolation, and narrow sprite dimensions. It also converts every map on its own and checks the 3D floor types, the walls of texture 0 and of height-swapping 3D floors, line flag 512, the object flags, water ripples, and bobbing-platform light. They also convert the archive twice at once with different `PYTHONHASHSEED` values and require byte-identical packs. The first command also covers the archive reader (`load()`), `--inspect` without FFmpeg or Game Music Emu, the `--engine` checks, `tests/test_runner.py`, which drives the runner with a stand-in engine through a pass, an I_Error, a Lua error, a timeout, a runner exception, and a Ctrl-C, and `tests/test_release.py`, which covers `tools/build_release.py` and `tools/publish_release.py`.

### Running SRB2 checks

Run the offscreen suite with a local SRB2 2.2.15 executable and all three packs freshly built [the documented way](README.md#rebuild), with `--engine`, so the `thumbnails` case finds the special-stage pictures.

```sh
python3 tools/check_game.py /path/to/srb2 --logs build/checks
python3 tools/check_game.py /path/to/srb2 --only poses sign animated actorcycles bosses rebound rebound-stock demos
```

The [runner](tools/check_game.py) starts each case with a temporary home directory and SDL’s dummy video and audio drivers. It checks for a positive completion message from every map as well as Lua warnings and failed assertions. A game process that quits early fails the test. A case whose session ends with `I_Error()`, exits with an error code, or dies from a signal reports that first, then the Lua warnings and the missing results. A session still running after 360 seconds is killed. Its log keeps the output up to then, and the result line names the errors it had printed. An exception in the runner itself, such as an unreadable pack or save, fails only that case, and with `--logs` the traceback goes to `<case>.traceback.txt`. Ctrl-C, or a SIGTERM to the runner, cancels the queued cases, kills the SRB2 sessions the runner started by their process IDs, removes their home directories, and exits with status 130. Each session runs in its own process session, so a Ctrl-C in the terminal reaches only the runner. For cases with maps, a generated driver script changes maps and quits after the listed number of game tics instead of using `+wait`. Under CPU load SRB2 runs several tics per frame, so a frame count could let a level end and send the next `+map` into the intermission. The title and credits checks exercise the scripts inside the supplied level pack. The provenance check reads the texture, flat, patch, and sprite names of the level pack and `srb2.pk3`, fails on any shared name, and gives the script the wall names each converted map assigns. The `opengl` case, on macOS only, starts SRB2’s OpenGL renderer offscreen, visits every converted map, and has the library dump the floor polygons the renderer built for each. It requires each sector’s polygons to cover the area its sides enclose, or the area its segs enclose where the cartridge leaves out segs no wall shows, allowing a unit along the sector’s edges for slivers the renderer drops. Only excess coverage may also differ by 1% of the area, for Castle Eggman 1 sector 83. Applying that allowance to missing floors hid a gap of 34,632 square units in Greenflower 1 sector 151. On the cartridge’s own nodes it fails in Greenflower 1 and 2, Techno Hill 1, and Castle Eggman 1. The demos check runs the natural title cycle until all three recordings have played. It is the longest case, so the runner starts it first. On a 4-core, 8-thread Intel Mac the whole suite takes about five minutes with the defaults, against about 23 minutes for one case at a time in real time.

The runner loads `build/SL_SRB32X.pk3` and then `build/CL_SRB32X-Sonic.pk3`. Use `--levels` and `--character` for other builds, `--order character-first` to load the character pack first, `--data` for the directory containing the base game data, or `--help` for test names. On macOS, pass the app, such as `/Applications/Sonic Robo Blast 2.app`, or the executable inside it. The runner uses the bundle’s Resources directory. The OpenGL comparison below is separate.

The `elemental` case loads just `build/L_SRB32X-Elemental-Shield.pk3` (override with `--elemental`). Cases ending in `-combined` load all three packs. Other cases load both core packs unless their name ends in a variant. Cases ending in `-vanilla` load only the character pack and move 32X Sonic’s tests that need only open ground and the objects they spawn from MAPX1 to SRB2’s own Greenflower 1 (`VANILLA` in the runner), which starts at the same spot. The `launch` and `launch-vanilla` cases both use Arid Canyon 1. Cases ending in `-reversed` load the character pack first, for the tests most sensitive to hook order (`REVERSED`). `demos-levels` plays the title demos with the level pack alone, `stock` compares SRB2’s characters with each pack alone, and `isolation` compares SRB2’s own maps with and without the packs. Any Lua warning fails a case, so the vanilla cases also catch a character script that needs the level pack.

#### Speed, parallel sessions, and seeds

The runner compiles [`tools/preload.c`](tools/preload.c) with the system C compiler (on macOS, `xcrun clang` from Xcode or the Command Line Tools) into a temporary directory and loads it into every session with `DYLD_INSERT_LIBRARIES` on macOS or `LD_PRELOAD` on Linux. The engine must allow library injection, as the unsigned SRB2 2.2.15 macOS app does. The library does five things, each switched on by an environment variable that the runner sets.

- `SRB32X_SPEED` lets the game run faster than real time. SRB2 times its tics and frame cap with SDL’s performance counter, which reads `mach_absolute_time` on macOS and `clock_gettime` on Linux, and `SDL_Delay` sleeps with `nanosleep`. The library gives the engine and SDL, but not system libraries, a clock that advances by what the main thread sleeps and barely moves while it works. With the frame cap at 35, every frame then lasts exactly one tic, however long it really takes. SRB2 never builds two tics from one sample of input or turns a late frame into a single tic, as it does under CPU load in real time, so a busy machine slows a case down without changing it. The sleeps really last a third of their length at speed 3, so the game runs at that speed or as fast as the CPU allows. Other threads, such as the dummy audio driver, sleep until the game’s clock has advanced as far, but never longer than real time, so music and sound effects keep up with the game.
- `SRB32X_SEED` replaces the bytes SRB2 reads from `/dev/urandom` with a fixed stream. SRB2 seeds its random numbers from that file once, and each new game takes its seed from them, so the same seed repeats every random choice.
- `SRB32X_KEYS` types menu keys for the `savedata`, `records`, `soundtest`, `levelselect`, `creditskip`, and `isolation` cases. See [Save slots](#save-slots).
- `SRB32X_OPENGL`, on macOS, runs SRB2’s OpenGL renderer with SDL’s Cocoa driver and nothing on screen. The window is never ordered front and the app never activates, so it takes no focus and never grabs the mouse. Each GL context draws into its own 1920×1200 framebuffer object, which SRB2 2.2.15 never replaces, so its screenshots work. The session prints `preload: OpenGL windows stay off screen`.
- `SRB32X_POLYGONS` dumps the floor polygons the OpenGL renderer built for the current map when a script asks, for the `opengl` case.

On macOS, the library also keeps SRB2’s error message box off the screen. A failed start then ends the session with the error in the log instead of waiting for a click. Every session prints `preload: speed …` first, and on macOS `preload: message boxes stay off screen` once the box is replaced. Without a compiler the runner stops on macOS, since nothing else would hide the box, and runs unaccelerated elsewhere.

| Option | Effect |
| --- | --- |
| `-j N`, `--jobs N` | Runs N sessions at once, three quarters of the CPU threads by default. Each has its own home directory and network port. The longest cases start first. Results print in the usual order with each case’s duration. |
| `--speed F` | Sets the speed limit, 3 by default. The suite already uses all the CPU at that speed on a 4-core machine, so a higher value saves little. `--speed 1` leaves SRB2’s clock alone, so it runs in real time and may run several tics in one frame. |
| `--seed N` | Sets the seed, 1 by default. The runner prints it before the results. |
| `--seeds K` | Runs the cases whose results depend on random numbers (`RANDOM` in the runner), or the `--only` cases, with K seeds from `--seed` up. Each result line names its seed. |

With the same seed and speed, a case replays tic for tic, map changes included, however busy the machine is. Only `savedata`, whose menus follow the key timing, and `titlemusic` vary from run to run. The `titlemusic` case always runs at real speed after all the others, on its own. It compares the song position with the game clock across the loading wipe. The other cases count game tics. New tests should count tics too, since `getTimeMicros` follows the faster clock.

```sh
python3 tools/check_game.py /path/to/srb2 --seeds 20 --logs build/seeds
```

To reproduce a failure, run the case alone with the seed from its result line. The runner prints the command after the results. Add `--speed 1` to rule out the faster clock.

```sh
python3 tools/check_game.py /path/to/srb2 --only lightning --seed 7 -j 1 --logs build/checks
```

Without the library, on other systems, every case runs at real speed with SRB2’s own random seed, and the `savedata` case fails.

#### Individual checks

Run each gameplay test in a fresh SRB2 2.2.15 single-player session. Use absolute file paths if starting outside the project directory. Use Automatic mode for the Greenflower underwater camera check.

To jump directly to a map while testing, enable cheats in a disposable session and enter e.g. `map MAPX7` or `map MAPY0` in the console. Cheats disable saving for that session.

### Credits

The credits test checks all ten pages using the [measured card lengths](#measuring-the-credit-cards). It verifies each card’s first and last tic, the order and length of every fade step, the black hold after the last card, all 64 emerald combinations, both flash frames, and both values of SRB2’s seventh bit. It prints `32X emerald masks passed` after checking the caption and the position and brightness of each gem. Keep the test harness outside the pack.

```sh
cat tests/credits.lua srb32x/credits.lua > build/testcredits.lua
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 build/testcredits.lua +cheats on +map MAPXC +wait 15 +quit
```

### Camera

Run the camera check with 32X Sonic in Automatic and Manual modes, then with regular Sonic in Automatic mode. The test prints the map, character, active camera, and failure count. It checks orbit, recentering, underwater visibility, and the three Techno Hill focus triggers. For stock views it compares camera movement, position, and aim to SRB2’s own output.

```sh
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/camera.lua +cheats on +skin sonic32x +map MAPX1 +wait 112 +map MAPX2 +wait 112 +map MAPX5 +wait 112 +quit
```

### Gas pedal

Load the pedal test **before** the packs so it can supply input before the movement code runs. It checks acceleration, steering, reversing, rolling with a real Spin press, and landing. The spring control lock has its own test below. Repeat with `+skin sonic` to check that Custom 1 leaves ordinary Sonic stationary.

```sh
srb2 -file tests/pedal.lua build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 +cheats on +skin sonic32x +map MAPX1 +wait 90 +quit
```

### Sky parallax

Load the sky test before the packs with ordinary Sonic in chase view. It moves the camera across positive and negative height boundaries and checks that only the local sky changes. The archive test checks the independent layer offsets and shared art.

```sh
srb2 -file tests/skies.lua build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 +cheats on +skin sonic +map MAPX1 +wait 21 +map MAPX4 +wait 21 +map MAPX5 +wait 21 +map MAPX6 +wait 21 +map MAPX7 +wait 21 +quit
srb2 -file tests/skies.lua build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 +cheats on +skin sonic +map MAPY0 +wait 21 +map MAPY1 +wait 21 +map MAPY2 +wait 21 +map MAPY3 +wait 21 +map MAPY4 +wait 21 +map MAPY5 +wait 21 +quit
```

### Behavior checks

These cases drive 32X Sonic with real input through `p.cmd` and compare the results with values derived from the SRB32X v0.2a source. Load the scripts marked *before* ahead of the packs so their PreThinkFrame hook runs first. Enable sound effects for the cases marked *sound*, because `S_SoundPlaying` only reports sounds when sound is on.

| Case | Load | What it checks |
| --- | --- | --- |
| `tally` | inside HUD | The runner appends this check to a temporary copy of the HUD. Greenflower 1 ends 100 points below the score cap with 50,500 bonus points due. The displayed score starts at the original value and stops at SRB2’s cap. |
| `zero` | after | Two Crawlas facing opposite directions must both avoid turning back toward the player, including when the reverse direction is east (zero). Check sight at the edge of the forward arc and hit both edges of an Egg Guard shield from both sides. |
| `east` | after | Manual spindash release aimed due east and westward recoil when hit while moving east and facing north |
| `ringplane` | after | In a 2D section, eight scattered rings stay in the player’s plane. Collecting one while it blinks off still shows the pickup sparkle. |
| `damage` | before | Walking into a Crawla: ring loss, knock-back against Sonic’s motion, the pain hop’s height on every tic and its landing tic against the cartridge arc, three seconds of flashing, harmless contact while flashing, ring lifetimes after repeated hits, the Force shield’s two hits, and the Armageddon blast when hit. Last, a Crawla on the Greenflower pool floor: the [underwater hop of 4 units](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L604-L607) under [a sixth of the gravity](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L410-L416) on every tic, its apex, and landing tic |
| `death` | before | A starpost, a 0-ring hit and its toss, rising 203 units over 33 tics (`p_inter.c:496-497`, `p_user.c:385-393`), a crushing ceiling (a low one only forces a roll), a Castle Eggman pit, respawns, lives, and rings |
| `breath` | after | In the Greenflower pool, breath bubbles appear at mouth height and match Sonic’s size, first at half size and then under reversed gravity. |
| `drown`, `drownmusic` | after, sound | A drop into the Greenflower pool: [eight dive bubbles](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_mobj.c#L895-L925) on the cartridge’s 1/8- and 1/4-unit offsets, sinking at a sixteenth of his speed, then [breath bubbles](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1547-L1556) only on cartridge ticks, one at most, at his feet’s X and Y and 48/1.25 units up, at about the cartridge rate. Then air on entry, the countdown numbers, drowning and its sound, and the body sinking 60 to 80 units in the 35 tics after it floats up at 1/8 a tick (`p_inter.c:498-499`). `drownmusic` checks that the drowning music starts with 12 seconds of air left and carries on when SRB2 starts it again at 11. |
| `vanillasign-vanilla` | after | The native Greenflower sign holds the smaller portrait on frame B while the menu uses frame A |
| `lifesound` | after, sound | With 1-Up set to Sound, check stock Sonic’s sound effect and 32X Sonic’s cartridge jingle, score rewards at the life cap and with infinite lives, music resumption, and the results tally. |
| `lifejingle` | after, sound | With 1-Up set to Jingle, award a ring life and check the music on converted and vanilla maps, with both load orders and each pack alone. |
| `lives` | before | Extra lives at 100 and 200 rings and from a 1-up monitor broken by a homing attack, and a life for passing 50,000 points |
| `elemental`, `elemental-base-combined` | after | On MAP01, Sonic, Tails, and Knuckles stop without hopping, release eight flames on dry ground, and leave a rolling trail. Test the optional pack alone and with both core packs. |
| `elemental-levels`, `elemental-combined`, `elemental-first-combined` | after | On MAPX1, all six stock characters stop without hopping or releasing fire, even underwater, and leave no rolling trail. Test the level pack alone and all three packs with the optional pack last or first. Both maps also check enemy and monitor rebounds, repeat input, the Bubble Shield, and jump damage after a mid-dive shield change. `rebound-combined` checks 32X Sonic with the optional pack loaded. |
| `shieldfallback` | after | During descent, Whirlwind launches Sonic in 2D, at half size, and under reversed gravity. Whirlwind also works on the tic the character changes to 32X Sonic. The Force flash matches his scale and orientation. An Elemental dive keeps its pose and speed through a second Spin press and a switch out of 2D. |
| `shields` | before | Shields from real monitors: Whirlwind’s single uncurled jump during ascent or descent and its lack of response after walking off a ledge, Force stopping horizontal motion, the Elemental slam without horizontal speed or fire trail, Armageddon after a homing attack, and no Attraction ability |
| `targets` | after | A grab chain and an Egg Guard shield at equal and different distances in both spawn orders. In 2D and at half scale, a chain alone leaves the air move available for a second attempt, and a valid shield still attracts Sonic. Disabled chains cannot steal a lock from the shield or keep an existing lock. A shield that flashes or stops accepting collisions leaves the chain available. A chain just behind Sonic cannot steal a lock. A chain lock started on the tic the player switches to 32X Sonic survives the switch. |
| `homing`, `lockon` | after | Spin cancelling a lock, a rolling score chain of 100, 200, 500, and 1000, the chain ending on landing or a new jump, hidden lock-on markers, and the homing time of 119 cartridge ticks (`p_user.c` sets 120 and counts down in the same tick) |
| `effects` | after | At half size on the floor and ceiling, spindash dust and afterimages match Sonic’s size, orientation, and foot position. |
| `afterimages` | after | Homing at an out-of-reach Crawla leaves one solid afterimage per cartridge tick and none between them, each at Sonic's position before that tick's move, in his roll pose one frame ahead, stepping a frame per tick, and gone after five ticks (`p_user.c:1306-1312`, `p_base.c:915-930`). No SRB2 ghost appears for him |
| `chain` | before | A jump and homing press at a small grab chain: the 30-unit cartridge homing step, the grab while falling with the rolled 31-unit carry, and, with Jump held from the grab, the release only as the grab's 7-tick control lock ends (`p_inter.c:270-271`), with `PF_JUMPED` and `TICRATE>>2` ticks of flashing (`p_user.c:1092-1097`). It also checks an uncurled fall onto a large chain, steering as the grab lock ends, a forced roll in a low gap, and both latch restrictions under normal and reversed gravity. |
| `handling` | before | Whole-second distances for acceleration, coasting to rest, reversing, and a right-angle turn. At exactly 5 cartridge units per tick, Spin starts neither a roll nor a charge. Just above 5, Sonic rolls and then stops and resets the score chain when he uncurls. Below 5, Spin starts a spindash from rest even if Forward is released on the same tic. Under a 44-unit ceiling, Sonic gets the 8-unit push and another once roll friction slows him. A rolling landing keeps the roll and its speed. |
| `rebound`, `rebound-stock` | before | The Elemental slam: 28 units per tick down with no horizontal speed, the descent pose, and a plain landing on bare floor. On a Crawla and a monitor it reverses fully into the 30 Hz gravity arc. A plain jump onto a Crawla bounces into the same arc. If Jump was released before the contact, the bounce is halved on the next tick. A homing kill halves Sonic’s speed, rebounds at 8 units or more, and restores the air move. Cancelling with Spin just before impact preserves horizontal momentum and spends the air move. Also checks relocking after landing, and the Facestabber’s first and last hits and both Eggman bosses reversing horizontal speed with the attack spent. On an Egg Guard shield, the front turns Sonic along its facing at his own speed and the back shatters at half speed. Both halve and reverse vertical speed once and end homing. Sonic [homes](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L920-L991) onto the shield from the front and onto its guard from behind, then onto a shattered shield, whose back [shatters again](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L370-L384): it relaunches at 3 units along its facing and 4 up, moved [in the same tick](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_tick.c#L366-L382), and lasts 15 ticks from the last touch. `rebound-stock` checks regular Sonic’s piercing stomp on MAP01 with only the core packs. |
| `charge` | after | Hold Spin while switching twice between half size and full size. Check that the charge keeps building at the appropriate rate through release. |
| `dash` | before, sound | Spindash steering of 2.8125° per cartridge tick, the rev every 10 ticks, the launch speed, two charge dust puffs on each cartridge tick but every eighth and none of SRB2's, skid sound and dust only for a reversal above 12.5 units per tick, each puff showing all four frames and lasting 13 cartridge ticks, and landing a roll versus landing uncurled |
| `airborne` | before | A running jump with Spin held through the landing lands uncurled, ends the score chain, and does not roll. A 110-unit ceiling and a Spin-cancelled homing lock both leave the fall at cartridge gravity. A player object without a player passes the crush hook. At a scale just above 1, SRB2's own physics with the S_SKIN stats run within 4% of the cartridge's 253, 861, 1739, and 2639 units after 1 to 4 seconds. A roll skipping off the Greenflower pool keeps 15 of its 20 units a tic (`p_mobj.c:884-893`) |
| `pickups` | after | After a hit, a ring at Sonic is refused for the pain hop and [while the cartridge’s flash count is above 66](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L56-L62), and taken on the next tic, timed so the cartridge’s lockout runs a tic past SRB2’s |
| `chaincap`, `chaincap-stock` | after | Sixteen Crawlas killed in one tic from the air pay 32X Sonic the [cartridge’s 13,800 points](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L520-L546), with 1,000 for each enemy past the third, and stock Sonic [SRB2’s 31,800](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_inter.c#L2609-L2624) |
| `respawn`, `respawn-stock` | after | A ring at Sonic on every tic of a map's opening after a map change inside the pickup lockout, after a map change during the pain hop, and after dying inside the lockout must be taken. Fields on `player_t` outlive the map while `leveltime` restarts. 32X Sonic's lockout must still refuse a ring just after landing. `respawn-stock` checks that regular Sonic's pickups follow SRB2's `P_CanPickupItem` throughout |
| `stock` | before | The same input for Sonic, Tails, and Knuckles in 15 sessions: Greenflower 1 without any pack and with the character pack alone, and Greenflower 1 and MAPX1 with both packs, with the level pack alone, and with only its maps and SOC. MAPX1 loses its enemies first, since their 32X routines are world behavior. A ring appears at the player every tenth tic, a hit takes a shield at tic 120, and springs appear underfoot at tics 240 and 275. Position, momentum, angle, state, height, flags, rings, score, and flashing must match on every tic. Greenflower 1 must match the run without a pack, and MAPX1 the maps-only run. The runner builds the maps-only pack from `--levels` |
| `replacements-bare` | after | Replace X2, X5, and XC without new level headers. The scripts must ignore the inherited 32X keys when line or sector counts differ. |
| `replacements`, `replacements-seventh` | after | The runner loads a second pack with small rooms in XC, X5, X2, Y5, and XT. Checks for unwanted stasis, map-specific Lua errors, and the secret house unlocking after a replacement credits map. Tokens survive with six emeralds when the other pack restores SRB2’s range or adds MAPY6. |
| `isolation` | before, sound | SRB2’s own Greenflower 1, Techno Hill 1, and Deep Sea 1, the results after the first two, and SRB2’s credits after the third, in four sessions: without packs, with both, and with each alone. The same input drives Sonic for 210 tics on each map. Every session must print the same lines as the one without packs: a checksum of every object’s type, state, sprite, frame, tics, position, momentum, flags, color, skin, and scale and of the player on every tic, the music and the enabled HUD items on every tic of the levels and results, SRB2’s own `mobjinfo`, `states`, and `sfxinfo` entries at each map’s start and exit, and no sound the packs add may play by `S_IdPlaying`, which also sees sounds without an origin. Its five screenshots must be identical. Enter typed twice by the [preload library](#speed-parallel-sessions-and-seeds) must leave SRB2’s credits running |
| `splash` | before | Charging a spindash in a 24-unit pool splashes on every fifth cartridge tick at Sonic’s own position and the water’s top. At double size he keeps SRB2’s scaled splashes behind him. At normal size only the add-on’s splashes appear. Each meets the [cartridge’s conditions](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1534-L1544), and a slow underwater run makes none |
| `curl` | after | Spring Shell launch and curl on descent, including contact exactly at the top, chained homing attacks, upright vertical launches, and a horizontal spring that starts a fresh roll and resets the score chain. Two midair launches check that an unused homing attack stays available and a spent one stays spent, with the same fall in both cases. |
| `springlock` | before | Holding Forward into a real diagonal spring is ignored for 30 cartridge ticks, including ten SRB2 tics at half size. Jump held from the tic after a sideways spring jumps only 8 tics later, when its lock ends (`p_user.c:619-627`) |
| `launch` | before | Both red diagonal springs in Arid Canyon 1 carry 32X Sonic to the far ledge. A ground boost decays to running speed under held input. |
| `springs` | before | Castle Eggman 1: the two diagonal springs set 352 units above the floor stay there, and homing into the red diagonal spring at (14400,8400) locks onto it, not onto an Egg Guard across the map, then puts Sonic on the spring and launches him along its angle at 32 units per cartridge tick on both axes. The next steps cap horizontal speed at 30. |
| `walls` | before | Breakable walls with real input, one map load per run, at Greenflower 1’s line 562 and the Techno Hill 1 ledge strip that line 2770 opens. Walking into a wall leaves it closed for Sonic, Tails, Fang, and 32X Sonic, and so does a jump for Sonic and 32X Sonic. Rolling opens it for both. Knuckles opens it by walking and by gliding into it, but gliding into the face above the opening leaves it closed while he climbs. He walks off the Techno Hill 1 ledge across the line without opening it, then opens it walking back from below. Amy walks into the wall without opening it, then opens it with her hammer. Fang opens the ledge strip by bouncing onto it |
| `momentum` | after | Spilled rings and freed Flickies move by twice their momentum each cartridge tick (`p_base.c` P_XYMovement), and spilled rings bounce without friction. Flickies, a Buzz Bomber, and a Deton must be drawn on the line between their cartridge positions and keep moving in flight on every tic, the one without a cartridge tick included |
| `progress` | before | A token, the exit coast with input ignored, the score tally, failing and clearing a special stage, its ring bonus, 32X Sonic’s continue icon frame, and the return to the next act |
| `route` | after | Techno Hill 3 without all six emeralds ends in the credits map. With five and a token it goes to the sixth special stage and from there to Castle Eggman 1, as it does directly with all six. Castle Eggman 1 ends in the credits and awards the seventh emerald. |
| `tokens`, `tokens-levels` | after | Starting in SRB2’s Greenflower 1: a token leads to MAPY0 and back to Greenflower 2, a token with six emeralds and one with seven are cleared and the act goes on, and MAPY1 started with the `map` command leads to MAPX1. `tokens-levels` runs without the character pack |
| `capsule` | after | Greenflower 3 with a Tails bot: the bot held on the raised button for 40 tics must not press it. The player’s press lowers the button, makes both exit, and reaches the intermission |
| `starposts` | after | Touching Greenflower 1’s second starpost on cartridge tick 23 gives the skipped post a start time of zero. Then the first post flashes at once, the second spins for 23 cartridge ticks and then flashes, and the third stays idle. After a death, both passed posts flash from the first tic |
| `bosscamera` | after | Greenflower 3 with only the level pack, then `addfile` of the character pack during the act, as a client that joins skips MapLoad. 32X Sonic stands facing away from the frozen Eggmobile, and the Automatic camera must turn to within 20° of it |
| `creditskip` | before | The 32X cards must hand over to SRB2’s credits on tic 3,430, after their 5,879 frames at 60 Hz. In a fresh home directory, with no clear recorded, Enter typed by the [preload library](#speed-parallel-sessions-and-seeds) must skip those credits to the evaluation screen, so the title returns within 20 seconds of the press |
| `savedata` | after | A new game in save slot 3 and a later session that loads it, through SRB2’s own menus (see below) |
| `chselmusic` | after, sound | Enters Character Select through SRB2’s menus and backs out with Escape, checking that `_chsel` redirects to `32CHSL`, plays with the expected 1,453 ms loop point, and returns cleanly to `32NTRO` |
| `contimusic` | after, sound | Enters `GS_CONTINUING` from `MAPX1` and `MAP01` with `+usecontinues on`, verifying that converted maps play `32CONT` while vanilla maps keep `_CONTI` |
| `soundtest` | after | The Sound Test through SRB2’s own menus in four sessions: a new game that skips to Techno Hill 3 and clears it, which unlocks the Sound Test, then Up and Enter from its first entry, which wraps to the last, until every 32X entry has played and then SRB2’s last. Each must start the song the pack’s `MUSICDEF` names, in order, except Castle Eggman 1, which stays locked until a second new game skips to that act and clears it, and the session after that plays it too. The pack’s entries must name none of SRB2’s. Opening the Sound Test stops the title song, which the case expects |
| `records` | after, sound | Record Attack through SRB2’s own menus in five sessions: hidden at first, so the item below Start Game is the Tutorial; unlocked by a new game that skips to Greenflower 3 and clears it; a sound-enabled visit to Record Attack verifying `_recat` redirects to `32RECA` with its expected 16,633 ms loop point and returns to `32NTRO` on Escape; then Record Attack runs of MAPX1 with 32X Sonic and stock Sonic, each recording its replay |
| `levelselect-house`, `levelselect-emeralds` | after | The Level Select through SRB2’s own menus in three sessions in one home directory, without cheats. A new game in slot 3 skips to Techno Hill 3 and clears it without emeralds. The 32X cards and SRB2’s credits are skipped to the evaluation, which unlocks the Level Select. Then a walk presses Enter twice in each column of a row, moving right along it and then down and back left, and after each map it starts returns with `exitgame` to the same map. A Greenflower or Techno Hill act that starts ends its row. It must find exactly the pack’s five rows, with Castle Eggman and all six special stages locked, and wrap to the first. `-house` loads the completed slot from SRB2’s own level select, which must still list Greenflower 1, and takes the Act 1 shortcut. `-emeralds` starts a new game in slot 1, takes a token into Special Stage 1, and clears Techno Hill 3 with all six emeralds. The last walk must start Castle Eggman, and after `-emeralds` also Special Stage 1, which leads to Greenflower 1. The other stages stay locked. The game data must be `srb32x.dat` alone |

#### Save slots

Only SRB2’s menus can pick a save slot, so the `savedata` case types menu keys into the unmodified engine. It uses the runner’s [preload library](#speed-parallel-sessions-and-seeds). Once the title screen is up, the test script writes key names to `luafiles/keys.txt` with `io.openlocal`. The library types them through the engine’s own `SDL_PushEvent`, so they reach the menus like a real keyboard, even with the dummy video driver. The engine must expose `SDL_PushEvent`, as the SRB2 2.2.15 macOS app does. Neither session uses cheats or `+map`. Cheats stop SRB2 from saving, and `+map` starts a game without a save slot.

The first session starts a new game in slot 3 as 32X Sonic, collects the Greenflower 1 token, exits, clears the special stage, and quits in Act 2. The second session loads slot 3 in the same home directory, checks that Act 2 resumes with the saved lives, score, and emerald, then clears it and quits in Act 3. After each session the runner decodes `srb32x3.ssg` and checks the next act, emeralds, lives, score, character, and the `srb32x` save name. It also checks that the home directory holds only that save and `srb32x.dat`, with no `gamedata.dat`. A pack without `SaveGame` in its level headers, or with a missing or different `GameData` name, fails the case.

### World checks

These cases load after the packs and compare map and object behavior with a simulation of the cartridge code.

| Case | What it checks |
| --- | --- |
| `belts` | Techno Hill conveyors carry Sonic at the cartridge speed of twice the line’s length per cartridge tick, carry nothing else, leave no momentum behind, and stop carrying in the air. An object stepped through `smooth.lua` alongside him must be back at its game position whenever the belt moves him |
| `deton` | With sound enabled, a Deton spawned after level start and held 128, 64, and 160 units from the player on the three axes beeps every fourth cartridge tick. |
| `foes` | Cartridge rules on cartridge ticks, including glancing and side hits on a charging Facestabber, with sound effects enabled for the turret’s power-up sound. Greenflower 1: a Crawla 2,600 units away along an axis, in plain view, stays asleep, and [wakes](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_sight.c#L392-L398) at 1,024; a Crawla dropped from 256 units up is on the floor after its first step. Techno Hill 2: the turret’s first shot 0 to 91 ticks in, a 15-shot first burst and a 14-shot second one 8 ticks apart, 98 ticks between them, and the power-up sound only before the second; no Buzz Bomber slides along walls; a Deton below a ledge explodes once, with nine cartridge blasts and no SRB2 missile explosion, when the ledge stops it. Castle Eggman 1: an archer’s first arrow 285 ticks after it sees Sonic; a Facestabber can be hit on the tick it aims but not during its hurl. Greenflower 3: the Eggmobile has a target at once; its pain dash moves 16 times at 48 units, leaving 15 opaque afterimages of 11 ticks and no SRB2 ghosts. Techno Hill 3: Egg Slimer’s orbit reverses on its 256th tick and on the first orbit tick after a hit. Both bosses flee by climbing exactly half a unit a tick for 60 ticks in place, fly at 24 units a tick, and stop for good within 32 units of the fly point |
| `glass` | Blocking two-sided lines stop missiles, as a [blocking line stops every move on the cartridge](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L211-L212). Techno Hill 2: Sonic hovers 96 units up behind the glass pane nearest the turret, line 80, so its shots clear the floor. Every shot of the first burst must explode on the turret’s side within one move of the glass. Then a laser in Techno Hill 2 and an arrow in Castle Eggman 1, fired at 20 units a tic from 48 units in front of each side of every blocking line with room to pass, must stop without crossing it |
| `fences` | Line flag 512 as on the cartridge, where it makes a front middle texture solid only in [`P_TryMove`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_move.c#L244-L291). Greenflower 1, Techno Hill 2, and Castle Eggman 1: SRB2’s `ML_MIDSOLID` only on two-sided lines without a special, and no colormap-only water. Across every such line with a middle texture and room to pass, a turret laser and a Buzz Bomber moved by `P_TryMove` from beside one side to beside the other must cross at every height where both ends are clear. A Crawla must stop at some height at Greenflower 1 lines 19, 28, 64, and 92, Techno Hill 2 lines 86, 91, 413, and 452, and Castle Eggman 1 lines 324, 1878, and 1912. Techno Hill 2: lasers fired at 20 units a tic at its four glass lines must reach the far side, and a Crawla walking onto the ledge edge at line 2033 must step up onto the 16 units of transparent texture 0 there |
| `drop` | The Techno Hill 2 turret block from its trigger: on every tic its floor stands where the cartridge schedule from `p_floor.c` puts it, its ceiling stays 128 units above, and both move. It must arrive at 1248 on the 30th cartridge tick, when the turret blows up and not before |
| `movers` | A Techno Hill 2 crusher, two moving floors, and a moving FOF step for step against `p_floor.c` and `p_ceilng.c`, including their easing and delays. Between cartridge ticks each plane must stand on the line between the surrounding cartridge heights and move on every SRB2 tic, and each sector must carry its idle interpolation thinker. Sonic stands in the crusher, on the FOF, and on a floor under a lowered ceiling. He must die on the first step that leaves him less than 48 units while the plane keeps its schedule. |
| `scrollers` | Three scrolling walls each in Techno Hill 3 and Castle Eggman 1 against `p_spec.c` T_ScrollTex: the 12-bit cartridge offsets on cartridge ticks, the part of the next step shown on the SRB2 tics between them, and a move on every tic |
| `lightning` | Castle Eggman 1 strikes: the cartridge light steps of every sky sector and the SRB2 level each one shows, the close and distant sky flash sequences, and the return to the normal sky |
| `physics` | Objects the cartridge moves itself. In the Greenflower pool: small and extra-large bubbles rising and drifting tick by tick, a bubble leaving at the surface, eight medium bubbles splitting into signed small ones, and the spawner’s 14-tick rhythm. In Greenflower Act 3: the Eggmobile’s two wreck pods for 30 ticks. In Techno Hill Act 3: Egg Slimer’s pinch phase from the pain tick through the stop, the first spray, every bounce branch and step, eight goops per fall, the goop flight and landing, removal on touch, refused during the pain hop and in the last tic of the [23-tick lockout](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L56-L62) after it and accepted in the first tic past it, timed so that the lockout lasts 27 tics, no tank wreckage, and no goop after his defeat. In Castle Eggman Act 1: a shattered guard shield’s flight and 15-tick lifetime, counting the tick of the shatter. Each of these objects and Egg Slimer must be drawn on the line between its cartridge positions, and on the tic without a cartridge tick at its game position |

### Switching renderers

Use a fresh home directory with Software selected and an OpenGL-capable video driver. Leave out `-software` and `-opengl` because those flags lock the renderer for the session. The dummy video driver used by the automated suite cannot switch to OpenGL.

#### Title screen and Video Options

Start with `srb2 -file tests/renderers.lua build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3`. From the title screen, open **Options → Video Options** and change **Renderer** in both directions with the arrow keys. Repeat with F10 while the menu is open, then again on the title screen. Each change should produce a `32X menu` or `32X title` log entry with the old and new modes and the gap between HUD draws. Compare the first OpenGL switch and subsequent switches separately. Repeat without the pack for a baseline, and with OpenGL saved as the starting mode to check the reverse order.

#### Techno Hill

```sh
srb2 -file tests/renderers.lua build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 +con_hudtime 0 +cheats on +skin sonic +map MAPX4 +wait 95 +renderer OpenGL +wait 275 +renderer Software +wait 40 +renderer OpenGL +wait 40 +renderer Software +wait 75 +quit
```

Look for five numbered `32X renderer` messages alternating between Software and OpenGL, a `32X sweep` line with sky changes, and no `32X FAIL` messages. The test times consecutive HUD draws. It reports the switch separately from gaps of at least 80 ms during a climb and descent through 32 Techno Hill sky positions. Timings depend on the machine. For a base game comparison, omit the pack and use MAP02. The camera stays still in that run.

### OpenGL sky colors

For the OpenGL test, use ordinary Sonic in chase view and a disposable home directory. The test fixes the camera and logs the renderer settings. Compare screenshots before and after toggling palette rendering. The gradients should stay smooth and the clouds and scenery should stay in place. With a `--no-palette-sky` build, the middle screenshot should instead show the dithered fallback. Repeat with MAPX5 for the second act.

```sh
srb2 -opengl -file tests/sky_colors.lua build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 +cheats on +skin sonic +showhud Off +con_hudtime 0 +gr_shaders On +gr_skydome On +gr_filtermode Nearest +gr_paletterendering Off +map MAPX4 +wait 205 +screenshot +wait 8 +gr_paletterendering On +wait 35 +screenshot +wait 8 +gr_paletterendering Off +wait 35 +screenshot +wait 8 +quit
```

For a palette compatibility check, load `tests/palette_sky.lua` after the level pack. It captures a vanilla sky, both Techno Hill skies, and two flashes over the same view. Run with each palette depth (16 and 24) and compare with a `--no-palette-sky` build. The vanilla sky, flashes, opaque color grid, and walls should match exactly. The translucent grid below the opaque one should contain only colors from the opaque grid, even over a high-color sky.

```sh
srb2 -opengl -file build/SL_SRB32X.pk3 tests/palette_sky.lua +cheats on +showhud 1 +con_hudtime 0 +gr_shaders On +gr_skydome On +gr_filtermode Nearest +gr_paletterendering On +gr_palettedepth 24 +map MAPX4
```

### Gameplay, graphics, and audio

```sh
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/movement.lua +cheats on +skin sonic32x +map MAPX1 +wait 315 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/curl.lua +cheats on +skin sonic32x +map MAPX1 +wait 235 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/castle.lua +cheats on +skin sonic32x +map MAPX7 +wait 144 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/steam.lua +cheats on +skin sonic32x +map MAPX4 +wait 220 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/sounds.lua +cheats on +skin sonic +map MAPX1 +wait 30 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/sounds.lua +cheats on +skin sonic32x +map MAPX1 +wait 30 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/objects.lua +cheats on +skin sonic32x +map MAPX1 +wait 125 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/sign.lua +cheats on +skin sonic32x +map MAPX1 +wait 88 +map MAPX2 +wait 88 +map MAPX4 +wait 88 +map MAPX5 +wait 88 +map MAPX7 +wait 88 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/lifts.lua +cheats on +skin sonic32x +map MAPX2 +wait 475 +map MAPX4 +wait 475 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/greenflower.lua +cheats on +skin sonic32x +map MAPX1 +wait 195 +map MAPX2 +wait 195 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/secrets.lua +cheats on +skin sonic32x +map MAPX1 +wait 30 +map MAPX2 +wait 52 +map MAPXC +wait 12 +map MAPX1 +wait 235 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/graphics.lua +cheats on +skin sonic32x +map MAPX1 +wait 24 +map MAPX2 +wait 24 +map MAPX3 +wait 24 +map MAPX4 +wait 24 +map MAPX5 +wait 24 +map MAPX6 +wait 24 +map MAPX7 +wait 24 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/graphics.lua +cheats on +skin sonic32x +map MAPY0 +wait 24 +map MAPY1 +wait 24 +map MAPY2 +wait 24 +map MAPY3 +wait 24 +map MAPY4 +wait 24 +map MAPY5 +wait 24 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/geometry.lua +cheats on +skin sonic32x +map MAPX1 +wait 155 +map MAPX2 +wait 155 +map MAPX4 +wait 155 +map MAPX5 +wait 155 +map MAPX7 +wait 155 +map MAPY0 +wait 155 +map MAPY5 +wait 155 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/thumbnails.lua +cheats on +skin sonic32x +map MAPX1 +wait 35 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/music.lua +cheats on +skin sonic32x +map MAPX2 +wait 260 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/jingles.lua +cheats on +skin sonic32x +map MAPX1 +wait 300 +map MAPXC +wait 15 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/sstimeout.lua +cheats on +skin sonic32x +map MAPY0 +wait 60 +map MAPY5 +wait 60 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/bosses.lua +cheats on +skin sonic32x +map MAPX3 +wait 595 +map MAPX6 +wait 595 +quit
srb2 -file build/SL_SRB32X.pk3 build/CL_SRB32X-Sonic.pk3 tests/enemies.lua +cheats on +skin sonic32x +map MAPX1 +wait 100 +map MAPX2 +wait 100 +map MAPX3 +wait 100 +map MAPX4 +wait 100 +map MAPX5 +wait 100 +map MAPX6 +wait 100 +map MAPX7 +wait 100 +quit
```

Leave the controls untouched. Look for zero failures in each log and check for `32X FAIL` and Lua warnings. These scripts only change the running session and stay outside the pack.

| Test | What to check |
| --- | --- |
| Movement and curl | Jumps, a 150-unit ledge, chained attacks, and springs |
| Poses | 400 samples across standing, foot taps, charging, rolling, jumping, walking, and running, each already set in ThinkFrame, when SRB2 writes Record Attack ghosts |
| Title | Opening ring, both palette ramps, 64 logo colors, all hand and tail frames, fist movement, and blinks with skipped draws |
| Title music | A live title entry checks that the song waits through the wipe and reaches the drum hit on time. The title test also simulates delayed, missing, and stale playback positions. |
| Demos | All 3,150 playback ticks, including player position, direction, pose, visibility, camera heading, and each return to the title. Every robot stays on its recorded path. Each destroyed robot and collected ring or sphere must match a recorded one by tic and position, with the recorded kills, rings, spheres, and score per demo. No skid dust or splashes appear |
| Animated | Frame order, duration, and mirroring through the longest flower cycle, monitor flicker, torches, and pickups |
| Actor cycles | Enemy timing and movement measured on cartridge ticks, from the game positions that `smooth.lua` keeps in `x32shown` while it draws an actor elsewhere. Each actor must be drawn on the line between its cartridge positions, and a Buzz Bomber further along on the tic after each full flight step. Covers Crawla and Spring Shell walk periods and steps, including `P_Move`’s 47000 diagonal, and Buzz aim and speed. Also covers fish jumps, the Egg Guard’s walk, anger, and run, the Facestabber’s rev, hurl, brake, and pain with its jet’s position and visibility, and the Robohood’s retreat, windup, and recovery. It also follows the selected archer’s shot through impact, the turret’s 15-shot first burst and destruction, and Flicky releases from nine enemy types. |
| Spheres | Each stage counts as SRB2’s special stage, all six timers on dry ground, at the surface, and underwater, the last sphere and jingle, and surplus tokens after emerald six |
| Special-stage time-up (`sstimeout`) | Enable sound and music. In Special Stages 1 and 6, the stage music carries on past 10 seconds left although SRB2 asks for the drowning song, and running the timer out ends the stage on SRB2’s tic with the cartridge’s time-up sound instead of SRB2’s |
| Castle Eggman | Chain piece counts, grabs, and releases in two different planes |
| Steam | Vent period, every frame of the 29-tick steam cycle, and the 410-unit launch in Techno Hill, then SRB2’s launch speed at half size and in 2D |
| Sounds | Enable sound effects. Check seven character slots, then sink into real water (the Greenflower pool, or the first deep water on SRB2’s own Greenflower 1 in `sounds-vanilla`) and let SRB2’s air countdown ring the 25-second warning and the first number. 32X Sonic must get the cartridge’s warning and countdown sounds and the other characters SRB2’s. |
| Objects | Shield cycles frame by frame from the first frame, Force strength and stop, Force waiting for its first frame before the one-hit frames, Elemental slam, monitor rewards and their 4-unit rise per cartridge tick drawn part of the way on each tic, ring pickup, sparkles, springs, and starposts |
| Sign | The real exit sectors on all five signpost maps, every pose of the 150-unit arc, the final face, and resets inside and outside the exit sector. `sign-stock` checks Sonic’s and Tails’s portraits, contrasting panels, and alignment throughout the spin, including a replacement portrait state for Tails. `sign-missing` checks the cartridge face with a test skin that has no sign art. |
| Lifts | Check all six lifts in Greenflower Act 2 and Techno Hill Act 1, the rider position and the fixed ceilings, and that no lift rests for a single tic between moves. In Greenflower 2, check that the picnic lift hides and reveals all five rings and the rider on the other lift collects all five. Techno Hill’s lifts travel farther on the first trip. 32X Sonic’s jump off the rising Greenflower 2 lift rises 150 units above the takeoff, without the lift’s speed. |
| Greenflower | Breakable wall, scenery, underwater token ledge, lake, and all three diagonal springs with directional input held |
| Secrets | All three walls and the Act 1 gate before and after credits. Expect `32X secrets failures = 0` on arrival in Castle Eggman with no token detour. |
| Graphics | Placed sprites and duplicate tree branches and banners |
| Geometry | Diagonal springs face their map angle, water ripples only on wavy flats, the 3D floor walls the cartridge shows, the red texture-0 wall at Techno Hill 1 line 4008, and Sonic standing on Special Stage 6’s first stepping stone for 145 tics |
| Provenance | Runner only. On every converted map, each wall, flat, 3D floor side and plane, and the sky resolves to a pack name that `srb2.pk3` does not define. Every frame any object shows during the first 60 tics comes from the pack. Each sidedef keeps the wall texture its map names except where a closed sky window masks the whole side. A Lua executor line must lie on a textured wall, as SRB2 erases its own sidedef’s textures. |
| Thumbnails | All 13 level-select pictures at 160×100, which needs a pack built with `--engine`, and the added title glyphs in place of SRB2’s own |
| Music | Enable digital music and the 1-up jingle. The test seeks near the end of GFZ2 and checks looping, that the 1-up jingle holds for 4 seconds, and that the level song then resumes where it would have reached without the jingle, SRB2’s behavior that the pack keeps on purpose, instead of starting over as on the cartridge. |
| Jingles | Enable digital music. In Greenflower 1, the level song, real invincibility and speed shoes monitors with their songs, the level song after each power ends, and the game-over song after the last life. The credits map plays the credits song. |
| Bosses | Enable sound effects. Check the boss song and that the post-boss song replaces it on the tic the boss is beaten, without SRB2’s fade. Check all three center beams, eight hits on Egg Slimer, goop, pogo jumps, and both capsule pops and exits. Check all 16 Flickies and their paired explosions in each arena, including the release timing, visibility, and movement. The bosses, the Egg Mobile’s flames, and the Flickies must be drawn on the line between their cartridge positions and catch up on each tic without a cartridge tick, and the exhaust must be drawn with its boss’s offset. |
| Enemies | Two census lines per map, counts, sprites, and guard shields. Every enemy keeps its game position and frame on SRB2’s skipped tics and is drawn exactly there. On the other tics it must be drawn on the line between its last two cartridge positions. The selected walkers move, Egg Slimer’s orbit advances 3° per cartridge tick, and it is drawn 30/35 of that further along on every tic, the skipped one included. |
