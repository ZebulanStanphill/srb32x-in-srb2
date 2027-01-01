<img src="assets/icon.png" width="76" height="78" alt="">

# SRB32X in SRB2

Play the **SRB32X v0.2a campaign** in **SRB2 2.2.15**. Explore Greenflower, Techno Hill, and six timed special stages. You can also take 32X Sonic into SRB2’s own levels or play the 32X campaign with your favorite character (assuming they can scale the ledges).

## Play

Open **Addons** in SRB2 and load the PK3 files you want. If you’re starting with a local copy of the demo, [build the packs](#rebuild) first.

| Pack | What you get |
| --- | --- |
| `SL_SRB32X.pk3` | The campaign, enemies, graphics, cartridge music, exclusive 32X menu and Continue arrangements, title demos, and credits |
| `CL_SRB32X-Sonic.pk3` | 32X Sonic, his moves, and his chase camera on any map |
| `L_SRB32X-Elemental-Shield.pk3` | Changes the vanilla Elemental Shield’s stomp so you land on floors without a hop and bounce off enemies and monitors |

Release filenames include a version before `.pk3`, as in `CL_SRB32X-Sonic_v1.0.0.pk3`. Load only one version of each pack.

Load the **campaign and character packs** in either order for the full experience. [Each also works alone](FEATURES.md#the-core-add-ons).

The campaign uses its own save data (`srb32x.dat`) and title screen. Its [Game Over slide](FEATURES.md#shared-resources) also appears outside the campaign. The character pack replaces no shared resources.

When built with SRB2’s `music.pk3` (including official releases), the campaign pack also adds five exclusive, newly created 32X arrangements of SRB2’s Character Select, Record Attack, NiGHTS Mode, Marathon Run, and Continue themes, made specifically for this add-on.

### Playing as 32X Sonic

Select **32X Sonic** when starting a game. He uses the cartridge’s 1-up jingle on every map, even with **1-Up** set to **Sound**. Your saved setting stays the same.

- **Spindash** — Hold Spin while stopped to charge, then release to launch. Press Spin while moving to roll.
- **Homing attack** — Press Jump again near an enemy, monitor, or spring. If Sonic finds no target, you can try again in the air. Press Spin before impact to cancel lock-on until you land and carry more momentum through the hit.
- **Gas pedal** — Bind **Custom 1** in Controls. Hold it to accelerate, or to coast while rolling. Use directional input for tighter turns.
- **Camera** — Choose **Automatic** in the play style settings to steer with the cartridge chase camera. **Manual** keeps SRB2’s usual camera.

See [springs and grab chains](FEATURES.md#springs-and-grab-chains) for tips on chaining attacks.

### SRB32X Elemental Shield

**Elemental Shields in 32X levels always use the cartridge behavior**, even with the campaign pack alone. 32X Sonic uses it on every map. Press **Spin** in midair to dive straight down.

- **Ground** — You come to a stop without a hop or a burst of fire. Rolling leaves no fire trail.
- **Enemy or monitor** — You bounce back up at full impact speed without releasing fire. Release Spin and press it again to chain another stomp.

On other maps, the optional **SRB32X Elemental Shield** add-on gives **SRB2’s vanilla Elemental Shield** the same stomp and rebounds. You still release a ring of fire when you land on dry ground and leave a fire trail when you roll. The add-on works on its own for characters that use SRB2’s standard shield abilities.

## Campaign and unlocks

- Collect tokens to enter the six special stages. Gather the required blue spheres before time runs out to earn each emerald.
- Clear Greenflower Act 3 to unlock **Record Attack**.
- Finish the game to unlock **Level Select** in Extras. Special stages appear as “???” until you visit them.

<details>
<summary>Spoilers for the end of the campaign</summary>

Finish Techno Hill Act 3 with all six emeralds to reach **Castle Eggman Act 1**. Otherwise the credits roll. Clearing Castle Eggman awards the seventh emerald.

After the credits, revisit Greenflower Act 1 for a [secret shortcut](FEATURES.md#greenflower-secrets). Castle Eggman appears as “???” in Level Select until you reach it by either route. That unlocks it across all saves. The route from Techno Hill still requires six emeralds on that save.

See the [full map list](FEATURES.md#campaign-and-special-stages) and [credits controls](FEATURES.md#credits) for details.

</details>

## Title demos

With rolling demos enabled, leave the title screen idle for 18 seconds to watch Greenflower Act 1, Techno Hill Act 1, and Special Stage 2. Without the character pack, SRB2’s Sonic takes the same route.

## Automatic OpenGL sky colors

For the original sky colors, use OpenGL with **Shaders** and **Sky dome** enabled and filtering set to **Nearest**. You can leave **Palette rendering** on. Software rendering and the OpenGL fallback use [dithered skies](FEATURES.md#automatic-opengl-sky-colors).

If another add-on supplies a `Sky` or `PalettePostprocess` shader, the last one loaded wins for that shader. Rebuild with `--no-palette-sky` to leave `PalettePostprocess` free. With that option, turn off palette rendering for full-color skies.

On macOS, switching from Software to OpenGL in fullscreen can stall. Switch in windowed mode or start SRB2 with `-opengl`.

## Rebuild

Run these commands from the repository root with **Python 3.10 or newer**. No pip packages are required. The converter writes to `build/` and replaces existing packs of the same name. Use `-o path/to/directory` to choose another folder.

### SRB32X Elemental Shield only

This needs only Python.

```sh
python3 -m srb32x --elemental-only
```

### All three packs

To build all three packs, you’ll need a local copy of the **v0.2a demo** (ZIP, raw `.32x` or `.bin` image, or original big-endian WAD), FFmpeg with `libvorbis`, and [Game Music Emu](https://github.com/libgme/game-music-emu) with VGM support.

```sh
python3 -m srb32x SRB32X_v0.2a.zip --engine /path/to/srb2
```

Replace `/path/to/srb2` with your SRB2 2.2.15 executable or macOS app. The converter runs SRB2 offscreen with temporary settings to capture the six special-stage thumbnails and reads `music.pk3` to generate this add-on’s five exclusive, newly created 32X arrangements (Character Select, Record Attack, NiGHTS Mode, Marathon Run, and Continue). Omit `--engine` to build without those thumbnails and without those five tracks (or pass `--engine-data` on its own to include the five tracks without capturing thumbnails).

<details>
<summary>Build options and troubleshooting</summary>

- **Versioned filenames** — Add `--release-version 1.0.0` to append `_v1.0.0` to each pack name. Omit this option for the development filenames listed above.
- **Inspect the demo** with `python3 -m srb32x --inspect SRB32X_v0.2a.zip`. This lists maps without writing files or requiring audio tools.
- **Game Music Emu** must match your Python interpreter’s architecture and include YM2612 SSG-EG support (built with `-DGME_YM2612_EMU=Nuked`). The converter checks `SRB32X_GME`, then the system library path, then `build/libgme.dylib`, `build/libgme.so`, or `build/gme.dll`, skipping any build whose YM2612 core lacks SSG-EG.
- **SRB2 data** normally sits beside the executable or in the macOS app’s Resources folder. If you keep it elsewhere, pass `--engine-data` with the directory containing `srb2.pk3` and `music.pk3`. On macOS you can use `--engine "/Applications/Sonic Robo Blast 2.app"`.
- **Compiler warnings** on macOS and Linux mean the converter may be unable to hide SRB2’s error dialogs. It still attempts to capture the thumbnails. On macOS, Xcode or its Command Line Tools provides the compiler.

</details>

## About the port

The [SRB32X team](https://www.ssntails.srb2.org/srb32x/) created the original 32X adaptation. This unofficial converter reads the game assets from your copy of the demo.

See the [feature list](FEATURES.md) for [intentional changes](FEATURES.md#intentional-changes), [omissions](FEATURES.md#intentional-omissions), and [known differences](FEATURES.md#known-gaps-and-verification). The [contributor guide](CONTRIBUTING.md) covers the converter, [format references](CONTRIBUTING.md#format-references), and [tests](CONTRIBUTING.md#tests).

## License

Original code, scripts, and documentation in this repository are licensed under the [MIT License](LICENSE.txt). Assets and content from other authors—including SRB32X cartridge artwork (such as [`assets/icon.png`](assets/icon.png)), maps, music, sound effects, and SRB2 assets—remain under whatever licenses their respective authors grant.
