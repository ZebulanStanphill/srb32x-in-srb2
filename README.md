<img src="assets/icon.svg" width="64" height="64" alt="">

# SRB32X in SRB2

Convert a local copy of the **SRB32X v0.2a demo** into a campaign and a playable 32X Sonic for SRB2 2.2. Each comes in its own add-on, so you can also play as 32X Sonic on other maps. An optional third add-on gives SRB2’s characters the 32X Elemental Shield stomp. The converter reads the ROM directly, including the hidden Castle Eggman map. It needs no map editor, external node builder, or network connection.

See the [feature list](FEATURES.md) for the ported gameplay, maps, art and sound, [intentional changes](FEATURES.md#intentional-changes), [omissions](FEATURES.md#intentional-omissions) and [known gaps](FEATURES.md#known-gaps-and-verification).

## Play

Load `build/SL_SRB32X.pk3` and `build/CL_SRB32X-Sonic.pk3` through **Addons** in SRB2 2.2.15, in either order. The default level pack uses Vorbis music for compatibility across Windows, macOS and Linux.

| Pack | Contents |
| --- | --- |
| `SL_SRB32X.pk3` | The converted maps, textures, enemies, music, title screen, title demos, credits and Greenflower secrets |
| `CL_SRB32X-Sonic.pk3` | 32X Sonic: his sprites, sounds, physics, abilities, camera and the way he interacts with rings, springs, monitors, water and enemies |
| `L_SRB32X-Elemental.pk3` | Optional standalone Elemental Shield stomp for characters using SRB2’s shield abilities |

Load the character pack alone to play 32X Sonic in SRB2’s own levels, other add-ons or netgames. Load the level pack alone to play the campaign with SRB2’s characters. See [the core add-ons](FEATURES.md#the-core-add-ons) for what needs both.

To use just the **Elemental Shield stomp**, load `L_SRB32X-Elemental.pk3` by itself. Jump with the shield and press **Spin**. Landing on dry ground stops you and sends out a ring of fire. Hitting an enemy or monitor bounces you back up at full impact speed without releasing fire. Release and press Spin again to stomp during the rebound. Normal rolling still leaves a fire trail. This add-on also works alongside the core packs. 32X Sonic already has the move.

Start a new single-player game and select **32X Sonic**. Hold Spin while stopped to charge, release it to launch, or press Spin while moving to roll. Jump again near an enemy, monitor, or spring to home in. A missed lock leaves the air move available. Press **Spin** just before a homing attack hits to carry more speed through the enemy. This cancels lock-on until you land.

Hold **Custom 1** to use 32X Sonic’s gas pedal. Turn the camera to steer in Automatic mode, or mix in directional input for tighter turns. While rolling, the pedal lets you coast without adding speed. You can bind **Custom 1** to any key or button in SRB2’s controls.

Choose **Automatic** in SRB2’s play style settings to use the cartridge chase camera with **32X Sonic**. Movement follows the camera heading. The camera eases behind Sonic when he stops, looks toward bosses and pulls back on swinging chains. **Manual** keeps SRB2’s normal camera. Other characters keep their own movement and camera controls in both modes. The pack never changes saved camera preferences.

Bounce off the top of a Spring Shell in Techno Hill and Sonic rises upright, then curls automatically as he starts falling. Press Jump to home in again. Destroying a homing target keeps him curled for the next attack. Horizontal springs roll him immediately. Ordinary vertical springs leave him upright.

In Castle Eggman, fall onto a swinging chain or home in on its grab end. Sonic curls while attached. Press Jump to let go and stay curled for another attack. He also rolls automatically when the available space fits his 31-unit rolling height but is too low for his 48-unit standing height.

The level pack sets its own campaign start, special-stage range, title screen, and save data (`srb32x.dat`). SRB2’s own levels keep their own graphics, sounds and music. Only the 1-up **Sound** setting’s effect and the Game Over slide replace SRB2’s everywhere ([Shared resources](FEATURES.md#shared-resources)). The character pack replaces nothing.

Earlier versions of the converter wrote one combined `SCL_SRB32X.pk3`. Delete an old combined pack, or don’t load it with the new ones, because it defines the same skin.

| Cartridge | SRB2 | Destination |
| --- | --- | --- |
| MAP01–03 | MAPX1–X3 | Greenflower Acts 1–3 |
| MAP04–06 | MAPX4–X6 | Techno Hill Acts 1–3 |
| MAP10 | MAPX7 | Castle Eggman Act 1, the Forest Fortress variant |
| MAP60–65 | MAPY0–Y5 | Six timed blue-sphere special stages |
| MAP30 | MAPXT | Title backdrop |
| Staff cards | MAPXC | Hidden credits sequence |

As in the demo, Techno Hill Act 3 continues to Castle Eggman Act 1 only if you hold all six emeralds. Otherwise the 32X credits play after Techno Hill Act 3. They also play after Castle Eggman. The eight original cards keep their cartridge timings of 8 to 12 seconds. An extra page credits the SRB2 port just before the emerald results. The last card flashes the emeralds you earned and dims the others. Collect all six for “GOT THEM ALL”. Afterward SRB2 runs its own credits, using the installed game’s list and music. Press Enter, Space, Escape or Backspace, the left or right mouse button or one of the first three controller buttons to skip them to SRB2’s results screen. The Extras menu still opens the regular SRB2 credits directly. Pick up tokens in the campaign to enter special stages. Each uses its own sphere quota and time limit from the ROM. After the sixth emerald, extra tokens are discarded on every map to avoid a missing seventh stage. Clearing Castle Eggman 1 awards the seventh emerald. Clear Greenflower 3 to unlock Record Attack, which lists the 32X acts. Complete the game to unlock the Level Select in Extras, which lists only the 32X maps. Castle Eggman shows as “???” until you have reached it, and so does each special stage until you have entered it.

Both [Greenflower secrets](FEATURES.md#greenflower-secrets) work. Revisit Act 1 after the credits for the Castle Eggman shortcut. Once you enter Castle Eggman by either route, it opens in Level Select for all save slots. Each playthrough still needs its own six emeralds to go there directly from Techno Hill Act 3. The hidden message in Act 2 is available from the start.

## Rebuild

To build just the standalone stomp, run `python3 -m srb32x --elemental-only` from the repository root with Python 3.10 or newer. This writes `build/L_SRB32X-Elemental.pk3` without a ROM, audio tools or game installation.

The full build writes all three add-ons. Use Python 3.10+, FFmpeg with `libvorbis` and [Game Music Emu](https://github.com/libgme/game-music-emu) with VGM support. No pip packages are required. Run from the repository root.

The converter checks `SRB32X_GME`, then the system library path, then `build/libgme.dylib`, `build/libgme.so` or `build/gme.dll`. Use a shared library built for the architecture of your Python interpreter. Every conversion needs both, since FFmpeg also decodes the sound effects, and the converter checks for them before it starts. Inspection with `--inspect` also works without audio tools. Playing the add-ons only requires SRB2.

```sh
python3 -m srb32x --inspect SRB32X_v0.2a.zip
python3 -m srb32x SRB32X_v0.2a.zip --engine /path/to/srb2
```

The ROM has level-select pictures for the campaign acts only. `--engine` runs your SRB2 2.2.15 offscreen, with a temporary home directory and no window or sound, to photograph the six special stages from fixed cameras. It takes less than a minute and leaves your SRB2 settings and saves alone. On macOS, pass the app, such as `/Applications/Sonic Robo Blast 2.app`, or the executable inside it. If `srb2.pk3` is not beside the executable or in the bundle’s Resources directory, add `--engine-data` with its directory. The converter checks both before it starts. On macOS and Linux it also compiles a small library with the system C compiler, which keeps SRB2’s error box off the screen if the game fails to start. On macOS that takes Xcode or its Command Line Tools. Without a compiler, the converter warns and photographs the stages anyway. Without `--engine`, the level pack is otherwise the same, but the special stages have no thumbnails.

For a smaller level pack, you can opt into Opus music if your copy of SRB2 supports it. This also requires FFmpeg’s `libopus` encoder. Use the default Vorbis pack for Windows or mixed-platform groups.

```sh
python3 -m srb32x SRB32X_v0.2a.zip --engine /path/to/srb2 --music-codec opus
```

That writes `build/SL_SRB32X-Opus.pk3` with the same `build/CL_SRB32X-Sonic.pk3`. The character pack has no music, so it is the same with either codec.

The input can also be a raw `.32x` or `.bin` image or the original big-endian WAD. Use `-o path/to/directory` to write the packs somewhere other than `build`. Existing packs there will be replaced. Inspection only reads the directory and map metadata. Conversion requires the complete v0.2a layout.

## Title demos

With rolling demos enabled, leave the title idle for 18 seconds. SRB2 cycles through Greenflower 1, Techno Hill 1 and the second special stage. After the third replay SRB2 runs its normal intro cycle. Each 30-second replay uses the ROM's controller recording. The 32X steers relative to its camera, so even small differences in camera movement change the route.

For attract playback only, the converter supplements those inputs with player, camera and robot tracks and the pickups and kills captured from v0.2a. The Lua hook corrects positions, angles and animation, and suppresses incidental damage. Sonic destroys the same Crawlas and Spring Shell and collects the same rings and spheres as the cartridge, at the same moment, with the same score. These replays cannot serve as a test of playable physics. Without the character pack, SRB2’s Sonic follows the same route in his own animation, and SRB2 logs that the `sonic32x` skin is missing.

## Automatic OpenGL sky colors

The pack’s sky shader restores cartridge colors on the title screen, in Greenflower, Techno Hill and Castle Eggman, and in all six special stages. It activates automatically in OpenGL with **Shaders** and **Sky dome** on and **Nearest** filtering. You can leave **Palette rendering** on for the rest of the scene. The pack leaves your preferences alone.

On macOS, switching from Software to OpenGL in fullscreen can stall while SRB2 recreates the window. If that happens, use windowed mode for the switch or start SRB2 with `-opengl`.

Keep **Sky dome** on. The shader uses the dome to draw a flat panorama so the scenery keeps the same scale from the center to the edges. In Techno Hill and Special Stages 2 and 6, the shader restores all 320 source columns per quarter turn. It reads the original pixels from the five repeats of the scenery already in the sky texture. Software and the shader fallback keep the 256-column view.

The shader reads scenery colors from the cartridge’s Genesis palettes and reconstructs gradients from its scanline tables. Castle Eggman’s sunset uses 66 colors across the full gradient, with seven more shades for the distant hills and trees. The shader also reproduces the changes in color during lightning strikes. Software and the shader fallback use staggered Bayer dithering to approximate the gradients. Special Stage 5 keeps its three solid bands. Special Stage 3 uses the cartridge bitmap at the 32X’s original five bits per color channel.

SRB2 uses one shader per target across all maps. If another add-on supplies `Sky` or `PalettePostprocess`, the last one loaded for that target wins. To leave `PalettePostprocess` entirely to SRB2 or another add-on, rebuild with `--no-palette-sky`. This keeps high-color skies when palette rendering is off and the dithered skies when it’s on.

With custom shaders on, the same shader also keeps each converted sky’s top color overhead in the sky dome, where SRB2 would otherwise repeat the ground below the horizon. SRB2’s own skies keep its standard mapping.

## Contributing

See the [contributor guide](CONTRIBUTING.md) for the converter internals, demo capture instructions and [tests](CONTRIBUTING.md#tests).

## Format references and credits

The [SRB32X team](https://www.ssntails.srb2.org/srb32x/) created the original 32X adaptation. All game content comes from the supplied archive. This is an unofficial converter.

The enemy implementation follows the [cartridge actor and animation definitions](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/info.c), [enemy routines](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c) and [contact rules](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c).

The technical references include the [32X map record definitions](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/doomdata.h), [32X level loader](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_setup.c), [player behavior](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c), [chase camera](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_camera.c), [WAD appender](https://github.com/dgrove727/srb32x-wad-appender), and SRB2's [PK3](https://www.wiki.srb2.org/wiki/PK3) and [level header](https://www.wiki.srb2.org/wiki/Level_header) documentation.
