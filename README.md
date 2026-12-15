<img src="assets/icon.svg" width="64" height="64" alt="">

# SRB32X in SRB2

Convert a local copy of the **SRB32X v0.2a demo** into one SRB2 2.2 add-on. The converter reads the ROM directly, including the otherwise disconnected Castle Eggman map. It needs no map editor, external node builder, or network connection.

## Play

Load `build/SCL_SRB32X.pk3` through **Addons** in SRB2 2.2.15. Start a new single-player game and select **32X Sonic**. Hold Spin while stopped to charge, release it to launch, or press Spin while moving to roll. Jump again near an enemy, monitor, or spring to home in. A missed lock leaves the air move available.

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

The demo stops after Techno Hill Act 3. This pack continues to Castle Eggman Act 1 and returns to the title after that act. Pick up tokens in the campaign to enter special stages. Each uses its own sphere quota and time limit from the ROM. After the sixth emerald, extra tokens are discarded to avoid a missing seventh map.

To jump directly to a map while testing, enable cheats in a disposable session and enter e.g. `map MAPX7` or `map MAPY0` in the console. Cheats disable saving for that session.

## Rebuild

Use Python 3.10+ with `ffmpeg` on your PATH. Run from the repository root. No pip packages are required.

```sh
python3 -m srb32x --inspect SRB32X_v0.2a.zip
python3 -m srb32x SRB32X_v0.2a.zip
```

The input can also be a raw `.32x` or `.bin` image or the original big-endian WAD. Use `-o path/to/pack.pk3` to choose the output. An existing output file will be replaced. Inspection only reads the directory and map metadata. Conversion requires the complete v0.2a layout. ROMs and generated add-ons stay out of Git.

Every build packages the movement code from `srb32x/player.lua`, the character settings from `srb32x/S_SKIN`, and the enemy routines from `srb32x/enemies.lua`. Edit those source files and rebuild to change the pack.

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
* The pack uses the cartridge palette, wall and floor art, split sprite patches, title artwork, HUD graphics, and seven campaign thumbnails. It doubles low-resolution texels with nearest-neighbor sampling. Skies flatten the Genesis layers into a single panorama. Hardware gradients, parallax, and some effects and scenery differ.
* **32X Sonic** uses the ROM's PLAY frames and the cartridge's 30 Hz movement rules sampled at SRB2's 35 Hz. A held jump reaches 150 map units in 0.8 seconds. Tapping for one tick reaches 48 units. The player code also handles underwater jumps, falls from ledges, acceleration, steering, rolling drag, homing speed and spindash charging.
* SRB2 handles camera controls, ordinary homing target selection, vertical and diagonal springs, and moving platforms. These can affect jump distance and timing. The cartridge's separate gas-pedal control isn't mapped. The internal skin ID remains `sonic32x`.
* The converter expands all 16 songs, decodes the external ADPCM drum bank via FFmpeg, and mixes the drum cues into standard mono VGM DAC data. Stereo placement and mixing differ from hardware. The pack also carries 69 sound effects.
* Unknown linedef specials are disabled and printed per map. In v0.2a these include 252 and 254, plus several Techno Hill Act 2 effects (1, 20, 22, 32, 34, 158, 226, 227). Some moving geometry and triggers may differ. The turret block has a dedicated Lua executor. Full campaign completion and multiplayer have not been verified.

## Tests

```sh
python3 -m unittest -v
SRB32X_INPUT=/path/to/SRB32X_v0.2a.zip python3 -m unittest -v
```

The first command runs synthetic codec, geometry, and PK3 ordering tests. The second also builds the real archive and checks map coverage, start flags, BSP counts, visibility table sizes, exits, music, and sphere availability.

Run each gameplay test in a fresh SRB2 2.2.15 single-player session. Use absolute file paths if starting outside the project directory.

```sh
srb2 -file build/SCL_SRB32X.pk3 tests/movement.lua +cheats on +skin sonic32x +map MAPX1 +wait 315 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/curl.lua +cheats on +skin sonic32x +map MAPX1 +wait 155 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/chain.lua +cheats on +skin sonic32x +map MAPX1 +wait 95 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/bosses.lua +cheats on +skin sonic32x +map MAPX3 +wait 365 +map MAPX6 +wait 365 +quit
srb2 -file build/SCL_SRB32X.pk3 tests/enemies.lua +cheats on +skin sonic32x +map MAPX1 +wait 100 +map MAPX2 +wait 100 +map MAPX3 +wait 100 +map MAPX4 +wait 100 +map MAPX5 +wait 100 +map MAPX6 +wait 100 +map MAPX7 +wait 100 +quit
```

Leave the controls untouched. The first three tests exercise jumps, a 150-unit ledge, chained attacks, springs, both sizes of grab chain and low clearance. Look for zero failures in each log. The boss test checks all three center beams, goop production and the transition to pogo jumps. The enemy test prints two census lines per map and checks counts, sprites, update rates, guard shields and Egg Slimer's orbit. Check for `32X FAIL` and Lua warnings. These scripts only change the running session and stay outside the pack.

## Format references and credits

The [SRB32X team](https://www.ssntails.srb2.org/srb32x/) created the original 32X adaptation. All game content comes from the supplied archive. This is an unofficial converter.

The enemy implementation follows the [cartridge actor and animation definitions](https://github.com/SSNTails/d32xr/blob/master/info.c), [enemy routines](https://github.com/SSNTails/d32xr/blob/master/p_enemy.c) and [contact rules](https://github.com/SSNTails/d32xr/blob/master/p_inter.c).

The technical references include the [32X map record definitions](https://github.com/SSNTails/d32xr/blob/master/doomdata.h), [32X level loader](https://github.com/SSNTails/d32xr/blob/master/p_setup.c), [player behavior](https://github.com/SSNTails/d32xr/blob/master/p_user.c), [WAD appender](https://github.com/dgrove727/srb32x-wad-appender), and SRB2's [PK3](https://www.wiki.srb2.org/wiki/PK3) and [level header](https://www.wiki.srb2.org/wiki/Level_header) documentation.
