<img src="assets/icon.svg" width="64" height="64" alt="">

# SRB32X in SRB2

Convert a local copy of the **SRB32X v0.2a demo** into one SRB2 2.2 add-on. The converter reads the ROM directly, including the otherwise disconnected Castle Eggman map. It needs no map editor, external node builder, or network connection.

## Play

Load `build/SCL_SRB32X.pk3` through **Addons** in SRB2 2.2.15. Start a new single-player game and select **32X Sonic**. Hold Spin while stopped to charge, release it to launch, or press Spin while moving to roll. Jump again near an enemy, monitor, or spring to home in. A missed lock leaves the air move available.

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

The demo stops after Techno Hill Act 3. This pack continues to Castle Eggman Act 1, then plays the eight 32X credits cards. The last card flashes the emeralds you earned and dims the others. Collect all six for “GOT THEM ALL”. Afterward SRB2 runs its own credits, using the installed game’s list and music. The Extras menu still opens the regular SRB2 credits directly. Pick up tokens in the campaign to enter special stages. Each uses its own sphere quota and time limit from the ROM. After the sixth emerald, extra tokens are discarded to avoid a missing seventh map.

To jump directly to a map while testing, enable cheats in a disposable session and enter e.g. `map MAPX7` or `map MAPY0` in the console. Cheats disable saving for that session.

## Rebuild

Use Python 3.10+, FFmpeg with the libvorbis encoder, and [Game Music Emu](https://github.com/libgme/game-music-emu) with VGM support. No pip packages are required. Run from the repository root.

The converter checks `SRB32X_GME`, then the system library path, then `build/libgme.dylib`, `build/libgme.so` or `build/gme.dll`. Use a shared library built for the architecture of your Python interpreter. Only rebuilding the music needs these dependencies. Playing the add-on only requires SRB2.

```sh
python3 -m srb32x --inspect SRB32X_v0.2a.zip
python3 -m srb32x SRB32X_v0.2a.zip
```

The input can also be a raw `.32x` or `.bin` image or the original big-endian WAD. Use `-o path/to/pack.pk3` to choose the output. An existing output file will be replaced. Inspection only reads the directory and map metadata. Conversion requires the complete v0.2a layout. ROMs and generated add-ons stay out of Git.

Every build packages the movement code from `srb32x/player.lua`, the Automatic camera from `srb32x/camera.lua`, the character settings from `srb32x/S_SKIN`, the Castle Eggman chain paths and hooks from `srb32x/geometry.py` and `srb32x/chains.lua`, the enemy routines from `srb32x/enemies.lua`, and the object and title animation hooks from `srb32x/world.lua`. Edit those source files and rebuild to change the pack.

## Title demos

With rolling demos enabled, leave the title idle for 18 seconds. SRB2 cycles through Greenflower 1, Techno Hill 1 and the second special stage. After the third replay SRB2 runs its normal intro cycle. Each 30-second replay uses the ROM's controller recording. The 32X steers relative to its camera, so even small differences in camera movement change the route.

For attract playback only, the converter supplements those inputs with player and camera tracks captured from v0.2a. The Lua hook corrects positions, angles and animation, and suppresses incidental damage. Objects and pickups still run in SRB2, so the HUD and enemy interactions can differ. These replays cannot serve as a test of playable physics.

The CSV files in `srb32x/routes` contain the source tic, player x/y/z and yaw, view x/y/z, yaw and pitch, and player animation state. Angles use 65536 units per turn. The converter checks the IDMO hashes and interpolates the samples at 35 Hz. To regenerate the tracks, compile `tools/capture.c` against the [PicoDrive libretro core](https://github.com/libretro/picodrive/tree/1890c2932234c9d30f4cd3851d02228baae8f09e) with its libretro-common include directory. Run the executable with a raw v0.2a ROM path and an empty output directory. The sampler uses the v0.2a SH-2 memory layout and is optional for normal builds.

## Enemies

The seven campaign maps use 344 enemy and boss placements. The converter keeps the map IDs and uses private sprite slots for their cartridge animations. For both bosses it aligns the separate vehicle and pilot patches by their world origins before combining each view.

| Map group | Cartridge behavior |
| --- | --- |
| Greenflower | Blue and red Crawlas use three walking frames and different step intervals. The fish jump from the water. The first Eggmobile closes to laser range and fires three successive center beams at three hits remaining. |
| Techno Hill | Gold and red Buzzes pursue at different speeds. Spring Shells walk and launch Sonic. Detons accelerate their warning beeps as they approach. The turret fires in bursts. Egg Slimer circles the axis, sprays goop and switches to pogo attacks. |
| Castle Eggman | Robo-Hoods jump or fire arcing arrows. Castlebot Facestabbers back up and charge. Egg Guards patrol behind shields and chase after losing them. |

The enemy routines run at 30 updates per second. SRB2 still handles world collision, damage, scoring, shield contact, projectile impacts, laser collision and pogo states, and level exits. Contact timing, visual effects, random choices and boss sequences can differ from the 32X build.

## Conversion details and limits

* The reader locates the embedded WAD, follows its directory offsets, and expands LZEXE streams. Map conversion recombines split records, decodes signed texture offsets, expands the triangular visibility table, restores subsector ranges, and computes BSP bounding boxes and seg angles. SRB2 rebuilds the collision grid at load time.
* The pack decodes wall and floor art, split sprite patches, title and level cards, HUD graphics, results labels and seven campaign thumbnails with the cartridge palette. It doubles the horizontal resolution of narrow scenery and effects. The title uses the 20 Hz hand, tail, fist and blink animations and a 64-step scanline cycle inside the 32X logo. SRB2 supplies the menus, the second credit roll and the HUD layout. Some HUD and sprite replacements also appear in other maps while the pack is loaded.
* Each sky combines the cartridge scanline gradient, Genesis tile planes and any 32X bitmap columns. The title has its own horizon. The converter accounts for both 256- and 320-pixel scroll widths. It sets layer offsets at the median outdoor floor height plus the 32X camera offset. SRB2 rotates the result as one panorama, so vertical parallax during play differs. Techno Hill uses ordered dithering on the exposed sky gradient to approximate the extra scanline colors with SRB2's palette.
* The converter finds the neighboring floor or ceiling for each of the 23 breakable lines. Roll into them to open a path. After each boss, jump onto the raised yellow capsule button. Water surfaces are opaque and pools extend to the lowest tagged floor. In Automatic mode, the 32X camera follows a submerged 32X Sonic below the surface where there is clearance. Each underwater colormap targets only the pool control sectors. SRB2's lighting approximates the console's palette shifts.
* The cartridge animation tables drive rings, tokens, flowers, starposts, springs and the single-piece sign. SRB2 still handles pickups, rewards, the sign's movement, and level completion.
* **32X Sonic** uses the ROM's PLAY frames and the cartridge's 30 Hz movement rules sampled at SRB2's 35 Hz. A held jump reaches 150 map units in 0.8 seconds. Tapping for one tick reaches 48 units. Rolls start at five units per cartridge tick, retain momentum on landing and keep moving under low ceilings. The player code also handles underwater jumps, acceleration, steering, rolling drag, homing speed and spindash charging.
* The player code resamples vertical, horizontal and diagonal spring launches and Techno Hill’s 29-tic steam vents, carries the 32X water-exit boost through the rest of the jump and suppresses steering during the brief lockout after diagonal and horizontal launches. SRB2 handles collision, ordinary homing target selection and moving platforms. These can affect jump distance and timing. The cartridge's separate gas-pedal control isn't mapped. The internal skin ID remains `sonic32x`.
* During ordinary 3D play the 32X camera follows 192 units behind Sonic, with the eye 81 units above his feet and the focus 64 units ahead. The camera starts from SRB2’s spawn view and uses SRB2’s collision handling. Techno Hill Act 2’s camera triggers steer toward a marker while keeping Sonic in view. First-person views, 2D sections, spectators and scripted cutaways keep their usual behavior.
* Castle Eggman encodes the rotation axes of its chains as vectors. The converter decodes those vectors once at build time. During play, 56 swinging hazards and eight grab points follow their original paths. Jumping off a grab point carries its momentum into the jump.
* The converter renders all 16 tracks to 44.1 kHz stereo Ogg Vorbis. Game Music Emu renders FM and PSG while FFmpeg decodes the separate 32X ADPCM bank. Loop positions come from VGM wait commands. Ordinary audio seeks let SRB2 resume after jingles without simulating a long stretch of VGM playback. Mixing and chip emulation may differ from hardware. The 69 source effects are converted to PCM. The pack stores a second copy only where SRB2 needs a sound under two names. Indexed PNGs store only the palette entries each image uses.
* Unknown linedef specials are disabled and printed per map. In v0.2a these include 252, plus several Techno Hill Act 2 effects (1, 20, 22, 32, 34, 158, 226, 227). Some moving geometry and triggers may differ. The turret block has a dedicated Lua executor. Full campaign completion and multiplayer have not been verified.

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

Run the camera check with 32X Sonic in Automatic and Manual modes, then with regular Sonic in Automatic mode. The test prints the map, skin, active camera and failure count. It checks orbit, recentering, underwater visibility and the three Techno Hill focus triggers. For stock views it compares camera movement, position and aim to SRB2’s own output.

```sh
srb2 -file build/SCL_SRB32X.pk3 tests/camera.lua +cheats on +skin sonic32x +map MAPX1 +wait 112 +map MAPX2 +wait 112 +map MAPX5 +wait 112 +quit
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
srb2 -file build/SCL_SRB32X.pk3 tests/graphics.lua +cheats on +skin sonic32x +map MAPX1 +wait 24 +map MAPX2 +wait 24 +map MAPX3 +wait 24 +map MAPX4 +wait 24 +map MAPX5 +wait 24 +map MAPX6 +wait 24 +map MAPX7 +wait 24 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/graphics.lua +cheats on +skin sonic32x +map MAPY0 +wait 24 +map MAPY1 +wait 24 +map MAPY2 +wait 24 +map MAPY3 +wait 24 +map MAPY4 +wait 24 +map MAPY5 +wait 24 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/music.lua +cheats on +skin sonic32x +map MAPX2 +wait 235 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/bosses.lua +cheats on +skin sonic32x +map MAPX3 +wait 535 +map MAPX6 +wait 535 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/enemies.lua +cheats on +skin sonic32x +map MAPX1 +wait 100 +map MAPX2 +wait 100 +map MAPX3 +wait 100 +map MAPX4 +wait 100 +map MAPX5 +wait 100 +map MAPX6 +wait 100 +map MAPX7 +wait 100 +quit
```

Leave the controls untouched. The first three tests exercise jumps, a 150-unit ledge, chained attacks, springs, both sizes of grab chain and low clearance. The handling test checks acceleration, stopping distance, reversing, turning, rolling and landing against the cartridge movement rules. The Castle Eggman test counts the chain pieces and checks grabs and releases in two different planes. Look for zero failures in each log. The steam test checks the vent period and the 410-unit launch in Techno Hill. The Greenflower tests exercise a breakable wall, scenery, the underwater token ledge, the lake and all three diagonal springs with directional input held. The graphics test checks placed sprites and looks for duplicate tree branches and banners. The music test requires digital music and the 1-up jingle enabled. It seeks near the end of GFZ2 and checks both its loop and a late-song jingle resume. The boss test checks all three center beams, goop production, the transition to pogo jumps and both capsule exits. The enemy test prints two census lines per map and checks counts, sprites, update rates, guard shields and Egg Slimer's orbit. Check for `32X FAIL` and Lua warnings. These scripts only change the running session and stay outside the pack.

## Format references and credits

The [SRB32X team](https://www.ssntails.srb2.org/srb32x/) created the original 32X adaptation. All game content comes from the supplied archive. This is an unofficial converter.

The enemy implementation follows the [cartridge actor and animation definitions](https://github.com/SSNTails/d32xr/blob/master/info.c), [enemy routines](https://github.com/SSNTails/d32xr/blob/master/p_enemy.c) and [contact rules](https://github.com/SSNTails/d32xr/blob/master/p_inter.c).

The technical references include the [32X map record definitions](https://github.com/SSNTails/d32xr/blob/master/doomdata.h), [32X level loader](https://github.com/SSNTails/d32xr/blob/master/p_setup.c), [player behavior](https://github.com/SSNTails/d32xr/blob/master/p_user.c), [chase camera](https://github.com/SSNTails/d32xr/blob/master/p_camera.c), [WAD appender](https://github.com/dgrove727/srb32x-wad-appender), and SRB2's [PK3](https://www.wiki.srb2.org/wiki/PK3) and [level header](https://www.wiki.srb2.org/wiki/Level_header) documentation.
