# SRB32X in SRB2 · Features and differences

This list covers the **SRB32X v0.2a demo** converted for **SRB2 2.2.15**. See the [README](README.md) for setup and [test instructions](CONTRIBUTING.md#tests).

[Ported features](#ported-features) · [Intentional changes](#intentional-changes) · [Intentional omissions](#intentional-omissions) · [Known gaps and verification](#known-gaps-and-verification)

## Ported features

### The two add-ons

The converter writes a level pack, `SL_SRB32X.pk3` (`SL_SRB32X-Opus.pk3` with Opus music), and a character pack, `CL_SRB32X-Sonic.pk3`. With both loaded, in either order, the campaign plays as described here. The character pack also works alone on any map: SRB2’s own levels, other add-ons and netgames, with SRB2’s objects. The level pack works alone with SRB2’s characters.

| Behavior | Where it applies |
| --- | --- |
| Everything under [32X Sonic](#32x-sonic), his sounds, poses and homing afterimages, the [Automatic camera](#automatic-camera), his ring scatter and its blinking, his pickup lockout, his enemy chain score, splashes, breath and entry bubbles, pain hop, shield actions and the crush rule | Every map, with the character pack |
| Homing onto grab chains and the chain grab itself | Every map with SRB2’s grab chains. The Castle Eggman release converts the chain’s spin into his curled jump only in that act. |
| The camera turning toward a boss | Every map, using [the cartridge’s rule](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_setup.c#L516-L518): the first Eggmobile on the map, or else the first Egg Slimer. Among the converted maps only Greenflower 3 and Techno Hill 3 have one. |
| Homing onto an Egg Guard’s shield, and the cartridge’s shield contact | Converted acts only, where the Egg Guards run the 32X routine. Elsewhere 32X Sonic homes with SRB2’s own target choice and meets [SRB2’s shield contact](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_inter.c#L1633-L1672), which also pushes him back from the front and breaks the shield from behind. |
| The opaque-pool camera | Converted acts only, since it needs the converted water |
| Drowning music 12 seconds before drowning | Converted acts only. The earlier start fits the cartridge’s drowning track, which the level pack supplies. With SRB2’s own track 32X Sonic keeps SRB2’s timing. |
| Steam vents, special-stage timers and jingle, tokens and the Techno Hill 2 drop | The level pack. A vent gives 32X Sonic the cartridge launch only with the character pack. Without it, everyone gets SRB2’s push. |
| The Greenflower visitor | The level pack. With the character pack, the Automatic camera also turns toward it. |
| Title demos | The level pack. Without the character pack, SRB2’s Sonic follows the recorded route in his own animation frames and with SRB2’s own splashes and bubbles, and SRB2 logs that the `sonic32x` skin is missing. |

The packs share no freeslots. Each holds the sounds its own scripts name, so the one sound both use, `DSX32B6`, appears in both. Earlier versions wrote one combined pack, `SCL_SRB32X.pk3`. Don’t load it with these, since it defines the same character.

### Campaign and special stages

All 14 maps from the demo are included. Seven are campaign acts, six are special stages and one is the title backdrop, which stays out of the Create Server list. The converter also builds a hidden credits map.

| Cartridge | Add-on | Content |
| --- | --- | --- |
| MAP01–03 | MAPX1–X3 | Greenflower Acts 1–3, including the Eggmobile fight |
| MAP04–06 | MAPX4–X6 | Techno Hill Acts 1–3, including Egg Slimer |
| MAP10 | MAPX7 | Castle Eggman Act 1, the demo’s reskinned Forest Fortress |
| MAP60–65 | MAPY0–Y5 | Six timed blue-sphere stages |
| MAP30 | MAPXT | Rotating title backdrop |
| Staff cards | MAPXC | Credits and emerald results |

- The converter reads the level geometry, object placements, textures, sky, weather and music assignments from the cartridge. Boss acts include the warning title, ten starting rings and post-boss music.
- Techno Hill Act 3 and Castle Eggman Act 1 have no next map. As in [the cartridge’s game loop](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/g_game.c#L679-L686), clearing Techno Hill 3 with all six emeralds leads to Castle Eggman 1. Without them the game ends in the credits, as it does after Castle Eggman. A special stage entered from Techno Hill 3 makes the same choice when it ends. Clearing Castle Eggman 1 also awards SRB2’s seventh emerald, which the demo has no stage for, so SRB2’s evaluation after the credits counts a full set.
- Campaign tokens grant access to the special stages. Each stage uses its own time limit and sphere quota. The timer runs twice as fast when submerged and at normal speed when skimming the surface. The last required sphere triggers the emerald jingle without SRB2’s orbiting emerald.
- A special stage ends in the act after the one whose token led there, in SRB2’s own levels too. A stage started without one, from the level select or the `map` command, leads to Greenflower 1 instead of SRB2’s MAP01. In a completed save slot, SRB2 still records MAP01 as the slot’s map for that exit ([G_HandleSaveLevel](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/g_game.c#L4003-L4008)), which Lua cannot change. Nothing reads it: the slot stays complete, shows “CLEAR!” and opens the level select when loaded ([M_LoadSelect](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/m_menu.c#L8665-L8668)).
- The Level Select in Extras, unlocked by completing the game, lists only the pack’s maps: Greenflower, Techno Hill, Castle Eggman and the six special stages. The special stages share one heading, “32X Special Stages”, three to a row, as SRB2’s own share “Special Stages” ([M_PrepareLevelPlatter](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/m_menu.c#L5281-L5489)). SRB2’s own maps belong to level-select groups 1 and 2, and the pack’s Level Select shows only group 4 ([M_CanShowLevelOnPlatter](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/m_menu.c#L5115-L5120)). Castle Eggman 1 stays locked, shown as “???” over static, until `srb32x.dat` records a visit by either route: the [Greenflower 1 shortcut](#act-1-map01-line-1110) or a Techno Hill 3 clear with all six emeralds. SRB2 records a visit as each map loads ([P_LoadLevel](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_setup.c#L8049-L8065)). Each special stage stays locked the same way until it has been entered. SRB2 can only lock a level-select map by save data, never leave it out ([M_LevelAvailableOnPlatter](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/m_menu.c#L5023-L5061)), so the locked maps keep their places, and the heading shows “???” until a stage under it is open. Like SRB2’s own lock on Dream Hill, each lock is an unlockable without a menu entry, and none of them announces itself. Until the visit, Castle Eggman is also missing from Record Attack and locked in the Create Server list, and the `map` command needs cheats to go there ([M_CampaignWarpIsCheat](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/m_cond.c#L495-L541)). A completed save slot opens SRB2’s own level select, which always shows groups 1 and 2 ([M_LoadGameLevelSelect](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/m_menu.c#L8186-L8201)), so it lists SRB2’s zones as well as the pack’s maps, which keep group 1 for it.
- Record Attack lists the seven acts under their own “32X” headings, apart from SRB2’s zones of the same names, with Castle Eggman once it is unlocked. The special stages are not listed, because SRB2 never treats a map as a special stage in Record Attack ([G_IsSpecialStage](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/g_game.c#L3712)). Marathon Run skips the staff cards, which its timer would count ([G_Ticker](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/g_game.c#L2304-L2305)), and goes straight to SRB2’s credits.

| Special stage | Add-on | Seconds | Blue spheres required |
| --- | --- | ---: | ---: |
| 1 | MAPY0 | 150 | 100 |
| 2 | MAPY1 | 150 | 140 |
| 3 | MAPY2 | 140 | 120 |
| 4 | MAPY3 | 140 | 80 |
| 5 | MAPY4 | 170 | 170 |
| 6 | MAPY5 | 100 | 100 |

### 32X Sonic

#### Appearance

32X Sonic uses the cartridge’s player frames, including waiting, running, rolling, charging, springing, falling, riding, taking damage and drowning. He starts tapping his foot after 3½ seconds. Walking, running, rolling and falling change cadence at the cartridge speed thresholds. The four-frame spindash runs at full speed from the start of the charge. Record Attack ghosts record these poses, since the pack sets each one before [SRB2 writes the ghost’s frame](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_tick.c#L865-L874) for the tic. The life icon comes from the cartridge face graphic.

#### Gas pedal

Hold **Custom 1** as 32X Sonic to drive forward. In Automatic mode, turn the camera to steer. Directional input reduces the [pedal’s forward influence](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1319-L1408) to one quarter and holding the pedal disables the extra braking when reversing. The pedal preserves momentum when landing and lets a roll coast without adding thrust. Other characters and saved bindings are unaffected.

#### Ground movement

Acceleration, turning, braking, coasting, rolling drag and spindash charging follow the 32X movement rules. Rolling starts at five units per cartridge tick. Sonic keeps his roll and momentum when landing after rolling off a ledge. [Every jump lands uncurled](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L856-L884), even with **Spin** held through the landing, which SRB2 would turn into a roll. That landing ends the score chain, and rolling again takes a fresh **Spin** press.

A spindash starts facing the camera. **Left** and **Right** turn the charge by 2.8125° per cartridge tick, and the launch follows it. The charge revs every ten ticks, up to six times. While he charges on the ground, [two puffs of dust](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L827-L852) appear 16 units behind him on either side on seven of every eight ticks and drift back, in place of SRB2’s spray. Reversing at 12.5 units per tick or faster raises skid dust for half a second without SRB2’s skid pose. Both kinds of puff run the cartridge’s [dust animations](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/info.c#L463-L466) on its own clock. After the exit, the controls release and Sonic coasts to a stop under cartridge drag.

#### Jumping

A held jump rises 150 map units in 0.8 seconds. A one-tick tap rises 48 units. The [jump speed is fixed](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L886-L904): jumping from a rising lift adds none of its speed, as SRB2 would. A ceiling stops the rise and he falls from rest under the cartridge’s gravity. Cancelling a homing lock or running it out, or catching an air bubble in midair, also keeps that gravity. Water changes the jump arc, and the boost on leaving the water carries through the rest of the jump. This matters at the underwater token ledge in Greenflower Act 2. Bouncing off an enemy or monitor keeps the cartridge arc.

Damage throws Sonic six units per tick against his own motion, not away from the hazard, in a 6.9-unit hop (four underwater). The hop [loses half a unit of speed per tick from its first tick](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L598-L616) and peaks about 51 units up. Until [23 cartridge ticks after he lands](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L56-L62), he cannot collect rings, tokens, spheres or air bubbles, up to a tic longer than SRB2 allows. Each map load and respawn starts without the lockout.

Losing a life [tosses him up at 14 units per tick](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L496-L499) under [half a unit of gravity per tick](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L385-L393), 203 units over 28 ticks. Drowning floats him up at an eighth of a unit per tick before he sinks under a third of that gravity.

#### Homing

A lock lasts up to [119 cartridge ticks](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1110), just under four seconds, and SRB2’s lock-on marker stays hidden. A missed lock leaves the air move available. Press **Spin** to cancel an active lock. Breaking a monitor or defeating a single-hit enemy lets 32X Sonic home in again.

Hitting either Eggman boss or a Facestabber sends him back in a damaging curl. He keeps his 31-unit rolling height and has to land before homing again, even on the final hit. As on the cartridge, an Egg Guard behind its shield and the shield itself, even shattered, are [targets](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L920-L991). SRB2 targets only the shield. Like the cartridge’s [blockmap search](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L993-L1039), these extra targets count only within 512 units, so a guard across the map never steals a lock on a nearby spring. Either side of a shield cancels the lock and [reverses half his vertical speed](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L349-L384). The back of a shattered shield shatters it again, relaunching it for another 15 ticks.

#### SRB2 physics fallback

On slopes, in 2D sections, under reversed gravity, in goop, at any scale but 1 and in a few scripted states, SRB2’s own movement takes over from the cartridge rules. The S_SKIN stats carry the cartridge’s speeds per second there. Its 30-unit top speed, 25-unit running speed, 60-unit spindash and 45-unit homing speed become 25.7, 21.4, 51.4 and 38.6 units per SRB2 tic. S_SKIN holds whole units, so the pack sets the exact top, running and dash speeds itself. SRB2 accelerates by its own formula, but the stats keep a run from rest within 3% of the cartridge’s distance over each of the first four seconds. SRB2’s gravity is stronger per second, so the jump stat keeps the 150-unit height but lands a little sooner. The cartridge rules ignore these stats.

#### Clearance

Sonic rolls automatically in gaps that fit his 31-unit rolling height but block his 48-unit standing height. He keeps moving until he can stand.

#### Springs and grab chains

| Contact | 32X Sonic’s response |
| --- | --- |
| Spring Shell from above | Rises upright, curls as he starts falling and can home in again |
| Horizontal spring | Rolls immediately, including in midair |
| Vertical spring | Stays upright without the Spring Shell’s delayed curl |
| Diagonal or horizontal launch | [Briefly ignores steering, Jump and Spin](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L619-L627) so held input does not spoil the launch path. A button still held when the lock ends counts as a new press. |
| Swinging grab chain | Can home in or land on the end, curls while attached and carries momentum into a curled release jump. The [grab locks the controls for 7 ticks](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L270-L271), so a Jump pressed at once lets go as the lock ends. |

### Automatic camera

With **32X Sonic** and **Automatic** selected, movement follows the chase camera heading.

- The normal view trails by 192 units, with the eye 81 units above Sonic’s feet and the focus 64 units ahead. The camera eases back behind Sonic after he stops and follows his facing while charging a spindash.
- It tracks bosses, also for a player who joins during the act, pulls back on grab chains and during exits, and follows a submerged Sonic below opaque water where there is room.
- Three Techno Hill Act 2 triggers start, release or time a turn toward a marker while keeping Sonic in view.

### Other characters

Sonic, Tails, Knuckles, Amy, Fang and Metal Sonic keep SRB2 2.2.15’s own movement, jumps, abilities, pain, ring loss, pickups, shield actions, springs, grab chains, sounds and camera, in SRB2’s levels and in the converted ones. Everything under [32X Sonic](#32x-sonic), his scattered rings, splashes, bubbles and drowning-music timing, the camera and the Techno Hill 2 crush rule apply to the `sonic32x` character alone. In SRB2’s own levels the level pack’s hooks stay inactive, and the character pack’s hooks act only on 32X Sonic, so nothing changes there for any other character. See [shared resources](#shared-resources) for what the level pack does replace.

The converted levels themselves follow the cartridge for every character:

| Shared behavior | What other characters meet |
| --- | --- |
| Enemies and bosses | The 32X routines, including a charging Facestabber that blocks hits from the front and Egg Slimer’s goop. The goop disappears on contact unless [SRB2’s own pickup lockout](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_inter.c#L150-L166) refuses it, since the cartridge treats it as a pickup. |
| Conveyors | The belts carry every player at the cartridge speed and leave no momentum. These maps have no SRB2 conveyors, so without this the belts would not move other characters at all. |
| Steam vents | The vents fire on the cartridge’s 29-tick cycle and push with [SRB2’s own launch](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_inter.c#L413-L433). |
| Moving floors and crushers | The planes move on cartridge ticks. Crushing follows [SRB2’s own rule](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_map.c#L4246-L4340). |
| Level objects | Breakable walls open for any rolling player, and as SRB2’s own breakable walls do for its characters (see [breakable walls](#breakable-walls)). Grab chains, lifts, the capsule, the sign, special-stage timers and all art and sounds work as for 32X Sonic. |

The `stock`, `respawn-stock` and `walls` [checks](CONTRIBUTING.md#behavior-checks) verify this.

### Level objects and setpieces

#### Breakable walls

Rolling into one of the 23 breakable lines opens the floor or ceiling to the neighboring height and scatters debris. The [cartridge](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_slide.c#L200-L228) opens a wall for any spinning player at any height, the only rule 32X Sonic follows. SRB2’s characters also open a wall as an SRB2 “Normal” bustable block, following [`P_PlayerCanBust`](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_user.c#L2659-L2711) and the height rules of [`P_CheckBustableBlocks`](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_user.c#L2713-L2843) for the block between the wall’s two heights. Knuckles opens a wall by walking or gliding into it, Amy with her hammer or twin spin, and super forms and Metal Sonic in dash mode on contact. Fang opens one only by bouncing onto its top, as on the Techno Hill 1 ledge strip that line 2770 opens. Otherwise a jump into a wall leaves it closed. Knuckles gliding into the face above an opening climbs it and leaves it closed.

#### Fences and glass

Line flag 512 makes the front middle texture of a two-sided line solid in the [cartridge’s `P_TryMove`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_move.c#L244-L291), for fences, railings and glass on 471 lines in Greenflower 1 and 2, Techno Hill 1 and 2 and Castle Eggman 1. Players and walking enemies stop at it, or stand on top of it, as at SRB2’s [ML_MIDSOLID](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_maputl.c#L493-L575). Everything the cartridge moves by momentum [ignores it](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L201-L241), so turret lasers, arrows, Buzz Bombers, Detons, Robo-Hood jumps, the bosses’ dashes and pogo, Egg Slimer’s goop, a shattered Egg Guard shield, spilled rings, debris and Flickies pass fences and glass, such as Techno Hill 2 lines 86, 91, 413 and 452. On the converted maps they pass wherever they fit between the floors and ceilings on both sides. A laser or arrow still explodes as it is fired if a solid middle stops its [first half-tick move](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_mobj.c#L776-L785), which uses `P_TryMove`. The flag also counts on 21 lines whose middle is texture 0, which the cartridge never draws there, so 16 invisible units of it block the way, such as a step at the edge of the Techno Hill 2 ledge at line 2033. The pack gives those middles a transparent texture of that height. SRB2 reads the flag as an option of most line specials instead, and on the 75 Techno Hill 2 water lines it would have [lit the water like the air above](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_setup.c#L4809-L4810), so the converter keeps it only on two-sided lines without one.

#### Water

Pools stay opaque and extend to the lowest tagged floor. Underwater colors apply only to the pool control sectors. Below the surface, the control sector’s light applies, as it does to the [view from under water](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase1.c#L761-L770) on the cartridge. Under water, 32X Sonic breathes out a small bubble on [1 in 16 cartridge ticks, or else a medium one 1 time in 96](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1547-L1556). Running faster than 25 units per tick or charging a spindash at a water surface [throws up a splash every five cartridge ticks](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1534-L1544) at his feet, but not while he moves up or down. A roll that skips off the surface [loses a quarter of its speed](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_mobj.c#L884-L893). Going in while falling spills [up to eight bubbles around him](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_mobj.c#L863-L938), and coming out spills none. He breathes and splashes this way on every map, special stages included. SRB2’s own bubbles and splashes for him are removed outside the converted acts as well.

The 32X [ripples every floor and ceiling](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase7.c#L173-L187) that uses one of its [wavy flats](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_main.c#L828-L831), the water, chemical and lava flats 9–30. Every pool surface with one ripples through [SRB2’s water ripple](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/r_plane.c#L109-L134), which pushes each row of the plane sideways by a wave that shrinks with distance, as the cartridge does. SRB2’s wave moves about twice as fast, its crests sit about twice as close, and it fades more slowly with distance. OpenGL uses SRB2’s own [water shader](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/hardware/hw_shaders.h#L221-L260) instead, which needs custom shaders on. SRB2 ripples only 3D floor planes, so the 32 ordinary floors and ceilings with wavy flats stay still, among them the lava in Special Stage 6. A rippling pool also ripples its bottom plane, which normally lies out of sight under the floor.

#### Greenflower

The Act 2 three-spring relay uses the cartridge launch arcs. Four lifts use the cartridge control sectors for their travel limits and leave the ceiling in place. The lake and underwater cave have separate water volumes.

#### Techno Hill

The two Act 1 moving floors follow their own control sectors. Steam vents cycle every 29 cartridge ticks and launch 32X Sonic at 20 units per cartridge tick. The Act 2 turret block falls whole, floor and ceiling together. It starts from rest and gains half a unit of speed per cartridge tick ([p_floor.c](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_floor.c#L192-L200)), so it reaches its specified height on the 30th tick, when the turret blows up. Like the lifts, it moves on every SRB2 tic. [Conveyors](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L82-L141) carry players twice their control line’s length per cartridge tick, at full speed at once. They carry nothing else, stop carrying in the air and [leave no momentum](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1897-L1899) once you step off. Act 2’s moving floors, 3D floors and crushers use the cartridge’s [floor](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_floor.c#L180-L330) and [ceiling](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_ceilng.c#L17-L130) thinkers at 30 Hz, including the slowdown near each end. Like the lifts, they move smoothly on every SRB2 tic, and SRB2 interpolates them between tics at higher frame rates. Nothing stops them. 32X Sonic dies at once if left with less room than his current height, [rings or not](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_change.c#L83-L101), even if a roll would fit. The Act 3 walls scroll by their control sectors’ floor and ceiling heights.

#### Castle Eggman

The original rotation axes drive 56 swinging hazards, 143 links and eight grab points. [Lightning](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_tick.c#L204-L263) strikes at the cartridge’s random rate. Close strikes light the outdoor sectors fully and distant ones halfway, each with its own thunder, without SRB2’s rain. For three ticks, each strike also brightens the sky gradient, in [the cartridge’s steps](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marshw.c#L947-L985). Close strikes turn the Genesis sky planes out of shadow at the same time. Three walls scroll by their control sector’s height.

#### Boss exits

Both arenas raise a capsule and yellow button after the boss dies. Landing on the button lowers it in four steps and opens the capsule. As with SRB2’s own capsule, bots cannot press it, and the player who does ends the act for everyone. Over the next two seconds, 16 Flickies emerge. Each release plays the cartridge pop and sets off an explosion on the opposite side. Fleeing bosses trail the cartridge’s small explosions.

#### Items and scenery

Cartridge art and frame sequences cover rings and scattered rings, tokens, blue spheres, starposts, springs, monitor icons and their static flicker, flowers, bushes, flames, statues, trees, banners and the single-piece spinning sign. Rings, tokens and spheres placed at height zero float 24 units, and sideways springs stay on the floor. Springs placed in midair stay there, as the cartridge’s [static](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L1027-L1041) springs do. SRB2 would drop its upright and diagonal springs to the floor, such as the two diagonal springs hanging 352 units up in Castle Eggman 1. The cartridge reads object flags only on [Robohoods and Egg Guards](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_mobj.c#L681-L699) and [chain points](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_setup.c#L376-L379). The converter clears the others, which SRB2 reads for itself: it [turns a diagonal spring with Ambush 22.5° further](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_mobj.c#L13355-L13356), as it did to two springs in Techno Hill 1 and one in Techno Hill 2. 32X Sonic’s lost rings scatter in the cartridge’s pattern at its speeds. Each hit before he collects a ring takes two seconds off their eight-second lifetime, down to two. The sign starts spinning as soon as the player crosses the exit sector. It cycles through seven frames at 30 Hz, rises 150 units and lands on Sonic’s face.

### Greenflower secrets

The converter reads the three [special 200 wall contacts](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_slide.c#L231-L239) from the maps and clears SRB2’s unrelated light block action. Each line fires once per map load. Any playable character can trigger them without rolling. The messages use the cartridge menu font.

#### Act 1, MAP01 line 1110

After the [32X credits begin](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/f_main.c#L99-L107), return to Greenflower and touch the brick wall at (1664, 4352). The original visitor appears, and 32X Sonic’s Automatic camera tracks him. The [five lines of dialogue](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/st_main.c#L610-L660) each last one second. You can still move. The warp goes directly to Castle Eggman Act 1, skipping the score tally and clearing queued tokens.

#### Act 2, MAP02 lines 858 and 1172

Touch either half of the diagonal wall at (6887, 3075) to see “Go away! Dave’s not here. *B^D” for four seconds. Touching the other half restarts the timer. No clear is required.

### Enemies and bosses

All 344 enemy and boss placements in the campaign use 32X sprites and [30 Hz behavior routines](srb32x/enemies.lua). Each boss’s pilot and vehicle sprites retain their cartridge offsets. 32X Sonic’s chain of enemies in one jump tops out at 1,000 points, on every map. Other characters keep SRB2’s chain, which pays 10,000 from the fifteenth enemy. Enemies and bosses notice a player only [within 2,048 units on each axis](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_sight.c#L392-L398) and in plain view. Walkers land on the floor with their next step. A Deton flies like a missile and explodes once, with the cartridge’s blast and sounds, when a wall or ledge stops it, it touches the floor or ceiling, or it reaches its target. The cartridge [moves every object except the players by twice its momentum](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L417-L476) each tick, so Buzz Bombers, Detons, turret lasers, Robo-Hood arrows and jumps, Egg Slimer’s goop, fleeing bosses, spilled rings and Flickies cover that distance too. Air bubbles, the Eggmobile’s two wreck pods and a shattered Egg Guard shield move that way as well, and the pods, the shield and the goop fall at the cartridge’s gravity. Bubbles [rise 1/32 faster each tick and drift half a unit at random](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L1151-L1169), and a medium bubble [splits into four small ones on the floor](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L505-L523). Spawners [try every 14 ticks and pick an extra-large bubble in the first eight ticks of every three seconds](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L1648-L1680). The [pods](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L937-L958) last 30 ticks without blinking, and the [shield](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L370-L384) flies 15 ticks. Spilled rings never slow down, even when they bounce. Turret lasers and Robo-Hood arrows start 32 units up and half a tick ahead, and turret lasers climb at twice their aim, as [the cartridge’s missiles do](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_mobj.c#L776-L822). The cartridge [aims them along a vector whose squared length overflows](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_maputl.c#L169-L183) beyond about 181 units, so a laser still heads straight for its target, but at a speed that depends on the distance: about 21 units per tick from 500 units, and much faster from some longer distances. The add-on keeps that. A [blocking line stops every move on the cartridge](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L211-L212), a missile’s too, but [SRB2 lets missiles cross one](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_map.c#L1983-L1991). On the converted maps, turret lasers and Robo-Hood arrows explode at every blocking two-sided line, such as the glass pane by the Techno Hill 2 turret, line 80. As in SRB2, a blocked shot explodes where its move began. The cartridge moves it in steps of up to 30 units and explodes it at the end of the last one that fits, so a fast laser can stop farther short of the wall in SRB2.

| Area | Examples of 32X behavior |
| --- | --- |
| Greenflower | Each hit sends the Eggmobile on a [dash 80 degrees to one side of the player](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L681-L761), 48 units a tick for 16 ticks, leaving an [opaque afterimage](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L631-L646) on every tick but the last that lasts 11 ticks. A wall stops the dash dead. With three hits left, the Eggmobile fires three center beams in succession. His laugh holds the first pose for 30 ticks, changes for two ticks and returns for two more. Both bosses blink their exhaust on alternate ticks. A defeated boss [climbs half a unit a tick for two seconds, then flies nearly level at 24 units a tick to the map’s fly point](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L592-L617) and stays there. The automatic camera then turns from it toward the map’s origin, as the cartridge’s does. |
| Techno Hill | Spring Shells resume their two-frame walk immediately after a bounce. The turret first fires 1 to 90 ticks into the act, a burst of 15 shots eight ticks apart. Each later burst follows a 90-tick pause, starts with the power-up sound and fires 14. The falling block triggers eight explosions around it. Egg Slimer recovers after 24 ticks in both the orbit and pogo phases. His orbit [first reverses after 256 ticks](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L1452-L1466), then after 60 to 255, and right after each hit. With three hits left he [pogoes](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L678-L745): he bounces 11.25 units up to land on a player within 512 units. Otherwise he bounces 9 units up and wanders toward the player with 16 units of momentum, or away while the player has more than a second of flashing left. On the [first fall after each bounce](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L1494-L1530) he sprays eight goops, which stop where they land and last 255 ticks. Touching goop removes it, even while he flashes after a hit, except during the hop and the [23 cartridge ticks after it](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L56-L62), and [his defeat clears it all](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L553-L559). He leaves no tank wreckage. |
| Castle Eggman | Every Castlebot Facestabber rev, the first included, [stands still for a tick with the rev sound, then backs up 2 units a tick for 19 ticks](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L1901-L1932). A hit during a rev keeps its count, and the next rev resumes it silently. The charge [tops out at 26 units a tick](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L1969-L1972). A Facestabber blocks hits from anywhere in front of it while it hurls itself forward, though not on the tick it aims before that. Its pain flash ends after 29 ticks, a tick before it moves again. It checks the player’s position before movement. A narrower angle determines when it brakes and throws up dust. Its single [jet](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L790-L806) burns 36 units behind it from the rev until the charge starts braking, 36 units up and 72 during the charge. A Robo-Hood’s [shot countdown starts from zero and wraps](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L1798-L1853), so it fires its first arrow 285 ticks after it sees the player. Turning toward the player, it averages two signed angles and can swing the long way round. |

### Graphics, sound and presentation

#### Level art

Walls, floors, sprites and effects use the low-resolution cartridge artwork. The converter restores the display width of narrow sprites and applies the [32X renderer’s quarter turn](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase7.c#L381-L410) to [34 floor and ceiling textures](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_main.c#L833-L869), including Techno Hill’s two directional pipe tops. Skies combine scanline gradients, Genesis tile planes and 32X bitmap layers. Castle Eggman and Special Stage 3 [select shadow mode](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/src-md/crt0.s#L1808-L1810) from their sky data, so their Genesis planes show at half brightness, as on the cartridge. The title has its own horizon. Nine sky windows in Greenflower Act 2 and Techno Hill Act 2 use solid boundaries with only the sky visible beyond them, as on the cartridge, even where a window joins two rooms or sits behind a textured wall. Solid overhangs keep the room’s light level. Techno Hill displays alternate between two static patterns or between static and Eggman.

The 32X draws texture 0, a plain red square, on [one-sided walls](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase1.c#L300-L308) and on [every upper and lower wall](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase1.c#L432-L475) except between two skies. SRB2 treats it as no texture, which left holes such as Techno Hill 1 line 4008. The pack draws it as on the cartridge. Two-sided middle walls need a texture above 0 on the cartridge and stay empty, though 21 of them are [solid](#fences-and-glass). A 3D floor shows the middle texture of the last line that names its control sector, which the [cartridge’s setup](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_spec.c#L1735-L1809) keeps. Where a 3D floor swaps heights there (100 with the block-enemies flag, and every 160), the cartridge [raises or lowers the target sector’s own planes](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase1.c#L695-L740) instead, so its sides show the surrounding walls’ lower or upper textures. Each of these 3D floors shows the wall that covers most of its target’s edge. Where one line serves targets with different walls, the converter splits it into one 3D floor for each wall, as in Techno Hill 1 lines 135 and 3664 and Castle Eggman 1 line 4566. A [line 97](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_setup.c#L7159) on each target gives it its own tag. The cartridge also keeps the target’s light above and below a swapped platform. SRB2 lights the space under its bobbing 3D floors with the control sector, which was darker for 17 of the 21 bobbing platforms in Techno Hill 1 and 2, so the converter gives each control sector its target’s light.

OpenGL draws every floor of the converted maps, as Software does. The converter builds its own nodes from the cartridge’s segs, because SRB2’s OpenGL renderer left floors missing in Greenflower 1 and spread the big bridge’s floor past its edges on the cartridge’s tree. It also leaves out the 22 two-sided middle textures that lie wholly outside their openings, which OpenGL would stretch into columns, such as a repeated grass edge in Greenflower 1. See [Maps and artwork](CONTRIBUTING.md#maps-and-artwork).

#### Lighting

The cartridge is [built with `SIMPLELIGHT`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/Makefile#L25). It shades [walls](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase6.c#L559-L574), [floors and ceilings](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase7.c#L454-L456) and [sprites](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase3.c#L184-L197) with [one colormap row for every 16 light levels](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_local.h#L46-L50), whatever the distance, and it has no fake contrast on straight walls. Each of the 16 rows in the ROM's colormap is about 1/16 darker than the one before. SRB2 darkens with distance in both renderers ([Software](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/r_main.c#L913-L930), [OpenGL](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/hardware/hw_shaders.h#L71-L92)). Below full light, it darkens about twice as fast as the light level falls, so the cartridge levels used to look much darker. A Castle Eggman room at level 144 shows the palette at 61% brightness on the cartridge. In SRB2 it showed 34% on walls and 26% on floors 512 units away in Software, and 30% and 23% in OpenGL.

The converter therefore gives each row the SRB2 level with the same average brightness over 96 to 1536 units, for walls and floors in both renderers (`LIGHT_LEVELS` in `geometry.py`). The 144 room now uses 176, at 62% on average, with 62% on walls and 51% on floors at 512 units in Software. Nearby surfaces are brighter than on the cartridge, and distant ones darker.

| Cartridge light | Cartridge brightness | SRB2 level | SRB2 average before → after |
| --- | --- | --- | --- |
| 240–255 | 100% | 255 | 100% → 100% |
| 224 | 95% | 228 | 94% → 95% |
| 184 | 74% | 192 | 68% → 74% |
| 160 | 68% | 184 | 50% → 68% |
| 144 | 61% | 176 | 38% → 62% |
| 112 | 49% | 160 | 15% → 50% |
| 96 | 43% | 152 | 9% → 44% |
| 0 | 5% | 79 | 3% → 5% |

Lightning brightens and fades the sky sectors in the cartridge's levels, and each step shows the SRB2 level for its row. The black ceiling over the Techno Hill 3 arena is the cartridge's `~PIT` flat, a single black pixel that the 32X [fills as a solid color](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase7.c#L236-L241) without lighting. The map has no sky ceilings, so the cartridge shows no sky there either. Through the arena windows, the outer ring is lit at 0 to 144 and now shows dimly, as on the cartridge, where it used to be black.

#### Shields and effects

The five shields cycle through cartridge frames behind the character. After Force loses a hit, its orb [switches to the one-hit frames when its cycle next returns to the first frame](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_base.c#L885-L888). It flashes when it stops the player. 32X Sonic uses the cartridge’s shield actions, all with **Spin** while curled. Whirlwind gives one uncurled 12-unit jump and does nothing on a second **Jump**. Force stops horizontal motion but not a fall. Armageddon detonates even after a homing attack. Attraction has no dash. With the Elemental Shield, 32X Sonic dives at 28 units per cartridge tick and rebounds at full impact speed off enemies and monitors. Press **Spin** again during the rebound for another stomp. Hitting bare ground ends the dive without a hop or fire burst. Rolling leaves no fire trail. Other characters keep SRB2’s shield actions. The cartridge torch marks their damaging fire.

Ring pickups and water splashes use nine frames each. Invincibility sparkles use all 32 frames. A touched starpost spins for 23 ticks before flashing. The earlier posts it passes, and all passed posts after a respawn, flash at once. Defeated robots release a Flicky from halfway up the body. The four species use their cartridge speeds, jumps and animation cycles and turn toward the rescuer when they land. 32X Sonic leaves a [solid afterimage](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1306-L1312) on every cartridge tick of a homing attack, and while running faster than 20 units per tick with speed shoes. Each one stays where he was before that tick's move, keeps animating his pose and disappears after five ticks. SRB2’s translucent, fading ghosts are not used for him. He leaves no trail when spinning.

#### Vertical sky parallax

Techno Hill Acts 1 and 2, Castle Eggman Act 1 and Special Stages 2, 4, 5 and 6 use the [cartridge’s height-dependent scrolling](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marsnew.c#L706-L743). In Techno Hill Act 1 a 128-unit climb moves the gradient and clouds down one pixel, the lower hills two and the towers four. The converter preserves the [split in the back plane](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/src-md/crt0.s#L3237-L3256). All characters, camera modes and attract demos use the effect. Greenflower, the title and Special Stages 1 and 3 keep their fixed layers.

#### [Automatic OpenGL sky colors](README.md#automatic-opengl-sky-colors)

The bundled shader reconstructs the 99-color and 40-color Techno Hill gradients from the cartridge tables, including the Act 1 sky in Special Stage 2. It recognizes [16-bit and 32-bit textures](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/sdl/ogl_sdl.c#L164). The visible range changes with camera height and viewing angle. The effect requires custom shaders, the sky dome, nearest filtering and palette rendering off.

[SRB2’s sky dome](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/hardware/hw_main.c#L4986-L5023) maps each half of the sky to exactly one texture height and repeats it, so above 72° it showed the bottom of the converted skies, the ground or water fill, and below −70° their top color. With custom shaders on, the sky shader keeps the top color overhead and the bottom color underfoot. It recognizes the converted skies by their solid top and bottom bands, which none of SRB2’s own skies has in all eight probe columns, so those keep SRB2’s mapping. Without custom shaders, the wrap remains in OpenGL.

#### Interface

Cartridge graphics cover score, time, rings, lives, emeralds, special-stage indicators, level cards, warnings, results and Game Over. They have private names, so SRB2’s own maps, menus and results keep SRB2’s. On the converted maps in single player and Co-op, [hud.lua](srb32x/hud.lua) turns off SRB2’s title card, score, time, rings, lives, special-stage counters, tab emeralds and results with `hud.disable`, and draws the same layout with the cartridge’s graphics, following [ST_drawTitleCard](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/st_stuff.c#L1374-L1455), [ST_overlayDrawer](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/st_stuff.c#L2699-L2850) and [Y_IntermissionDrawer](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/y_inter.c#L399-L986). Other gametypes keep SRB2’s drawers and graphics. All seven campaign acts have the cartridge’s level-select pictures. The ROM has none for the special stages, where the 32X level select shows static. The [documented build](README.md#rebuild) photographs each converted stage in SRB2 from a fixed camera, then reduces it to the cartridge’s 96×72 size and palette and stretches it to 160×100 like the others. A build without `--engine` leaves the special stages without thumbnails.

The cartridge’s level-title font has only letters, `!` and `"`. The title cards and results also draw the special-stage numbers and the “32X” in 32X Sonic’s results line in that font, and would fill the gaps with SRB2’s smaller glyphs. The converter builds 1–6 and `?` from strokes of cartridge letters: the diagonal and stem of A for 1 and 4, the bars and bowls of B and E for 2, 3, 5 and `?`, the curve of G for 6 and the dot of `!`. It recasts the drop shadow where strokes meet. The digits are capital height, to sit beside the X in “32X”. Other characters, such as 0 and 7–9, still come from SRB2. SRB2’s Continue screen, which the cartridge lacks, draws its “Continue?” with SRB2’s own font and lives cross, since [F_ContinueDrawer](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/f_finale.c#L3679-L3790) offers Lua only the character.

#### Title

The winged ring and orange 32X logo fade in on black. The title song starts after the loading wipe. Its percussion hit at 1.517 seconds cues the white flash that reveals the characters and rotating landscape. With music disabled, the title keeps time on its own. The five-step white flash, animated hand, tails, fist and blinks use the 20 Hz title clock. The gestures keep time even when the renderer skips frames. The 32X logo cycles through 64 color steps. A fade to black leads into attract playback.

#### Demos

With rolling demos enabled, 18 seconds of inactivity starts the three 30-second recordings in order. They visit Greenflower Act 1, Techno Hill Act 1 and Special Stage 2. Robots follow their recorded paths. Sonic destroys the cartridge's six Greenflower Crawlas for 800 points and the Techno Hill Spring Shell, collects the same rings and spheres at the same moments and leaves homing afterimages. Without the [character pack](#the-two-add-ons), SRB2’s Sonic takes his place on the same route.

#### Audio

The level pack includes 16 music tracks and jingles with FM, PSG and sampled percussion, and the two packs 69 cartridge sound effects. Events include springs, jumps, rolling, charging, skidding, checkpoints, item pickups and drowning. 32X Sonic has his own jump, roll, dash, skid, homing, gasp and damage sounds. Other characters keep their own sounds. On the converted maps, shared objects such as springs and rings use cartridge sounds for everyone, and SRB2’s jingles play the cartridge’s versions. SRB2’s own maps keep SRB2’s ([shared resources](#shared-resources)). Music keeps the source loops. Where drum hits ring past the loop end, the track plays on into a second pass and the loop starts later by the same amount, so the tails finish instead of cutting off. The loop point also moves past any hit from before the source loop point that still rings there, so no tail repeats at the jump. The final 2.9 milliseconds blend into the loop. Drums pan the cartridge’s linear way, up to twice a centered hit’s level on one side ([`sh2_mixer.s`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/sh2_mixer.s#L174-L192)). Techno Hill 1 keeps its open hi-hat, which the cartridge drops ([intentional changes](#intentional-changes)). The drowning and game-over jingles play once. The 1-up jingle holds for 4 seconds, the cartridge’s [`EXTRALIFETICS`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/doomdef.h#L453) and SRB2’s default, so a short silence follows it as on the cartridge. After a jingle, the level song resumes where it would have reached, as in SRB2. See [intentional changes](#intentional-changes). After a boss, the post-boss song starts [at once](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_enemy.c#L843-L844), without [SRB2’s 1.5-second fade](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_enemy.c#L3804). In the special stages the stage music plays to the end, without SRB2’s switch to the drowning song with 10 seconds left, and time-up plays [the cartridge’s sound](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/st_main.c#L495-L498) instead of [SRB2’s](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_tick.c#L621-L629). For 32X Sonic, the drowning music starts with [12 seconds of air left](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1768-L1772), a second earlier than in SRB2, and the air warnings with 25, 20 and 15 seconds left use [the cartridge’s sound](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1762-L1766). Other characters keep SRB2’s warning, as they keep its air countdown. In split-screen the drowning music’s timing holds for both players.

#### Sound Test

The pack’s Sound Test, unlocked by clearing Techno Hill 3, lists all 16 tracks after SRB2’s own, from a `MUSICDEF` lump the converter writes ([musicdef.py](srb32x/musicdef.py)). The unlock has no page number, so it opens SRB2’s page 1, where SRB2’s own tracks keep their titles and their own conditions, read from `srb32x.dat`. Its Ending and Credits songs ask for condition set 3, SRB2’s game clear, which in the pack is the Techno Hill 3 clear, so they open with the Sound Test. Each 32X title starts with “32X” and says where the cartridge plays the track, from `DMAPINFO`: the act that names it as its music, Boss for the boss acts’ music, Special Stage, and the title, credits, act-clear, 1-up, invincibility, speed shoes, drowning, emerald and game-over songs of its `gameinfo` block. They follow the campaign: the title, the acts in order, the special stage, the credits and the jingles. The scrolling title adds the VGM file’s own track name where it has one, such as “SRB2 BOSS THEME REMIX”. Only Castle Eggman 1, the special stage and the credits name their authors in their VGM tags, so only they credit anyone. The cartridge’s credits list its seven music trackers on one card without saying who arranged which track. One tag misspells NotQuiteHere, which the pack corrects. Another credits John Tay, whom the card lists as Joy Tay; the pack’s Sound Test and tracking card both say John Tay. The 1-up, invincibility, drowning, act-clear, emerald and game-over songs, which play once in the game, stop at their end, as SRB2’s jingles do. The speed shoes loop. Every 32X track is open with the Sound Test, as every act but Castle Eggman 1 comes before Techno Hill 3, and six special stages share one song where SRB2 can tie an entry to only one map. Castle Eggman 1, which only all six emeralds reach, shows `???` until it is cleared, as SRB2’s zone songs do until theirs are.

#### Credits

Eight timed cards use the cartridge artwork, fonts, music and distinct entry and exit fades. [F_Ticker](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/f_main.c#L126-L155) counts each card down from 240, once per pass of the [game loop](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/d_main.c#L548-L568). [I_Update](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marsnew.c#L703-L750) holds each pass for at least two of the 60 Hz frames, but [F_Drawer](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/f_main.c#L166-L245) redraws the whole card every frame and [decompresses](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marsdraw.c#L437-L459) its pictures and title letters each time, so busier cards count more slowly. The pack keeps each card up for the frames it lasts in PicoDrive (`tools/cardtimes.c`):

| Card | Seconds | Card | Seconds |
| --- | ---: | --- | ---: |
| Sonic Robo Blast 32X Staff | 8.0 | Viciious | 10.1 |
| Tracking | 12.1 | Special thanks | 10.1 |
| Saxman | 9.5 | Sonic Team Jr. | 12.2 |
| SSNTails | 12.1 | Emeralds | 8.0 |

The fades keep pace with each card’s count. The last fade holds on black until SRB2 starts its own credits, about 82 seconds after the first card. SRB2 only lets you skip its credits once its [evaluation screen](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/f_finale.c#L1666-L1689) has counted a completed game in `srb32x.dat` ([F_CreditResponder](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/f_finale.c#L1437-L1438)). After the 32X cards, the pack lets the same keys and buttons skip them from the first time: Enter, Space, Escape, Backspace, the left and right mouse buttons and the first three controller buttons. They lead to the evaluation screen, as in SRB2. The last card flashes earned emeralds and dims missing ones. It shows “TRY AGAIN” until all six are collected, then “GOT THEM ALL”.

## Intentional changes

| Area | What changes in SRB2 and why |
| --- | --- |
| Campaign | The Level Select offers the first six acts, Castle Eggman once reached by either route and each special stage once entered ([Campaign and special stages](#campaign-and-special-stages)). The [cartridge’s stage select](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/d_main.c#L698-L722) skips Castle Eggman unless all six emeralds are held, but the title sequence [starts a fresh game](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/d_main.c#L1766) that [clears them](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/g_game.c#L564), so it only offers the first six acts. The pack uses its own save data, `srb32x.dat`. |
| Greenflower secrets | The Act 1 shortcut unlocks for the session and also works on a completed single-player save. The warp uses a normal SRB2 level transition to preserve earned emeralds and progress. The cartridge [starts a new game](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/g_game.c#L641-L648) there, with no emeralds and three lives. The Act 2 message sits just above SRB2’s score counter. |
| Emeralds | The level pack clears extra tokens after emerald six on every map, SRB2’s own included, so SRB2 cannot send the player to a nonexistent seventh stage. Clearing Castle Eggman 1 awards the seventh emerald, which the cartridge does not have. The results card ignores it. |
| Credits | A hidden map keeps the live emerald count available. The converter centers the 224-line cards in SRB2’s 200-line HUD. After the cards, the installed game supplies its own credits and music, which the cartridge lacks, and the pack lets them be skipped there. Extras still opens the regular SRB2 credits directly, with SRB2’s own rules for skipping them. |
| Continues | The cartridge has none, and its [special-stage results](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/in_main.c#L454-L496) show only the ring bonus, a perfect bonus and the score. SRB2 keeps its continues. The results on the converted maps list them with `UseContinues` and in Ultimate mode, but not in other games without a save slot, as [shared resources](#shared-resources) explains. 32X Sonic’s continue icon is his cartridge life face instead of SRB2’s star. |
| Character selection | 32X Sonic is a separate playable character with the ID `sonic32x`. A mirrored standing frame supplies the portrait, and his description follows the layout of SRB2’s own: a summary, his ability and a tip. Other characters retain their own movement and abilities. |
| Camera | Only 32X Sonic in Automatic mode gets the 32X chase view. Manual mode and other characters keep SRB2’s camera. The hook also leaves first person, 2D sections, NiGHTS mode, spectators and scripted cutaways alone. Each split-screen view is handled separately. The camera starts from SRB2’s spawn view and uses its collision handling. Saved preferences stay unchanged. |
| Crushing | Only a moving floor, 3D floor or crusher that closes the gap kills 32X Sonic. On the cartridge, Techno Hill 2 [rechecks the player every tick](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1796-L1797) because the moving planes never clear the flag, so landing standing in any gap under 48 units [kills him](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_change.c#L83-L101) before [the roll check](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1489-L1505) can curl him. The pack leaves that bug out, so a low gap only curls him, as everywhere else. |
| Timing | Movement samples the cartridge’s 30 Hz rules at SRB2’s 35 Hz. Enemy routines run 30 updates per second. Lifts, moving floors, 3D floors, crushers, the boss capsule and scrolling walls follow the cartridge’s 30 Hz schedule but move part of the next step on every SRB2 tic instead of resting one in seven. The converter adds an idle native thinker to each scripted lift, moving floor and crusher sector so that SRB2 interpolates it between tics. Enemies, bosses, projectiles, Flickies, bubbles, goop, the Eggmobile’s wreck pods, the shattered guard shield, monitor icons and the exit sign take their steps and keep their positions on the same schedule, but SRB2 draws each where its cartridge path was one SRB2 tic earlier, so they move on every tic too, and SRB2 interpolates them between tics at higher frame rates. The player can start moving without waiting through the cartridge’s full level intro. |
| Title demos | To limit drift, the converted controller recordings use captured player and camera tracks. Only attract playback corrects position, orientation and animation, replays the recorded robot movement, kills and pickups, and suppresses incidental damage, skid dust and splashes. Normal gameplay gets no replay assistance. SRB2 resumes its usual intro cycle after the third demo. |
| Rendering | The [SRB2 sky renderer](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/r_plane.c#L637-L668) samples one texture. The pack switches between compositions of shared patches as the camera crosses each pixel boundary. At 90° field of view, a quarter turn scrolls 256 source pixels in Greenflower and 320 in Techno Hill. SRB2 curves the sky where the cartridge scrolls flat layers, so landmarks near the edges can shift. Both split-screen views use the primary camera’s sky. Animated walls and flats use five SRB2 ticks per frame, the closest whole-tick match to four cartridge ticks. Heights outside the outdoor sector range use the nearest available composition. Techno Hill falls back to ordered dithering when the OpenGL color effect is inactive. Pool colormaps approximate the cartridge’s palette shifts. SRB2 keeps its own menus and HUD layout. |
| Music after jingles | After the 1-up, invincibility and speed shoes jingles, the level song resumes at its old position plus the time the jingle took, fading in over a second, as in [SRB2](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/s_sound.c#L2088-L2103). The cartridge’s [`P_RestoreMusic`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L144-L160) starts the level song over from the top ([`S_StartSong`](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marssound.c#L654-L726)). The pack keeps SRB2’s resume because hearing the song restart after every jingle is annoying. |
| Breakable walls | The cartridge has only Sonic, and only spinning opens a wall. SRB2’s Knuckles, Amy, Fang and Metal Sonic, and super forms, also open the walls as they would open SRB2’s own breakable walls, as described under [breakable walls](#breakable-walls). Requiring them to roll would make no sense for characters SRB2 lets break walls their own way. 32X Sonic keeps the cartridge rule. |
| Techno Hill 1 hi-hat | Techno Hill 1’s song calls an open hi-hat on every off-beat from 14 seconds in. The cartridge never plays it: the sample is MS ADPCM with a 50-byte format chunk, and the mixer accepts only PCM and IMA ADPCM with the data chunk in the [first 60 bytes](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/marssound.c#L1088-L1146). Every other drum is IMA ADPCM, so this looks like an export slip. In PicoDrive the hits reach the SH-2 and stay silent, and the same sample re-encoded as IMA ADPCM plays. The pack plays it at the song’s volume, like the other drums. |
| Audio | The 16 tracks and jingles use seekable stereo Vorbis at 44.1 kHz by default. [Optional Opus music](README.md#rebuild) runs at 48 kHz. Both builds use Vorbis for the 1-up **Sound** setting and PCM for other effects. |

## Intentional omissions

### Greenflower Act 2 spikes

MAP02 contains 165 placements of object type 523. The [32X loader](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_mobj.c#L517-L555) skips types missing from the [cartridge object table](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/info.c). [SRB2 recognizes 523 as a spike](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/info.c#L8061-L8063), so the converter omits these placements from MAPX2. They are map objects, independent of the [inactive linedef specials](#inactive-linedef-specials).

### Other unused objects

The cartridge skips nine emblem placements across Techno Hill and Castle Eggman, a gold Whirlwind monitor and an Eggman monitor in Greenflower Act 2, and 20 polyobject markers in Techno Hill Act 2. The converter omits these placements as well.

### Hardware rendering tricks

The pack does not reproduce live scanline palette changes or the cartridge’s dynamic floor visibility system. It uses the composed skies and SRB2 water volumes described above.

### Gameplay systems left to SRB2

SRB2 handles world collision, platforms that move both planes together, ordinary homing target selection and visibility checks, pickups, checkpoint activation, rewards, damage, most shield contacts, projectile impacts, laser collision and level exits.

### The special-stage extra life

After every special stage, the [cartridge’s results](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/in_main.c#L104-L107) add one life, whatever the score. The comment there says the lives earned with 50,000 points were meant. The pack leaves that extra life out. During play the cartridge [checks for a 50,000-point mark before it adds the points](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L708-L719), so it never awards one. Only the [act tally](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/st_inter.c#L235-L240) does. SRB2 awards that life as soon as the score passes the mark, so the pack takes it back from 32X Sonic in the same tic, with its jingle. The tally still awards it, as in SRB2. Other characters keep SRB2’s 50,000-point lives.

### Hits while invincible or flashing

The cartridge’s [P_DamageMobj resets the player before it checks for invincibility or flashing](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_inter.c#L699-L711). Each touch of a hazard in that time still uncurls 32X Sonic and ends a jump, a homing attack or a chain grab. A spike floor would do that on every tick. The pack leaves this out, and SRB2 ignores those touches.

### A bundled copy of the SRB2 credits

The native credits destination follows the installed version of the game.

### Inactive linedef specials

Techno Hill 2 and Castle Eggman 1 retain nine PC map actions across **55 lines**. SRB32X v0.2a has no handlers for these actions. The converter preserves the lines and tags and sets each action to zero. Restoring the PC behavior would add forces, sounds and moving or breakable geometry absent from the cartridge.

| Map | 32X byte | Lines | SRB2 action | Purpose in the PC map |
| --- | ---: | ---: | ---: | --- |
| Techno Hill 2 | 1 | 3 | 513 | Scroll the ceiling texture without moving the ceiling. |
| Techno Hill 2 | 20 | 12 | 20 | Mark the first line of a polyobject, a group of walls that can move together. |
| Techno Hill 2 | 22 | 4 | 22 | Supply extra settings for polyobjects 78–81. |
| Techno Hill 2 | 32 | 4 | 544 | Push the player horizontally along a current. |
| Techno Hill 2 | 34 | 4 | 546 | Push the player downward in a current. |
| Techno Hill 2 | 158 | 13 | 414 | Play a sound on a trigger. The PC lines reference `DSS3K58`, `DSS3K81` and `DSS3K8F`. |
| Techno Hill 2 | 226 | 6 | 482 | Move a polyobject 128 units along the line direction. |
| Techno Hill 2 | 227 | 8 | 483 | Override a polyobject’s current movement with a 256-unit move. |
| Castle Eggman 1 | 252 | 1 | 252 | Create a block in sector tag 64 that shatters when hit from below. This is separate from the 32X roll-through walls using 254. |

Another **16 lines in Techno Hill 2** use byte 140, which corresponds to PC wall transparency action 908 (10% opacity). No sector in the map has their tag, 255. The converter sets these actions to zero as well.

#### How to check the mapping

The [32X map format](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/doomdata.h#L47-L52) gives the special one byte. For these leftover actions, the PC number modulo 256 gives the stored value. For example, 414 becomes 158. **This rule only identifies these remnants.** The port also assigns new numbers to working actions such as the camera focus trigger.

- Compare the supplied ROM’s MAP05 to MAP05 in SRB2 2.2.15’s `zones.pk3`. Of the 54 Techno Hill 2 lines in the table, 49 match both endpoints after adding one of three offsets to the PC coordinates, `(8192, 2048)`, `(8512, 3776)` or `(10720, 1408)`. Four more match after rotating and moving a control sector with `(x, y) → (y + 12672, −x − 3232)`. The remaining current, zero-based line 4840, has one moved endpoint. Its length, texture offsets and shared tag with the ceiling scroll and downward current support the identification.
- Castle Eggman MAP10 line 2609 matches Forest Fortress MAP32 line 2611 in endpoints, flags, action and tag. The [SRB2 binary map loader](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_setup.c#L5051-L5094) interprets its flag `0x40` as requiring a hit from below.
- Check what the cartridge actually runs in the v0.2a [level setup](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_spec.c#L1674-L1847), [trigger handlers](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_spec.c#L473-L662) and [wall collision code](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_slide.c#L194-L241). The converter recognizes these inactive IDs only on the audited maps. Unrecognized IDs still produce warnings.

#### Other unused actions in the source maps

Of the 19,646 linedefs across all 14 maps, 658 have a nonzero special. In addition to the **71** actions cleared above, **66** have no effect on the 32X for the following reasons. The converter applies the standard mappings to these 66 lines.

##### 61 lack a target sector

The [32X sector lookup](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_spec.c#L389-L396) finds no matching tag for these solid floors (100), water volumes (120), solid platforms (170), bobbing platforms (179), scrolling floors (250) and conveyors (251).

##### Four Techno Hill 2 triggers have no caller

No [executor call](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_spec.c#L621-L750) supplies tag 255 to these repeatable triggers (230). Their control sectors contain only the inactive sound and polyobject actions listed above.

##### One Techno Hill 1 line lacks a handler

Line 1200 uses special 101, a solid 3D floor without a shadow in SRB2. The cartridge has no setup case for it. Its sector tag 137 is also absent. It is counted once.

#### Linedefs by map

Techno Hill 1 also defines the same solid floor twice. Lines 3943 and 4098 both use control sector 586 and target tag 77. The cartridge processes both, so this duplicate is separate from the unused actions.

<details>
<summary>All 137 unused actions by source map and zero-based linedef number</summary>

These checks cover missing handlers, targets and trigger sources. They do not establish whether a player can reach every remaining trigger.

| Source map | 32X byte | Reason | Linedef numbers |
| --- | ---: | --- | --- |
| MAP04 · Techno Hill 1 | 101 | No handler or target | 1200 |
| MAP04 · Techno Hill 1 | 100 | No target sector | 4028, 4040 |
| MAP05 · Techno Hill 2 | 1 | Cleared by converter | 219, 1300, 3822 |
| MAP05 · Techno Hill 2 | 20 | Cleared by converter | 1134, 2521, 2585, 2764, 2860, 2963, 2997, 3245, 4117, 4278, 5682, 5700 |
| MAP05 · Techno Hill 2 | 22 | Cleared by converter | 2760, 2769, 2993, 2996 |
| MAP05 · Techno Hill 2 | 32 | Cleared by converter | 1436, 1991, 2515, 4840 |
| MAP05 · Techno Hill 2 | 34 | Cleared by converter | 2114, 2194, 3204, 5058 |
| MAP05 · Techno Hill 2 | 140 | Cleared by converter | 650, 1339, 1570, 1614, 1736, 1738, 1742, 1754, 2075, 2094, 2128, 2131, 2133, 2977, 4531, 5346 |
| MAP05 · Techno Hill 2 | 158 | Cleared by converter | 629, 2119, 2855, 2945, 2952, 2953, 2964, 2965, 2980, 2984, 2985, 4579, 5093 |
| MAP05 · Techno Hill 2 | 226 | Cleared by converter | 387, 1608, 1612, 1624, 4248, 4449 |
| MAP05 · Techno Hill 2 | 227 | Cleared by converter | 2839, 2960, 2961, 2973, 2974, 2981, 2982, 2986 |
| MAP05 · Techno Hill 2 | 100 | No target sector | 131, 2387, 5673 |
| MAP05 · Techno Hill 2 | 120 | No target sector | 541, 845, 857, 2315, 3169, 3228, 3971, 3973 |
| MAP05 · Techno Hill 2 | 250 | No target sector | 1194, 1383, 2252 |
| MAP05 · Techno Hill 2 | 251 | No target sector | 949, 1965 |
| MAP05 · Techno Hill 2 | 230 | No caller | 2962, 2975, 2978, 2983 |
| MAP10 · Castle Eggman 1 | 252 | Cleared by converter | 2609 |
| MAP10 · Castle Eggman 1 | 100 | No target sector | 4020 |
| MAP10 · Castle Eggman 1 | 120 | No target sector | 860 |
| MAP62 · Special Stage 3 | 120 | No target sector | 17 |
| MAP64 · Special Stage 5 | 120 | No target sector | 13, 14, 15, 60, 61, 62, 80, 81, 82 |
| MAP64 · Special Stage 5 | 179 | No target sector | 24, 28, 32, 36, 40, 63, 67, 71, 75 |
| MAP65 · Special Stage 6 | 100 | No target sector | 52, 146, 147, 222, 223, 242 |
| MAP65 · Special Stage 6 | 170 | No target sector | 60, 105, 109, 117, 130, 136, 144, 157, 158, 164, 187, 197, 202, 210, 236, 254 |

</details>

## Known gaps and verification

### Possible differences

Collision timing, random enemy choices, boss sequences, audio mixing and lighting can differ from hardware. The cartridge keeps its score from one attract demo to the next. Here each demo starts from zero.

These differences are known:

- SRB2 draws its own score tally, with its time bonus thresholds, perfect bonus, counting speed and sounds.
- Record Attack opens on the first map SRB2 can list, its own Greenflower 1 ([M_TimeAttack](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/m_menu.c#L10090-L10093)), shown as “???” until `srb32x.dat` has visited it. Start plays that map. Pick a 32X act in the level list first. Lua cannot set the menu’s map.
- At game over, SRB2 [fades the level song out for 1.96 seconds](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_inter.c#L2719-L2720) before the game-over song. The cartridge [keeps it playing for 2 seconds](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1651-L1656) and then switches.
- When the last sphere is collected, SRB2 also plays [its own emerald sound](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_user.c#L329) over the cartridge’s emerald jingle. It has no origin, so Lua cannot stop it, and the cartridge plays only the jingle.
- A solid middle texture lets an object the cartridge moves by momentum through only where it fits between the floors and ceilings on both sides. One that the cartridge would lift up a step of up to 24 units while crossing stops at the texture, and one that crosses takes the floor under its center, not the higher of the two, until it is clear of the line. See [Fences and glass](#fences-and-glass).
- SRB2 still darkens surfaces with distance and adds its fake contrast to straight walls, so nearby surfaces look brighter than on the cartridge and distant ones darker. See [Lighting](#lighting).
- The credit card durations come from PicoDrive 2.05. The demo’s About screen names PicoDrive 2.04 and JGenesis 0.10. Real hardware and other emulators may draw the busier cards at a different speed. The emerald card was measured with “TRY AGAIN”.
- The cartridge skips walls it considers too far away to matter. It skips two-sided middle walls [beyond 1536 units, or 768 with line flag 256](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase1.c#L351), and the 3,454 lines with flag 32 [beyond 2048 units](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase1.c#L811). SRB2 has no such distance limit, so it draws fences, grates and far walls where the cartridge shows what lies behind them. Hiding them would take a per-view texture swap that a netgame or split screen cannot share.
- The cartridge also [skips the 472 lines with flag 128](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/r_phase1.c#L808) unless the view is underwater. 463 lie entirely below an opaque water surface. SRB2 also draws the other nine above the water, in Greenflower 2 line 723 and Techno Hill 1 lines 144, 321, 349, 1198, 2118, 2775, 3799 and 4111.
- A height-swapping 3D floor is a solid block in SRB2 with the cartridge’s side texture. Its silhouette from above and below can differ from the cartridge’s raised or lowered sector. SRB2 also draws a side on the 30 lines between two different 3D floors, where the cartridge draws none.
- Conveyors check the sectors under the player’s center and four corners. The cartridge checks the sectors on both sides of every line his box crosses, then his center. They agree everywhere except a 20-by-12-unit patch of Techno Hill 2 where an eastbound and a southbound belt meet beside a wall (sector 111, near x 8580, y −1880): the cartridge carries east there and the add-on south.
- When a belt pins Sonic against a wall, the cartridge [adds the carry to his momentum and takes it off after the move](https://github.com/SSNTails/d32xr/blob/d9e76715af394740827d8874be7715b72caad4a5/p_user.c#L1897-L1899), which leaves him with backward momentum. Jumping or stepping off there throws him back. The add-on carries him separately, so he jumps straight up.
- Lifts, moving floors, 3D floors and crushers keep the cartridge’s 30 Hz schedule but move on every SRB2 tic, along the straight line between the heights of the surrounding cartridge ticks. Every seventh tic they match the cartridge exactly. An end of travel that the cartridge reaches between SRB2 tics shows up to one slow end step short. SRB2 also crushes enemies under them. The cartridge only checks players.
- Enemies, bosses and the other objects the cartridge moves still take their steps on cartridge ticks, and every contact, sight check, homing target and kill uses the position that step gives. Only while SRB2 draws, between one tic’s last hook and the next tic, does each stand on the straight line from its position before its latest step to the position after it, where the cartridge path was one SRB2 tic earlier. It moves 30/35 of a step on every tic and is drawn exactly at its cartridge position on the tic without a cartridge tick. The sprite trails its hitbox by up to 30/35 of a step, for example 14 units for a red Buzz Bomber. Walkers that the cartridge moves only on some ticks, such as the blue Crawla every fourth tick, still advance in steps, now spread over one tic. A walker on the floor before and after its step is drawn on the floor where it is drawn, so it climbs a ledge at once, and a jump of more than 256 units in one step is drawn as it happens. The Facestabber’s jet and the bosses’ exhaust are drawn with their owner’s offset. Spilled rings move on every tic with SRB2’s own physics, as before.

### Renderer switches

SRB2 can pause on the first switch to OpenGL, especially while it builds the palette lookup table. The title, Greenflower and Special Stages 1 and 3 use preconverted sky patches so the renderer can skip decoding a full panorama from PNG. Each renderer also builds moving skies as the camera reaches new heights, which can cause brief stutters even after the switch. The converter skips the parts of each layer that are always hidden. Castle Eggman and Special Stages 4 and 5 reuse the identical halves of their panoramas. Castle Eggman adds four lightning compositions for each height. SRB2 builds each one the first time a strike shows it.

### Shared resources

With either pack loaded, SRB2’s own maps and other add-ons’ maps keep SRB2’s graphics, sounds, music and object behavior. The level pack recognizes its maps by the `Lua.X32Map` and `Lua.X32Number` keys in their level headers ([maps.lua](srb32x/maps.lua)), so a later add-on that moves the special-stage range does not make its own maps count as 32X ones. The character pack replaces no SRB2 resource.

- **Sprites.** The cartridge’s versions of 40 SRB2 sprites, such as monitors, bubbles, explosions and lasers, have private names (`SHARED_SPRITES` in [art.py](srb32x/art.py)). On the converted maps [separate.lua](srb32x/separate.lua) draws each object showing one of those frames with the copy after the last thinker, and gives it SRB2’s sprite back before the next tic, so scripts and states only ever see SRB2’s.
- **Music.** Every track and jingle is an `O_32…` lump, and the pack’s [Sound Test](#sound-test) entries name only those, so SRB2’s own entries keep their titles. On the converted maps and their results, separate.lua plays the cartridge’s 1-up, speed shoes, invincibility, drowning, game-over and act-clear jingles when SRB2 asks for its own by name. While MAPXT is the title map, the title song is the cartridge’s.
- **Sound effects.** Every effect is a private `DSX32…` sound with the singular, priority, flags and caption of the SRB2 sound it stands in for. While a converted map runs, SRB2’s object types name the copies as their sounds, and SRB2 gets its own back on any other map. A sound the engine starts by number from an object or a sector on a converted map is stopped and its copy started from the same origin within the tic.
- **HUD.** The cartridge’s interface graphics have private names, and [hud.lua](srb32x/hud.lua) draws them only on the converted maps (see [Interface](#interface)).

SRB2 leaves no way to separate the rest:

- The 1-up **Sound** setting plays `sfx_oneup` [without an origin](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/p_user.c#L1571-L1585), which Lua can neither find nor [stop](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/s_sound.c#L387-L410). The pack’s `DSONEUP` therefore replaces SRB2’s everywhere.
- The Game Over slide `SLIDGAME` and `SLIDOVER` is drawn by [ST_overlayDrawer](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/st_stuff.c#L2721-L2758), which has no `hud.disable` item, so the cartridge’s replaces SRB2’s everywhere.
- On the converted maps the results’ tally and cha-ching sounds start [without an origin](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/y_inter.c#L1092-L1106) and stay SRB2’s own, as do SRB2’s Continue screen and its “Continue?” lettering.
- SRB2’s special-stage results list the continues whenever [continuesInSession](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/doomstat.h#L550) holds, which includes any single-player game without a save slot. Lua cannot read the save slot, so the cartridge-style results on the converted maps list them only with `UseContinues` or in Ultimate mode.
- In gametypes other than single player and Co-op on the converted maps, SRB2’s own HUD and results appear, with SRB2’s graphics.
- Private names start with `X32`, `DSX32` or `O_32`, and the sprites with `X`. Another add-on that uses the same names replaces or is replaced by the pack’s, by load order.

The level pack’s main configuration applies to all play while it is loaded, as is usual for a level pack that replaces the campaign:

- `GameData = srb32x.dat` [moves](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/deh_soc.c#L3907-L3940) records, emblems, unlocks, visited maps, Record Attack replays and the save slots (`srb32x1.ssg` and so on) away from SRB2’s `gamedata.dat`. This also applies in SRB2’s own levels.
- The level pack replaces SRB2’s unlockables, condition sets and extra emblems with its own for the session, which only `GameData` [allows](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/dehacked.c#L551-L578). Clearing Greenflower 3 unlocks Record Attack and with it Marathon Run, clearing Techno Hill 3 the Sound Test, and completing the game the Level Select and Play Credits. Seven more unlocks, kept out of the menus, open Castle Eggman and the special stages once visited. Fang, Amy and Metal Sonic need no unlock. NiGHTS Mode, the warps and the emblem rewards that ask for SRB2’s own zones are gone.
- `SPStage_Start = X1` makes Start Game and Marathon begin at Greenflower 1 of the 32X campaign. The pack’s Level Select leaves out SRB2’s own levels, which remain reachable from Record Attack, a completed save slot’s level select and the `map` command.
- `SStage_Start = Y0` and `SMPStage_Start = Y0` make MAPY0–Y5 SRB2’s special stages. SRB2’s own MAP50–57 and MAP60–66 stop counting as special stages, and a token collected in SRB2’s own levels or another add-on’s [leads to a 32X special stage](https://github.com/STJr/SRB2/blob/SRB2_release_2.2.15/src/g_game.c#L4101-L4117). Lua cannot change these ranges.
- `TitleMap`, the title pictures and scrolling, and the three attract demos replace SRB2’s title.
- It leaves the intro, the tutorial, SRB2’s ending and its credits list alone. The credit-skip keys from [Credits](#credits) only skip the credits that follow the 32X cards.

Player movement in SRB2’s levels is unchanged. The character pack sets none of these.

### Test coverage

The [offscreen suite](CONTRIBUTING.md#running-srb2-checks) checks complete animation cycles, all five sign exits, both bosses, camera modes and setpieces. It follows all three title demos tick by tick, with their recorded robot paths, kills and pickups, and checks for a return to the title after each one. Each special-stage test supplies all but the last sphere and verifies the final pickup, timer, award and music, and two stages also run out of time. The music checks cover the boss, post-boss, invincibility, speed shoes, 1-up, drowning, game-over and credits songs. The credits test covers every card, fade and emerald combination. The route check follows both endings of Techno Hill 3, including through a special stage, and the seventh emerald from Castle Eggman 1. The token check runs in SRB2’s own levels with six and seven emeralds and follows special stages entered with and without an act, with and without the character pack. The credit-skip check presses Enter in SRB2’s credits. The demo check follows recorded routes, and the pose and object checks set object states. Those test presentation rather than behavior. Behavior checks drive 32X Sonic with real input through damage, death, drowning, extra lives, shields, homing, grab chains, rolling, landings, ceiling bumps, water skips, SRB2’s physics fallback, rebounds off enemies, bosses and shields, the spindash and its dust, spring locks, homing into springs, object momentum, token entry, the tally and saving. The save test picks a slot through SRB2’s own menus, clears Greenflower 1 and its special stage, then loads the slot in a new session and checks the act, lives, score, emerald and the add-on’s own save files. The level-select check clears the game through SRB2’s menus and walks the Level Select through every column of Castle Eggman’s row and both special-stage rows. It must find exactly the pack’s five rows, with Castle Eggman and each special stage locked. After the Greenflower 1 shortcut from a completed save, or after Special Stage 1 and a six-emerald Techno Hill 3 clear, Castle Eggman, and only the stage entered, must start from it. The Sound Test check unlocks it with a new game that clears Techno Hill 3, then plays every 32X entry through SRB2’s menus, before and after a second new game clears Castle Eggman 1. The Record Attack check opens SRB2’s menus in four sessions: before the unlock, through a new game that clears Greenflower 3, and in Record Attack runs of Greenflower 1 with 32X Sonic and stock Sonic, each with its replay. The `stock` check replays one input for Sonic, Tails and Knuckles in Greenflower 1 with both packs, with each pack alone and with none, and in MAPX1 with both packs, with the level pack alone and with its maps alone, and requires the same player on every tic. The `isolation` check runs SRB2’s own Greenflower 1, Techno Hill 1 and Deep Sea 1, their results and SRB2’s credits with both packs, with each alone and with none. It requires every session to match the one without packs on every tic: each object’s type, state, sprite, frame, position and flags, the player, the music and the HUD items, as well as SRB2’s object, state and sound tables, five screenshots, no added sound playing, and Enter not skipping SRB2’s credits. The `opengl` check runs SRB2’s OpenGL renderer offscreen on macOS and requires the floor polygons it builds to cover every sector of every converted map. The `fences` check moves turret lasers, Buzz Bombers and Crawlas across every solid middle texture in Greenflower 1, Techno Hill 2 and Castle Eggman 1 and fires lasers through the Techno Hill 2 glass. The `-vanilla` cases run 15 of 32X Sonic’s checks with only the character pack in SRB2’s own Greenflower 1 and fail on any Lua warning, the `-reversed` cases load the character pack first, and `demos-levels` plays the title demos without it. Netgames with the character pack alone remain unverified. Full campaign completion on every route and multiplayer playthroughs remain unverified. These checks cover Amy and Fang only at the breakable walls, Metal Sonic not at all, and bots only at the boss capsule. Marathon Run and a client joining a netgame are unverified.
