<img src="assets/icon.svg" width="64" height="64" alt="">

# SRB32X in SRB2

Convert a local copy of the **SRB32X v0.2a demo** into one SRB2 2.2 add-on. The converter reads the ROM directly, including the hidden Castle Eggman map. It needs no map editor, external node builder, or network connection.

See the [feature list](FEATURES.md) for the ported gameplay, maps, art and sound, [intentional changes](FEATURES.md#intentional-changes), [omissions](FEATURES.md#intentional-omissions) and [known gaps](FEATURES.md#known-gaps-and-verification).

## Play

Load `build/SCL_SRB32X.pk3` through **Addons** in SRB2 2.2.15. The default pack uses Vorbis music for compatibility across Windows, macOS and Linux.

Start a new single-player game and select **32X Sonic**. Hold Spin while stopped to charge, release it to launch, or press Spin while moving to roll. Jump again near an enemy, monitor, or spring to home in. A missed lock leaves the air move available.

Hold **Custom 1** to use 32X Sonic’s gas pedal. Turn the camera to steer in Automatic mode, or mix in directional input for tighter turns. While rolling, the pedal lets you coast without adding speed. You can bind **Custom 1** to any key or button in SRB2’s controls.

Choose **Automatic** in SRB2’s play style settings to use the cartridge chase camera with **32X Sonic**. Movement follows the camera heading. The camera eases behind Sonic when he stops, looks toward bosses and pulls back on swinging chains. **Manual** keeps SRB2’s normal camera. Other characters keep their own movement and camera controls in both modes. The pack never changes saved camera preferences.

Bounce off the top of a Spring Shell in Techno Hill and Sonic rises upright, then curls automatically as he starts falling. Press Jump to home in again. Destroying a homing target keeps him curled for the next attack. Horizontal springs roll him immediately. Ordinary vertical springs leave him upright.

In Castle Eggman, fall onto a swinging chain or home in on its grab end. Sonic curls while attached. Press Jump to let go and stay curled for another attack. He also rolls automatically when the available space fits his 31-unit rolling height but is too low for his 48-unit standing height.

The pack sets its own campaign start, special-stage range, title screen, and save data (`srb32x.dat`). Some graphics, sounds, and music replace shared SRB2 resources for the session. Load it on its own and restart SRB2 to return to the regular game.

| Cartridge | SRB2 | Destination |
| --- | --- | --- |
| MAP01–03 | MAPX1–X3 | Greenflower Acts 1–3 |
| MAP04–06 | MAPX4–X6 | Techno Hill Acts 1–3 |
| MAP10 | MAPX7 | Castle Eggman Act 1, the Forest Fortress variant |
| MAP60–65 | MAPY0–Y5 | Six timed blue-sphere special stages |
| MAP30 | MAPXT | Title backdrop |
| Staff cards | MAPXC | Hidden credits sequence |

The demo requires all six emeralds to continue from Techno Hill Act 3 into Castle Eggman Act 1. This pack always includes Castle Eggman, then plays the eight 32X credits cards. The last card flashes the emeralds you earned and dims the others. Collect all six for “GOT THEM ALL”. Afterward SRB2 runs its own credits, using the installed game’s list and music. The Extras menu still opens the regular SRB2 credits directly. Pick up tokens in the campaign to enter special stages. Each uses its own sphere quota and time limit from the ROM. After the sixth emerald, extra tokens are discarded to avoid a missing seventh map.

Both [Greenflower secrets](FEATURES.md#greenflower-secrets) work. Revisit Act 1 after the credits for the Castle Eggman shortcut. The hidden message in Act 2 is available from the start.

To jump directly to a map while testing, enable cheats in a disposable session and enter e.g. `map MAPX7` or `map MAPY0` in the console. Cheats disable saving for that session.

## Rebuild

Use Python 3.10+, FFmpeg with `libvorbis` and [Game Music Emu](https://github.com/libgme/game-music-emu) with VGM support. No pip packages are required. Run from the repository root.

The converter checks `SRB32X_GME`, then the system library path, then `build/libgme.dylib`, `build/libgme.so` or `build/gme.dll`. Use a shared library built for the architecture of your Python interpreter. Only rebuilding the music needs these dependencies. Playing the add-on only requires SRB2.

```sh
python3 -m srb32x --inspect SRB32X_v0.2a.zip
python3 -m srb32x SRB32X_v0.2a.zip
```

For a smaller pack, you can opt into Opus music if your copy of SRB2 supports it. This also requires FFmpeg’s `libopus` encoder. Use the default Vorbis pack for Windows or mixed-platform groups.

```sh
python3 -m srb32x SRB32X_v0.2a.zip --music-codec opus -o build/SCL_SRB32X-Opus.pk3
```

The input can also be a raw `.32x` or `.bin` image or the original big-endian WAD. Use `-o path/to/pack.pk3` to choose the output. An existing output file will be replaced. Inspection only reads the directory and map metadata. Conversion requires the complete v0.2a layout. ROMs and generated add-ons stay out of Git.

Every build packages the movement code from `srb32x/player.lua`, the Automatic camera from `srb32x/camera.lua`, the character settings from `srb32x/S_SKIN`, the Castle Eggman chain paths and hooks from `srb32x/geometry.py` and `srb32x/chains.lua`, the enemy routines from `srb32x/enemies.lua`, and the object and title animation hooks from `srb32x/world.lua`. Edit those source files and rebuild to change the pack.

## Title demos

With rolling demos enabled, leave the title idle for 18 seconds. SRB2 cycles through Greenflower 1, Techno Hill 1 and the second special stage. After the third replay SRB2 runs its normal intro cycle. Each 30-second replay uses the ROM's controller recording. The 32X steers relative to its camera, so even small differences in camera movement change the route.

For attract playback only, the converter supplements those inputs with player and camera tracks captured from v0.2a. The Lua hook corrects positions, angles and animation, and suppresses incidental damage. Objects and pickups still run in SRB2, so the HUD and enemy interactions can differ. These replays cannot serve as a test of playable physics.

The CSV files in `srb32x/routes` contain the source tic, player x/y/z and yaw, view x/y/z, yaw and pitch, and player animation state. Angles use 65536 units per turn. The converter checks the IDMO hashes and interpolates the samples at 35 Hz. To regenerate the tracks, compile `tools/capture.c` against the [PicoDrive libretro core](https://github.com/libretro/picodrive/tree/1890c2932234c9d30f4cd3851d02228baae8f09e) with its libretro-common include directory. Run the executable with a raw v0.2a ROM path and an empty output directory. The sampler uses the v0.2a SH-2 memory layout and is optional for normal builds.

## Conversion details

The reader locates the embedded WAD, follows its directory offsets and expands LZEXE streams. Map conversion recombines split records, decodes signed texture offsets, expands the triangular visibility table, restores subsector ranges and computes BSP bounding boxes and seg angles. SRB2 rebuilds the collision grid at load time.

The converter decodes the Castle Eggman chain vectors at build time. Indexed PNGs store only the palette entries each image uses.

Game Music Emu renders FM and PSG while FFmpeg decodes the separate 32X ADPCM bank. The converter mixes them into stereo Ogg Vorbis tracks at 44.1 kHz. It stores the source loop points in samples in both `LOOPPOINT` and `LOOPSTART`. Optional Opus tracks target 112 kb/s and use milliseconds for SRB2’s `LOOPMS` tag and 48 kHz sample offsets for `LOOPSTART`.

SRB2’s **Jingle** setting plays the 1-up music track. **Sound** uses a Vorbis effect with either music codec. In SRB2 2.2.15 playback tests, macOS and Ubuntu 24.04 (SDL_mixer 2.8.0) played Opus music and effects. The [Windows release](https://github.com/STJr/SRB2/releases/tag/SRB2_release_2.2.15) under Wine 11 rejected Opus music and played a silent Opus effect. Vorbis passed both Windows release tests under Wine. Native Windows playback remains unverified.

The converter preserves the 256- and 320-pixel sky scroll widths. For [moving skies](FEATURES.md#graphics-sound-and-presentation), `srb32x/skies.py` stores the art once as shared patches. Each SRB2 `TEXTURES` entry places those patches at the offsets for a range of camera heights. `srb32x/skies.lua` follows the displayed view after camera and demo updates. SRB2 caches the compositions it draws, so visiting many heights uses more texture memory. Split-screen shares the primary view’s sky.

See [enemies and bosses](FEATURES.md#enemies-and-bosses) for examples of 32X enemy behavior and [inactive linedef specials](FEATURES.md#inactive-linedef-specials) for the PC map actions left unused by SRB32X.

## Automatic OpenGL sky colors

The pack includes the sky shader. Techno Hill’s enhanced gradients activate automatically in OpenGL with **Shaders** and **Sky dome** on, **Nearest** filtering, and **Palette rendering** off. The pack leaves your preferences alone. Palette rendering affects the entire game.

The shader recognizes the two Techno Hill skies, including the one reused in Special Stage 2. It reconstructs the gradient from the cartridge’s scanline tables and leaves the clouds and scenery in place. Software, palette rendering, disabled custom shaders and unrecognized or blended textures keep the standard sky. Other add-ons can replace the same sky shader.

## Tests

```sh
python3 -m unittest -v
SRB32X_INPUT=/path/to/SRB32X_v0.2a.zip python3 -m unittest -v
```

The first command runs synthetic codec, geometry, and PK3 ordering tests. The second also builds the real archive and checks map coverage, start flags, BSP counts, visibility table sizes, exits, music, sphere availability, sky alignment, Techno Hill gradient coverage, water isolation and narrow sprite dimensions.

The credits test captures the HUD drawing calls for all 64 combinations, both flash frames, and both values of SRB2’s seventh bit. It prints `32X emerald masks passed` after checking the caption and the position and brightness of each gem. Keep the test harness outside the pack.

```sh
cat tests/credits.lua srb32x/credits.lua > build/testcredits.lua
srb2 -file build/SCL_SRB32X.pk3 build/testcredits.lua +cheats on +map MAPXC +wait 15 +quit
```

Run each gameplay test in a fresh SRB2 2.2.15 single-player session. Use absolute file paths if starting outside the project directory. Use Automatic mode for the Greenflower underwater camera check.

Run the camera check with 32X Sonic in Automatic and Manual modes, then with regular Sonic in Automatic mode. The test prints the map, character, active camera and failure count. It checks orbit, recentering, underwater visibility and the three Techno Hill focus triggers. For stock views it compares camera movement, position and aim to SRB2’s own output.

```sh
srb2 -file build/SCL_SRB32X.pk3 tests/camera.lua +cheats on +skin sonic32x +map MAPX1 +wait 112 +map MAPX2 +wait 112 +map MAPX5 +wait 112 +quit
```

Load the pedal test **before** the pack so it can supply input before the movement code runs. It checks acceleration, steering, reversing, rolling, landing and spring control locks. Repeat with `+skin sonic` to check that Custom 1 leaves ordinary Sonic stationary.

```sh
srb2 -file tests/pedal.lua build/SCL_SRB32X.pk3 +cheats on +skin sonic32x +map MAPX1 +wait 90 +quit
```

Load the sky test before the pack with ordinary Sonic in chase view. It moves the camera across positive and negative height boundaries and checks that only the local sky changes. The archive test checks the independent layer offsets and shared art.

```sh
srb2 -file tests/skies.lua build/SCL_SRB32X.pk3 +cheats on +skin sonic +map MAPX1 +wait 21 +map MAPX4 +wait 21 +map MAPX5 +wait 21 +map MAPX6 +wait 21 +map MAPX7 +wait 21 +quit
srb2 -file tests/skies.lua build/SCL_SRB32X.pk3 +cheats on +skin sonic +map MAPY0 +wait 21 +map MAPY1 +wait 21 +map MAPY2 +wait 21 +map MAPY3 +wait 21 +map MAPY4 +wait 21 +map MAPY5 +wait 21 +quit
```

For the OpenGL test, use ordinary Sonic in chase view and a disposable home directory. The test fixes the camera and logs the renderer settings. Compare screenshots before and after toggling palette rendering. The gradients should switch between smooth and dithered while the clouds and scenery stay in place. Repeat with MAPX5 for the second act.

```sh
srb2 -opengl -file tests/sky_colors.lua build/SCL_SRB32X.pk3 +cheats on +skin sonic +showhud Off +con_hudtime 0 +gr_shaders On +gr_skydome On +gr_filtermode Nearest +gr_paletterendering Off +map MAPX4 +wait 205 +screenshot +wait 8 +gr_paletterendering On +wait 35 +screenshot +wait 8 +gr_paletterendering Off +wait 35 +screenshot +wait 8 +quit
```

The other gameplay checks use these commands.

```sh
srb2 -file build/SCL_SRB32X.pk3 tests/movement.lua +cheats on +skin sonic32x +map MAPX1 +wait 315 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/curl.lua +cheats on +skin sonic32x +map MAPX1 +wait 155 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/chain.lua +cheats on +skin sonic32x +map MAPX1 +wait 95 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/handling.lua +cheats on +skin sonic32x +map MAPX1 +wait 380 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/castle.lua +cheats on +skin sonic32x +map MAPX7 +wait 144 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/steam.lua +cheats on +skin sonic32x +map MAPX4 +wait 125 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/greenflower.lua +cheats on +skin sonic32x +map MAPX1 +wait 195 +map MAPX2 +wait 195 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/secrets.lua +cheats on +skin sonic32x +map MAPX1 +wait 30 +map MAPX2 +wait 52 +map MAPXC +wait 12 +map MAPX1 +wait 235 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/graphics.lua +cheats on +skin sonic32x +map MAPX1 +wait 24 +map MAPX2 +wait 24 +map MAPX3 +wait 24 +map MAPX4 +wait 24 +map MAPX5 +wait 24 +map MAPX6 +wait 24 +map MAPX7 +wait 24 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/graphics.lua +cheats on +skin sonic32x +map MAPY0 +wait 24 +map MAPY1 +wait 24 +map MAPY2 +wait 24 +map MAPY3 +wait 24 +map MAPY4 +wait 24 +map MAPY5 +wait 24 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/music.lua +cheats on +skin sonic32x +map MAPX2 +wait 235 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/bosses.lua +cheats on +skin sonic32x +map MAPX3 +wait 535 +map MAPX6 +wait 535 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/enemies.lua +cheats on +skin sonic32x +map MAPX1 +wait 100 +map MAPX2 +wait 100 +map MAPX3 +wait 100 +map MAPX4 +wait 100 +map MAPX5 +wait 100 +map MAPX6 +wait 100 +map MAPX7 +wait 100 +quit
```

Leave the controls untouched. The first three tests exercise jumps, a 150-unit ledge, chained attacks, springs, both sizes of grab chain and low clearance. The handling test checks acceleration, stopping distance, reversing, turning, rolling and landing against the cartridge movement rules. The Castle Eggman test counts the chain pieces and checks grabs and releases in two different planes. Look for zero failures in each log. The steam test checks the vent period and the 410-unit launch in Techno Hill. The Greenflower tests exercise a breakable wall, scenery, the underwater token ledge, the lake and all three diagonal springs with directional input held. The secrets test touches all three walls, checks the Act 1 gate before and after credits, and prints `32X secrets failures = 0` upon arrival in Castle Eggman with no token detour. The graphics test checks placed sprites and looks for duplicate tree branches and banners. The music test requires digital music and the 1-up jingle enabled. It seeks near the end of GFZ2 and checks both its loop and a late-song jingle resume. The boss test checks all three center beams, goop production, the transition to pogo jumps and both capsule exits. The enemy test prints two census lines per map and checks counts, sprites, update rates, guard shields and Egg Slimer's orbit. Check for `32X FAIL` and Lua warnings. These scripts only change the running session and stay outside the pack.

## Format references and credits

The [SRB32X team](https://www.ssntails.srb2.org/srb32x/) created the original 32X adaptation. All game content comes from the supplied archive. This is an unofficial converter.

The enemy implementation follows the [cartridge actor and animation definitions](https://github.com/SSNTails/d32xr/blob/master/info.c), [enemy routines](https://github.com/SSNTails/d32xr/blob/master/p_enemy.c) and [contact rules](https://github.com/SSNTails/d32xr/blob/master/p_inter.c).

The technical references include the [32X map record definitions](https://github.com/SSNTails/d32xr/blob/master/doomdata.h), [32X level loader](https://github.com/SSNTails/d32xr/blob/master/p_setup.c), [player behavior](https://github.com/SSNTails/d32xr/blob/master/p_user.c), [chase camera](https://github.com/SSNTails/d32xr/blob/master/p_camera.c), [WAD appender](https://github.com/dgrove727/srb32x-wad-appender), and SRB2's [PK3](https://www.wiki.srb2.org/wiki/PK3) and [level header](https://www.wiki.srb2.org/wiki/Level_header) documentation.
