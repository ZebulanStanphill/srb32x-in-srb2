-- The converter prepends the next open floor/ceiling for each breakable
-- line. Several lines can lead to one wall, so check its current height.
local F = FRACUNIT
local walls, bysector, outer, button, trap, rise, pressed
-- maps.lua loads first and sets x32level.
local level = x32level
local campaign = level.act

-- P_SetupLevel runs two tics of thinkers before MapLoad, so forget the
-- old level's capsule when a reload or a map change starts.
addHook("MapChange",function()
    outer,button,trap,rise,pressed = nil,nil,nil,nil,nil
end)
-- The map's breakable walls, by line and by the sector each one opens.
local function load()
    walls,bysector = breakables[x32level.slot()],nil
    if not walls then return end
    bysector = {}
    for _,wall in pairs(walls) do bysector[wall[1]] = wall end
end
addHook("MapLoad",function()
    load()
    outer,button,trap,rise,pressed = nil,nil,nil,nil,nil
    if not (level.act(3) or level.act(6)) then return end
    for sec in sectors.iterate do
        if sec.tag == 254 then outer = sec end
        if sec.tag == 255 then button = sec end
    end
    for mo in mobjs.iterate() do
        if mo.type == MT_EGGTRAP then trap = mo break end
    end
end)

local function open(mo,wall)
    local sec, height = sectors[wall[1]],wall[3]*F
    if wall[2] then
        if sec.ceilingheight >= height then return end
        sec.ceilingheight = height
    else
        if sec.floorheight <= height then return end
        sec.floorheight = height
    end
    S_StartSound(mo,sfx_s3k59)
    for i=1,8 do
        local piece = P_SpawnMobjFromMobj(mo,mo.momx,mo.momy,i*8*F,MT_GFZDEBRIS)
        P_InstaThrust(piece,P_RandomByte()<<24,P_RandomRange(2,7)*F)
        piece.momz, piece.fuse = P_RandomRange(3,9)*F,TICRATE
    end
end

-- The cartridge opens a wall for any spinning player at any height
-- (p_slide.c SL_CheckLine), the only rule 32X Sonic follows. SRB2's
-- characters also open one as SRB2's own "Normal" bustable block (p_user.c
-- P_PlayerCanBust, BT_REGULAR), with its height rules for the block
-- between the wall's two heights (P_CheckBustableBlocks). Knuckles opens
-- it by touch, Amy with her hammer and twin spin, Fang by bouncing onto
-- it, and super forms and Metal Sonic's dash mode by touch.
local function strong(p)
    return p.charflags & SF_CANBUSTWALLS or p.powers[pw_super] or p.pflags & PF_DRILLING
        or p.powers[pw_strong] & (STR_WALL|STR_FLOOR|STR_CEILING|STR_DASH)
end
local function reaches(p,mo,wall)
    local sec, height = sectors[wall[1]],wall[3]*F
    local bottom, top = height, sec.floorheight
    if wall[2] then bottom,top = sec.ceilingheight,height end
    local floor, ceiling = p.powers[pw_strong] & STR_FLOOR, p.powers[pw_strong] & STR_CEILING
    if floor and not ceiling and mo.z < bottom then return false end
    if ceiling and not floor and mo.z+mo.height > top then return false end
    if floor or ceiling then top,bottom = top-mo.momz,bottom-mo.momz end
    return mo.z < top and mo.z+mo.height >= bottom
end

-- SRB2 looks one move ahead, as this hook does, unless the player has
-- only floor or ceiling powers.
local function ahead(p)
    return p.charflags & SF_CANBUSTWALLS or p.powers[pw_strong] & STR_WALL
        or not (p.powers[pw_strong] & (STR_FLOOR|STR_CEILING))
end
addHook("MobjLineCollide",function(mo,line)
    if gamestate != GS_LEVEL or not walls or not mo.player then return end
    local wall = walls[#line]
    if not wall then return end
    local p = mo.player
    if p.pflags & PF_SPINNING
    or mo.skin != "sonic32x" and strong(p) and ahead(p) and reaches(p,mo,wall) then
        open(mo,wall)
    end
end,MT_PLAYER)

-- Those powers also open a wall from above or below, where SRB2 checks the
-- sectors the player touches. Sample his middle and corners.
addHook("PlayerThink",function(p)
    local mo = p.mo
    if not (bysector and mo and mo.valid) or mo.skin == "sonic32x" or p.spectator
    or not (p.powers[pw_strong] & (STR_FLOOR|STR_CEILING)) then return end
    local r = mo.radius
    for _,at in ipairs({{0,0},{-r,-r},{-r,r},{r,-r},{r,r}}) do
        local wall = bysector[#R_PointInSubsector(mo.x+at[1],mo.y+at[2]).sector]
        if wall and reaches(p,mo,wall) then
            open(mo,wall)
            return
        end
    end
end)

-- The 32X arenas contain a sector-built capsule. Raise its shell 128
-- units and its button 16 higher. The water in GFZ must stop at the rim.
local function victory(mo)
    if not (button and outer) or rise != nil then return end
    button.floorpic, outer.floorpic = "XF106","XF105"
    for _,sec in ipairs({button,outer}) do
        for floor in sec.ffloors() do
            floor.fofflags = $ & ~FOF_EXISTS
        end
    end
    rise = {base=outer.floorheight,tick=(leveltime-1)*30/TICRATE}
    button.floorheight = rise.base+16*F
end
addHook("BossDeath",victory,MT_EGGMOBILE)
addHook("BossDeath",victory,MT_EGGMOBILE2)

-- p_base.c advances the capsule's counter from 1 through 60 and then
-- back to 0. Every fourth count, including 0, releases one animal and
-- an explosion on the opposite side. SRB2's own dead-trap fuse instead
-- emits three pairs per tic, so leave the map marker alive.
local animals = {MT_FLICKY_01,MT_FLICKY_02,MT_FLICKY_03,MT_FLICKY_12}
local function release()
    local elapsed = leveltime-pressed.start
    local t = elapsed*30/TICRATE
    if t > 60 or t == (elapsed-1)*30/TICRATE then return end
    if t <= 4 then button.floorheight = $-2*F end
    if (t+1)%4 and t != 60 then return end
    local radius = (48+(P_RandomByte()&63))*F
    trap.angle = $+P_RandomByte()*ANG1
    local dx,dy = FixedMul(radius,cos(trap.angle)),FixedMul(radius,sin(trap.angle))
    local z = button.floorheight-80*F
    P_SpawnMobj(trap.x-dx,trap.y-dy,z+(P_RandomByte()&31)*F,MT_EXPLODE)
    local kind = animals[P_RandomKey(4)+1]
    local animal = P_SpawnMobj(trap.x+dx,trap.y+dy,z+(P_RandomByte()&31)*F,kind)
    local rescuer = pressed.rescuer
    if rescuer.valid then animal.target = rescuer end
    S_StartSound(trap,sfx_pop)
end

addHook("ThinkFrame",function()
    if rise == nil then return end
    if pressed then
        if trap and trap.valid then release() end
        return
    end
    -- 2 units per cartridge tick, moved a little on every SRB2 tic: the
    -- part of the next tick's rise that the 30 Hz clock has reached.
    if outer.floorheight < rise.base+128*F then
        local t = leveltime*30
        local height = rise.base+min(128*F,2*F*(t/TICRATE-rise.tick)+2*F*(t%TICRATE)/TICRATE)
        outer.floorheight = height
        button.floorheight = height+16*F
        return
    end
    -- The cartridge has one player (its p_user.c:1135-1190). SRB2's own
    -- capsule ignores bots and lets the player who presses it exit
    -- everyone (SRB2 p_spec.c:4391, 4416-4423), or the level would wait
    -- for the others under the default playersforexit.
    for p in players.iterate do
        local mo = p.mo
        if not mo or not mo.valid or not mo.health or p.spectator or p.bot then continue end
        if mo.subsector.sector != button or mo.z != button.floorheight then continue end
        pressed = {start=leveltime,rescuer=mo}
        outer.floorheight = $-(level.act(3) and 64 or 80)*F
        -- Re-anchor the exposed lower texture as the cartridge does
        -- with ML_DONTPEGBOTTOM and a 96-unit offset from the ceiling.
        for line in lines.iterate do
            if line.frontsector == outer and line.backsector then
                line.backside.rowoffset = line.backsector.ceilingheight-outer.floorheight+96*F
            end
        end
        for other in players.iterate do P_DoPlayerExit(other,true) end
        break
    end
end)

-- p_spec.c T_ScrollTex: special 249 lines add the first tagged sector's
-- floor (X) and ceiling (Y) height to their front offsets every 30 Hz
-- tick. The cartridge keeps 12-bit offsets, so wrap them the same way.
-- The cartridge offsets advance on cartridge ticks. Between them, each
-- wall shows the part of the next tick's scroll that the 30 Hz clock has
-- reached, so it moves on every SRB2 tic instead of resting one in seven.
local scrolling
local function wrap(n) return ((n & 4095) ^^ 2048) - 2048 end
local scrolled = -1
addHook("MapLoad",function()
    scrolling, scrolled = nil, -1
    local list = wallscrollers[x32level.slot()]
    if not list then return end
    scrolling = {}
    for _,i in ipairs(list) do
        local line = lines[i]
        for sec in sectors.iterate do
            if sec.tag == line.tag then
                local side = line.frontside
                table.insert(scrolling,{side,sec,side.textureoffset/F,side.rowoffset/F})
                break
            end
        end
    end
end)
addHook("NetVars",function(net) scrolling, scrolled = net(scrolling), net(scrolled) end)
-- P_SetupLevel runs two tics of thinkers before MapLoad. Title demos
-- load levels without MapChange, but every level restarts leveltime.
addHook("MapChange",function() scrolling, scrolled = nil, -1 end)
addHook("ThinkFrame",function()
    if leveltime <= scrolled then scrolling = nil end
    scrolled = leveltime
    if not scrolling then return end
    local tick = leveltime*30/TICRATE != (leveltime-1)*30/TICRATE
    local r = leveltime*30%TICRATE
    for _,entry in ipairs(scrolling) do
        local side,control = entry[1],entry[2]
        local x,y = control.floorheight/F,control.ceilingheight/F
        if tick then
            if x then entry[3] = wrap(entry[3]+x) end
            if y then entry[4] = wrap(entry[4]+y) end
        end
        side.textureoffset = entry[3]*F+x*F/TICRATE*r
        side.rowoffset = entry[4]*F+y*F/TICRATE*r
    end
end)

-- p_user.c P_CheckConveyors carries only players, and only with no
-- vertical momentum. It checks each touching sector and then the center:
-- a belt floor at the player's height, or a belt 3D floor's top. The
-- last match adds twice the line's dx/dy per 30 Hz tick for one move,
-- and P_PlayerThink removes it again, so no belt speed carries over.
-- SRB2's own carry would also move other objects and ramp up slowly.
local function belt(map, sec, z, found)
    for rover in sec.ffloors() do
        local v = map[#rover.sector]
        if v and rover.topheight == z then found = v end
    end
    local v = map[#sec]
    if v and sec.floorheight == z then found = v end
    return found
end
addHook("PreThinkFrame",function()
    if gamestate != GS_LEVEL then return end
    local map = conveyors[x32level.slot()]
    if not map then return end
    for p in players.iterate do
        local mo = p.mo
        if p.spectator or not (mo and mo.valid and mo.health) or mo.momz then continue end
        local r, found = mo.radius
        for i = 0,3 do
            local x,y = mo.x+(i&1 and r or -r),mo.y+(i&2 and r or -r)
            found = belt(map,R_PointInSubsector(x,y).sector,mo.z,found)
        end
        found = belt(map,mo.subsector.sector,mo.z,found)
        if not found then continue end
        local dx,dy = found[1]*F*30/TICRATE,found[2]*F*30/TICRATE
        if not P_TryMove(mo,mo.x+dx,mo.y+dy,true) then
            -- Slide along a wall, as the cartridge's momentum would.
            if not (dx and P_TryMove(mo,mo.x+dx,mo.y,true)) and dy then
                P_TryMove(mo,mo.x,mo.y+dy,true)
            end
        end
    end
end)

-- SRB2 skips MapLoad for clients joining from a net save. Send the
-- capsule and wall state with the save. The wall list is static.
addHook("NetVars",function(net)
    outer,button,trap,rise,pressed = net(outer),net(button),net(trap),net(rise),net(pressed)
    load()
end)

-- The converter prepends lightlevels, SRB2's level for each 32X colormap
-- row (geometry.py LIGHT_LEVELS), and the cartridge light of each sky
-- sector in maps with weather.
local function light(level) return lightlevels[((255-level)>>4)+1] end
rawset(_G,"x32light",light)

-- p_tick.c weather 1: random close and distant strikes brighten every
-- sky sector, then T_LightningFade dims them by 6 per tick. SRB2's
-- storm would also add rain and its own thunder. For three ticks of each
-- strike, skies.lua shows one of the converter's flash skies: 1 and 2 are
-- the distant brightness steps, 3 and 4 the close ones without shadow.
-- The steps use the cartridge's light levels. Each sector shows the
-- matching SRB2 level.
local storm
local function flash(n) rawset(_G,"x32skyflash",n) end
-- The cartridge light of a sky sector during a storm, for tests.
rawset(_G,"x32stormlight",function(sec)
    for _,sky in ipairs(storm and storm.skies or {}) do
        if sky[1] == sec then return sky[3] end
    end
end)
addHook("MapChange",function() flash(nil) end)
addHook("MapLoad",function()
    storm = nil
    flash(nil)
    local info = mapheaderinfo[gamemap]
    local skies = stormlights[x32level.slot()]
    if not (info and info.x32lightning and skies) then return end
    storm = {count=0,fading=false,skies={}}
    for _,sky in ipairs(skies) do
        -- Sector, base and current cartridge light.
        table.insert(storm.skies,{sectors[sky[1]],sky[2],sky[2]})
    end
end)
addHook("NetVars",function(net)
    storm = net(storm)
    flash(storm and storm.flash)
end)
addHook("ThinkFrame",function()
    if not storm or gamestate != GS_LEVEL then return end
    if leveltime*30/TICRATE == (leveltime-1)*30/TICRATE then return end
    local chance = P_RandomKey(65536)
    if chance < 160 then storm.count = 0x18
    elseif chance < 560 then storm.count = 0x08 end
    local close,count = storm.count>>4 == 1,storm.count&15
    if count > 0 then
        if count == 8 then
            storm.fading = true
            for _,sky in ipairs(storm.skies) do
                sky[3] = close and 255 or (255+sky[3])>>1
                sky[1].lightlevel = light(sky[3])
            end
        end
        -- Without an origin, separate.lua cannot swap in the cartridge's.
        if close and count == 5 then S_StartSound(nil,level.sound(sfx_litng1)) end
        if not close and count == 1 then S_StartSound(nil,level.sound(sfx_litng2)) end
        storm.count = $-1
    end
    -- Brightness steps 0, 1 and 2 of p_tick.c's table. Step 3 is zero.
    local step = 8-count
    storm.flash = count > 5 and (close and 3 or 1)+(step == 1 and 1 or 0) or nil
    flash(storm.flash)
    if not storm.fading then return end
    local lit = false
    for _,sky in ipairs(storm.skies) do
        local base = sky[2]
        sky[3] = max(base,sky[3]-6)
        sky[1].lightlevel = light(sky[3])
        lit = $ or sky[3] > base
    end
    storm.fading = lit
end)

-- Spring and checkpoint states can change both during collisions and
-- after a thinker's return. Pick their final art after both have run.
local afterThink = {}
addHook("PostThinkFrame",function()
    for mo,draw in pairs(afterThink) do
        if mo.valid and mo.health > 0 then draw(mo) end
        afterThink[mo] = nil
    end
end)

-- Frame tables use cartridge ticks. Negative frame numbers are mirrored.
-- Keep the engine's item pickups, checkpoint triggers and spring sounds.
level.animations = {}
local function animation(kind, name, period, seq, clockFrame, objectFrame)
    local sprite = "SPR_"..name
    if kind != MT_FLINGRING then freeslot(sprite) end
    local art = _G[sprite]
    -- Static scenery is omitted from the thinker's active list.
    if mobjinfo[kind].flags & MF_NOTHINK then
        addHook("MapThingSpawn",function(mo)
            if campaign() then mo.sprite,mo.frame = art,0 end
        end,kind)
        return
    end
    local function frameAt(t,mo)
        local frame = 0
        if objectFrame then
            frame = objectFrame(mo,t)
        elseif clockFrame then
            frame = clockFrame(t)
        elseif seq then
            frame = seq[(t/period)%#seq+1]
        end
        return frame < 0 and ((-frame)|FF_HORIZONTALFLIP) or frame
    end
    local function draw(mo)
        mo.sprite,mo.frame = art,frameAt(leveltime*30/TICRATE,mo)
    end
    local late = (mobjinfo[kind].flags & MF_SPRING) or objectFrame or kind == MT_GFZDEBRIS
    local function update(mo)
        if gamestate != GS_LEVEL or mo.health <= 0 then return end
        if not campaign() and not level.stage() then return end
        -- Stop the engine from incrementing the PC sprite's frame counter.
        if mo.state == mo.info.spawnstate then mo.tics = -1 end
        if late then afterThink[mo] = draw else draw(mo) end
    end
    addHook("MobjSpawn",update,kind)
    -- Springs, posts and debris depend on the object's final state.
    -- Rings and scenery share a clock by sprite, so separate.lua can
    -- animate them in its existing pass. Static art needs only spawn.
    if late then
        addHook("MobjThinker",update,kind)
    elseif seq or clockFrame then
        level.animations[art] = frameAt
    end
end

local ring = {0,1,2,3,4,5,6,-5,-4,-3,-2,-1}
animation(MT_RING,"XING",2,ring)
animation(MT_FLINGRING,"XING",2,ring)
animation(MT_TOKEN,"XOKE",2,{0,1,2,3,4,5,-4,-3,6,7})
animation(MT_BLUESPHERE,"XPHR")
animation(MT_GFZFLOWER1,"XWR1",4,{0,1,2,1,0,-1,-2,-1})
animation(MT_GFZFLOWER2,"XWR2",nil,nil,function(t)
    t = $%92
    if t < 30 then return 0 end
    if t < 46 then return 1+(t-30)/2 end
    if t < 76 then return 9 end
    return 8-(t-76)/2
end)
animation(MT_GFZFLOWER3,"XWR3",4,{0,1,2,3,1,4,FF_HORIZONTALFLIP,-1,-2,-3,-1,-4})
animation(MT_BERRYBUSH,"XUS1")
animation(MT_BUSH,"XUS2")
animation(MT_THZFLOWER1,"XHZP",4,{0,1,2,3,4,5,6,7})
animation(MT_THZFLOWER2,"XWR5",3,{0,1,2,3,4,5,6,7,8,9})
animation(MT_THZFLOWER3,"XWR6",3,{0,1,2,3,4,5,6,7,8,9})
animation(MT_CEZFLOWER,"XWR4")
-- These two cartridge sprites already contain the branches and banner.
-- Override the PC setup that would spawn a second set of scenery.
local function wholeScenery(kind,name)
    freeslot("SPR_"..name)
    local art = _G["SPR_"..name]
    addHook("MapThingSpawn",function(mo)
        if not campaign() then return end
        mo.sprite,mo.frame,mo.tics = art,0,-1
        return true
    end,kind)
end
wholeScenery(MT_THZTREE,"XHZT")
wholeScenery(MT_CEZPOLE1,"XANR")
animation(MT_FLAME,"XLAM",2,{FF_FULLBRIGHT,FF_FULLBRIGHT|1,FF_FULLBRIGHT|2,FF_FULLBRIGHT|3})
animation(MT_EGGSTATUE,"XSTA")
animation(MT_GFZDEBRIS,"XFZC",1,{0,1,2,3,4,5,6,7})
animation(MT_YELLOWSPRING,"XPRY")
animation(MT_REDSPRING,"XPRR")
animation(MT_YELLOWDIAG,"XYSR")
animation(MT_REDDIAG,"XRSR")
animation(MT_YELLOWHORIZ,"XSWY")
animation(MT_REDHORIZ,"XSWR")
-- The cartridge's springs are MF_STATIC (info.c:3150-3303), and
-- P_MobjThinker never moves a static object (p_base.c:1027-1041). SRB2's
-- upright and diagonal springs fall, so a spring set in midair would
-- drop to the floor below it. Its sideways springs already float.
for _,kind in ipairs({MT_YELLOWSPRING,MT_REDSPRING,MT_YELLOWDIAG,MT_REDDIAG}) do
    addHook("MapThingSpawn",function(mo)
        if campaign() then mo.flags = $|MF_NOGRAVITY end
    end,kind)
end
-- A touched post spins for 23 ticks, then flashes. Posts already passed
-- go straight to the flashing state, both the earlier ones the touch
-- skips and every passed post after a respawn (cartridge p_inter.c:17-29
-- and p_setup.c:520-521, SRB2 p_inter.c:96-118 and p_setup.c:7755).
local spinning,flashing = {1,2,3,4,5,6,-5,-4,-3,-2,-1,0},{7,8,9,8}
animation(MT_STARPOST,"XTPT",nil,nil,nil,function(mo,t)
    if mo.state == mo.info.spawnstate then return 0 end
    if mo.x32post == nil then
        mo.x32post = t
        if mo.state == mo.info.seestate then mo.x32post = $-23 end
    end
    local age = t-mo.x32post
    if age < 23 then return spinning[age%12+1] end
    return flashing[(age-23)%4+1]
end)

-- Use the original two-tick static and four-tick monitor display.
-- These sprites also have the same icon frames as the cartridge.
for _,kind in ipairs({MT_RING_BOX,MT_ATTRACT_BOX,MT_FORCE_BOX,MT_ARMAGEDDON_BOX,
    MT_WHIRLWIND_BOX,MT_ELEMENTAL_BOX,MT_SNEAKERS_BOX,MT_INVULN_BOX,MT_1UP_BOX}) do
    addHook("MobjThinker",function(mo)
        if not campaign() or mo.health <= 0 then return end
        if mo.state != mo.info.spawnstate and mo.state != S_BOX_FLICKER then return end
        mo.tics = -1
        mo.sprite = (leveltime*30/TICRATE)%6 < 4 and states[mo.info.spawnstate].sprite or SPR_MSTV
        mo.frame = 0
        if mo.type == MT_1UP_BOX and mo.tracer then mo.tracer.flags2 = $|MF2_DONTDRAW end
    end,kind)
end

-- The engine triggers S_SIGNSPIN1 on exit. Its one-tic states would
-- replace our billboard with the native post after every thinker.
freeslot("SPR_XIGN")
local spin = {1,2,FF_HORIZONTALFLIP|1,3,1,2,FF_HORIZONTALFLIP|1}
local function signFrame(mo,board)
    -- A reset with a player still in the exit sector can go straight
    -- back to S_SIGNSPIN1. SRB2 restores SPR_SIGN on entry to the state.
    if mo.state == S_SIGN or (mo.state == S_SIGNSPIN1 and mo.sprite == SPR_SIGN) then
        mo.x32start,mo.x32face = nil,nil
        if mo.state == S_SIGN then return 0 end
    end
    -- P_SetupSignExit targets the first finisher. Ask SRB2 just once for
    -- their portrait and board color (including preferred opposites and
    -- team colors). Keep both even if the player leaves or respawns.
    if mo.x32face == nil then
        local target = mo.target
        mo.x32face = 3
        if target and target.skin == "sonic32x" then
            mo.x32face = 4
        elseif board and target and target.player
        and skins[target.player.skin].sprites[SPR2_SIGN].numframes > 0 then
            A_SignPlayer(mo,-1,0)
            mo.x32face = 5
        end
    end
    if mo.state == S_SIGNSTOP then return mo.x32face end
    -- Exit sectors can fire after the sign's thinker. Start on that very
    -- frame and advance the artwork and launch arc on the same clock.
    if mo.x32start == nil then
        mo.x32start,mo.momz = leveltime,12*F
        S_StopSoundByID(mo,mo.info.painsound)
        return spin[1]
    end
    local age = leveltime-mo.x32start
    local step = age*30/TICRATE
    if step == (age-1)*30/TICRATE then return mo.frame end
    x32step(mo,age)
    mo.z = $+mo.momz
    mo.momz = $-F/2
    if mo.z <= mo.floorz then
        mo.z,mo.momz = mo.floorz,0
        mo.state = S_SIGNSTOP
        S_StartSound(mo,mo.info.deathsound)
        return mo.x32face
    end
    if step%7 == 0 then
        mo.angle = $+FixedAngle(5*F)
        for side=-1,1,2 do
            P_SpawnMobjFromMobj(mo,side*FixedMul(mo.radius,cos(mo.angle)),
                side*FixedMul(mo.radius,sin(mo.angle)),mo.height,MT_SPARK)
        end
    end
    local frame = spin[step%7+1]
    return frame == 3 and mo.x32face or frame
end
local function sign(mo)
    local board = mo.tracer
    local frame = signFrame(mo,board)
    local face = board and board.tracer
    if board then board.flags2 = $|MF2_DONTDRAW end
    if frame == 5 and not face then frame = 3 end
    mo.sprite,mo.frame = SPR_XIGN,frame
    mo.color = frame == 5 and board.color or SKINCOLOR_NONE
    if not face then return end
    if frame != 5 then
        face.flags2 = $|MF2_DONTDRAW
        return
    end
    -- Both renderers bring MT_OVERLAY forward. Billboard it like the
    -- post, keeping any frame or state the skin chose for its portrait.
    face.flags2 = $ & ~MF2_DONTDRAW
    face.frame = $ & ~FF_PAPERSPRITE
    -- P_RunOverlays ran before this tic's launch step.
    face.z = mo.z+29*mo.scale
    x32follow(face,mo)
end
addHook("MobjThinker",function(mo)
    if not campaign() then return end
    afterThink[mo] = sign
    return true
end,MT_SIGN)

-- SRB2 requests the title music before loading MAPXT and running the
-- entrance wipe. Defer only that request. Menu music changes still work.
local titleSong, titleDraw, syncFlash
local titleStart = 0 -- The Addons menu can load this script mid-title.
addHook("MusicChange",function(old,new,flags,loop)
    if old == "" and new:upper() == "_TITLE" and not menuactive
    and gamestate != GS_TITLESCREEN and titlemap and level.which(titlemap) == "title" then
        titleSong = {flags, loop}
        return true
    end
end)
-- The cartridge starts the post-boss song at once (p_enemy.c:843-844).
-- SRB2 fades the boss song out over 1.5 seconds first (p_enemy.c:3804).
addHook("MusicChange",function(old,new,flags,loop,position,prefade)
    if prefade == MUSICRATE+MUSICRATE/2 and campaign()
    and new:upper() == mapheaderinfo[gamemap].muspostbossname:upper() then
        return nil,nil,nil,nil,0
    end
end)
-- SRB32X p_user.c:1768-1772 starts the drowning music with 12 seconds of
-- air left; SRB2 waits until 11. By the time PlayerThink runs, SRB2 has
-- checked 12*TICRATE+1 and counted it down. SRB2's own start a second
-- later stops and replays the song, so carry on from where it was.
-- Only 32X Sonic's air uses the cartridge timing; other characters keep
-- SRB2's. Each local player, both in split-screen, has a start time.
local drownStart = {}
local function drowning(p)
    local air = p.powers[pw_underwater]
    return drownStart[#p] and air and air <= 12*TICRATE
end
addHook("PlayerThink",function(p)
    if not (p == consoleplayer or splitscreen and p == secondarydisplayplayer) or not campaign() then return end
    if not (p.mo and p.mo.valid and p.mo.skin == "sonic32x") then
        drownStart[#p] = nil
        return
    end
    if p.powers[pw_underwater] == 12*TICRATE then
        drownStart[#p] = leveltime
        P_PlayJingle(p,JT_DROWN)
    elseif not drowning(p) then
        drownStart[#p] = nil
    end
end)
addHook("MusicChange",function(old,new,flags,loop)
    if new:upper() != "_DROWN" or not campaign() then return end
    -- The song playing is the one the last local player to drown started.
    local start
    for i,t in pairs(drownStart) do
        local p = players[i]
        if p and p.valid and drowning(p) then start = max(start or t,t) end
    end
    if start == nil or start == leveltime then return end
    return new,flags,loop,(leveltime-start)*1000/TICRATE
end)

-- The air warning with 25, 20, and 15 seconds left is sfx_s3k_a9 on the
-- cartridge (p_user.c:1762-1766) and sfx_wtrdng in SRB2 (p_user.c:3097-
-- 3101). Hold a non-32X Sonic player's air one tic lower while
-- P_PlayerThink checks it so SRB2 skips its originless sound, then
-- restore the count and ring the cartridge sound. 32X Sonic handles his
-- own air warning in player.lua on every map.
local airWarnings = {[25*TICRATE+1]=true,[20*TICRATE+1]=true,[15*TICRATE+1]=true}
local heldAir = {}
addHook("PreThinkFrame",function()
    if not campaign() then return end
    local hasSonic = rawget(_G,"x32sonic")
    for p in players.iterate do
        local mo, air = p.mo, p.powers[pw_underwater]
        if airWarnings[air] and mo and mo.valid
        and not (hasSonic and mo.skin == "sonic32x") then
            heldAir[#p] = air
            p.powers[pw_underwater] = air-1
        end
    end
end)
addHook("PlayerThink",function(p)
    local air = heldAir[#p]
    if not air then return end
    heldAir[#p] = nil
    local now = p.powers[pw_underwater]
    if now == air-2 then
        p.powers[pw_underwater] = air-1
        if not p.bot then S_StartSound(nil,level.sound(sfx_s3ka9),p) end
    elseif now == air-1 then
        p.powers[pw_underwater] = air
    end
end)

addHook("MapLoad",function()
    drownStart,heldAir = {},{}
    titleDraw,titleStart,syncFlash = false,0,false
    if gamemap != titlemap then titleSong = nil end
end)
addHook("ThinkFrame",function()
    if not titleDraw or not titleSong or gamestate != GS_TITLESCREEN then return end
    local song = titleSong
    titleSong = nil
    titleStart,syncFlash = leveltime,true
    S_ChangeMusic("_title",song[2],nil,song[1])
end)

-- The 32X title uses 90 vertical blanks before revealing the cast.
local intro = (90*TICRATE+30)/60 -- DemoDelayTime, in SRB2 tics

local function titleAge()
    -- The first draw supplies the wipe image. Start both clocks on
    -- the next simulation tick, after that image reaches the screen.
    titleDraw = true
    if titleSong then return 0 end
    local age = leveltime-titleStart
    if syncFlash and age >= TICRATE then
        -- Sync during the still ring, once the mixer has filled its buffers.
        -- Ignore missing or stale positions. After the flash the 20 Hz
        -- animation continues even if menu music changes or the song ends.
        local ms = S_GetMusicPosition()
        local music = (ms*TICRATE+500)/1000
        if ms and abs(music-age) <= TICRATE/4 then age = music end
        if age >= intro then
            titleStart,syncFlash = leveltime-age,false
        end
    end
    return age
end

-- The hand and tails skip every third 20 Hz frame. Cosmetic randomness
-- keeps the blinks independent of gameplay.
local idleStart = intro
local titleTick,sonic,tails,knuckles,fist = 0,110,25,76,5
hud.add(function(v)
    -- Leave another add-on's title screen alone.
    if x32level.slot() != "MAPXT" then return end
    local age = titleAge()
    local t = max(0,(age-intro)*20/TICRATE)
    if t < titleTick then
        titleTick,sonic,tails,knuckles,fist = 0,110,25,76,5
        idleStart = intro
    end
    if age < intro then v.drawFill() end
    v.draw(40,8,v.cachePatch("X32TITLE"))
    if age < intro then
        -- I_DrawMenuFire measures the two palette ramps in 60 Hz VBlanks.
        local elapsed = age*60/TICRATE
        v.draw(40,8,v.cachePatch("X32RING"))
        if elapsed < 20 then v.fadeScreen(31,10-2*(elapsed/4))
        elseif elapsed >= 74 then v.fadeScreen(0,2*((elapsed-70)/4)) end
        return
    end
    local rolling = CV_FindVar("rollingdemos")
    if menuactive or not rolling or not rolling.value then idleStart = leveltime end
    -- M_Drawer advances the counters on every odd title tick. A slow
    -- renderer can skip several of those ticks between HUD draws.
    for tick=titleTick+1+(titleTick&1),t,2 do
        sonic,tails,knuckles,fist = sonic-1,tails-1,knuckles-1,fist-1
        if sonic <= -3 then sonic = v.RandomKey(128) end
        if tails <= -3 then tails = v.RandomKey(128) end
        if knuckles <= -3 then knuckles = v.RandomKey(128) end
        if fist <= -7 then fist = v.RandomRange(20,40) end
    end
    titleTick = t
    local function draw(name,x,y) v.draw(40+x,8+y,v.cachePatch(name)) end
    local frame = (t-t/3)/2
    draw("M_HAND"..(frame%5+1),123,32)
    draw("TAILWAG"..(frame%6+1),5,2)
    draw("KFIST"..(1-min(0,fist)),188,43)
    if sonic < 0 then draw("SBLINK"..(1-sonic),93,27) end
    if tails < 0 then draw("TBLINK"..(3+tails),54,40) end
    if knuckles < 0 then draw("KBLINK"..(3+knuckles),158,37) end
    draw("X32C"..((t-3)&63),0,0)
    -- Five white palette shifts, each held for three 20 Hz title ticks.
    if t < 15 then v.fadeScreen(0,10-2*(t/3)) end
    -- Five final 20 Hz steps before the 18-second attract timeout.
    -- Bound the effect in case SRB2 delayed playback for an open console.
    local remaining = 18*20-(leveltime-idleStart)*20/TICRATE
    if remaining > 0 and remaining <= 5 then v.fadeScreen(31,12-2*remaining) end
end,"title")
