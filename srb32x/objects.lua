-- SRB2 advances native states and links shield overlays after MobjThinker.
-- Apply the cartridge's presentation after those updates, leaving state
-- actions, shield abilities, monitor rewards and collision to the engine.
freeslot("SPR_XFOR","SPR_XELE","SPR_XMAG","SPR_XWND","SPR_XARM")

local shields = {
    [MT_FORCE_ORB] = {SPR_XFOR,4},
    [MT_ELEMENTAL_ORB] = {SPR_XELE,4},
    [MT_ATTRACT_ORB] = {SPR_XMAG,7},
    [MT_WHIRLWIND_ORB] = {SPR_XWND,4},
    [MT_ARMAGEDDON_ORB] = {SPR_XARM,8}
}

local function age(mo)
    if mo.x32start == nil then mo.x32start = leveltime end
    return (leveltime-mo.x32start)*30/TICRATE
end

local function shield(mo,entry)
    local owner = mo.target
    if not owner or not owner.player or not (mo.flags2 & MF2_SHIELD) then return end
    local p = owner.player
    local t = age(mo)
    local frame = t%entry[2]
    if mo.type == MT_FORCE_ORB then
        -- p_base.c:885-888 swaps S_FORCA1 for S_FORCB1 only when a
        -- one-hit shield's orb starts a tick on frame 0. The same tick
        -- then advances to frame 5. Until then it keeps cycling 0-3.
        if p.powers[pw_shield] & SH_FORCEHP then
            mo.x32weak = nil
        elseif not mo.x32weak and t != mo.x32tick and (t-1)%4 == 0 then
            mo.x32weak = true
        end
        mo.x32tick = t
        if mo.x32weak then frame = $+4 end
    elseif mo.type == MT_ELEMENTAL_ORB
    -- The standalone stomp keeps the native descent pose without piercing.
    and (mo.state == S_ELEM13 or p.pflags & PF_SHIELDABILITY or owner.x32jump and owner.x32jump.slam)
    and owner.momz*P_MobjFlip(owner) < 0 then
        frame = 4
    end
    -- The cartridge draws these opaque sprites behind Sonic at his feet.
    -- Native translucent orbs sit in front and would cover the player.
    mo.dispoffset = owner.dispoffset-1
    mo.spriteyoffset = FixedDiv(owner.z-mo.z,mo.scale)
    mo.sprite,mo.frame = entry[1],frame
end

local icons = {
    [MT_RING_ICON]=SPR_TVRI, [MT_ATTRACT_ICON]=SPR_TVAT,
    [MT_FORCE_ICON]=SPR_TVFO, [MT_ARMAGEDDON_ICON]=SPR_TVAR,
    [MT_WHIRLWIND_ICON]=SPR_TVWW, [MT_ELEMENTAL_ICON]=SPR_TVEL,
    [MT_SNEAKERS_ICON]=SPR_TVSS, [MT_INVULN_ICON]=SPR_TVIV, [MT_1UP_ICON]=SPR_TV1U
}

-- These purely visual states run to S_NULL without actions. Keep them
-- alive through their last cartridge frame even at SRB2’s higher tic rate.
local function effect(mo,duration)
    if mo.x32start == nil then
        mo.tics = $ + (duration*TICRATE+29)/30 - duration
    end
    return age(mo)
end

local function draw(mo)
    local kind = mo.type
    if shields[kind] then
        shield(mo,shields[kind])
    elseif kind == MT_OVERLAY then
        -- Keep the native tracer for the slam action. The 32X has the
        -- flames in the shield itself and the portrait in the 1-up art.
        local parent = mo.target
        if mo.state == S_FLICKY_BUBBLE or (parent and (shields[parent.type]
        or parent.type == MT_1UP_ICON or parent.type == MT_1UP_BOX)) then
            mo.flags2 = $|MF2_DONTDRAW
        end
    elseif kind == MT_GHOST and mo.state == S_FORC21 then
        -- One stationary half-second flash, without the PC expansion.
        if mo.x32start == nil then
            mo.x32start,mo.fuse = leveltime,(TICRATE+1)/2
            mo.destscale,mo.momz = mo.scale,0
        end
        mo.sprite,mo.frame = SPR_XFOR,8
    elseif icons[kind] then
        -- Each monitor has one rising C frame. D-F are PC-only art.
        mo.sprite,mo.frame = icons[kind],2
        -- p_base.c lifts the icon 4 units per cartridge tick until it is
        -- 62 above the floor. SRB2 uses 2 units per tic at 35 Hz.
        if mo.x32rise != leveltime and not (mo.eflags & MFE_VERTICALFLIP) then
            if mo.x32z == nil then mo.x32z = mo.z end
            if leveltime*30/TICRATE != (leveltime-1)*30/TICRATE
            and mo.x32z < mo.floorz+62*mo.scale then
                -- Step from the cartridge height, not SRB2's own rise.
                mo.z = mo.x32z
                x32step(mo,leveltime)
                mo.x32z = $+4*mo.scale
            end
            mo.x32rise,mo.z,mo.momz = leveltime,mo.x32z,0
        end
    elseif kind == MT_SPINFIRE then
        -- Retain a visible flame for the PC Elemental attack's hitbox.
        mo.sprite,mo.frame = SPR_XLAM,FF_FULLBRIGHT|((leveltime*30/TICRATE/2)%4)
    elseif kind == MT_SPLISH then
        mo.frame = min(8,effect(mo,18)/2)
    elseif kind == MT_IVSP then
        mo.frame = min(31,effect(mo,32))
    elseif kind == MT_SMALLBUBBLE or kind == MT_MEDIUMBUBBLE or kind == MT_EXTRALARGEBUBBLE then
        mo.frame = $ & FF_FRAMEMASK
    elseif kind == MT_SPINDUST and mo.sprite != SPR_BUBL then
        local t = age(mo)
        mo.sprite = SPR_DUST
        if t >= 14 then mo.flags2 = $|MF2_DONTDRAW
        elseif t < 6 then mo.frame = 0
        elseif t < 10 then mo.frame = 1
        elseif t < 12 then mo.frame = 2
        else mo.frame = 3 end
    elseif kind == MT_JETFUME1 and mo.sprite == SPR_JETF then
        mo.frame = FF_FULLBRIGHT
    elseif kind == MT_DROWNNUMBERS then
        mo.frame = (mo.frame & FF_FRAMEMASK)%6
    elseif kind == MT_ARROW and mo.sprite == SPR_AROW then
        mo.frame = 0
    elseif (kind == MT_PARTICLE and mo.state == S_LASERFLASH)
    or (kind == MT_GHOST and mo.sprite == SPR_LASR) then
        -- The cartridge alternates the two beam frames without a separate flash.
        mo.flags2 = $|MF2_DONTDRAW
    elseif kind == MT_EGGMOBILE_FIRE then
        if mo.state == S_LASERFLAME4 then mo.frame = FF_FULLBRIGHT|2
        elseif mo.state == S_LASERFLAME5 then
            mo.frame = FF_FULLBRIGHT|3
            mo.tics = min($,2) -- the 32X flame expires after two more ticks
        end
    elseif kind == MT_GOOPTRAIL then
        -- The cartridge leaves no trail behind the falling goop.
        mo.flags2 = $|MF2_DONTDRAW
    elseif kind == MT_SMOKE and (x32level.act(3) or x32level.act(6)) then
        mo.flags2 = $|MF2_DONTDRAW
    elseif mo.state == S_SPRK1 or mo.sprite == SPR_SPRK then
        -- The PC alternates between an immediate sparkle and a one-tic
        -- blank before a second variant. Both start at A on the cartridge.
        if mo.state == S_SPRK1 then mo.state = S_SPRK2 end
        mo.frame = min(8,effect(mo,18)/2)
    elseif mo.state == S_BLUESPHERESPARK then
        mo.flags2 = $|MF2_DONTDRAW
    elseif mo.sprite == SPR_SPHR then
        mo.sprite,mo.frame = SPR_XPHR,0
    end
end

local pending,pickups = {},{}
local function campaign()
    return x32level.act() or x32level.stage()
end

-- The enemy death state already chooses a species from FlickyList.
-- Match its spawn to the defeated robot, including delayed explosions,
-- to preserve the rescuing player and the cartridge's half-height launch.
-- The defeated robot keeps its rescuer, so netgames send it with the save
-- and every machine finds the same robot.
addHook("MobjDeath",function(mo,inflictor,source)
    if campaign() and mo.flags & MF_ENEMY and source and source.player then
        mo.x32killer = source
    end
end)
local function rescue(mo)
    if not campaign() then return end
    for robot in mobjs.iterate() do
        local source = robot.x32killer
        if source and robot.x == mo.x and robot.y == mo.y and robot.z == mo.z then
            robot.x32killer = nil
            if not source.valid then continue end
            mo.z = $+robot.height/2
            mo.x32rescuer = source
            break
        end
    end
end

-- SRB32X A_FlickyCheck and A_FlickyFly. The animals face the player
-- on landing. Only the rabbit keeps its launch velocity between hops.
local F = FRACUNIT
local species = {
    [MT_FLICKY_01]={speed=2*F,jump=4*F,check=2,period=4,frames={1,2,3}},
    [MT_FLICKY_02]={speed=2*F,jump=4*F,check=4,period=4,frames={3}},
    [MT_FLICKY_03]={speed=3*F/2,jump=3*F,check=4,period=4,frames={2,3}},
    [MT_FLICKY_12]={speed=3*F,jump=2*F,check=4,period=2,frames={1,2,3}}
}
local function animal(mo)
    if not campaign() then return end
    local def = species[mo.type]
    if not mo.x32animal then
        mo.x32animal = {wait=def.check}
        mo.fuse,mo.tics = 0,-1
        if mo.x32rescuer and mo.x32rescuer.valid then
            mo.target,mo.momz = mo.x32rescuer,4*F
            mo.x32rescuer = nil
        end
    end
    if leveltime*30/TICRATE == (leveltime-1)*30/TICRATE then return true end
    x32step(mo)
    local s = mo.x32animal
    s.wait = $-1
    if s.wait then return end
    local ground = P_IsObjectOnGround(mo)
    if not s.frame then
        if not ground then s.wait = def.check return end
        s.life = max(90,P_RandomByte())
        s.frame = 1
    else
        s.frame = $%#def.frames+1
    end
    s.wait,mo.frame = def.period,def.frames[s.frame]
    if mo.type == MT_FLICKY_12 and s.frame != 1 then return end
    if ground then
        if mo.target then mo.angle = R_PointToAngle2(mo.x,mo.y,mo.target.x,mo.target.y) end
        mo.momz = def.jump
        if mo.type == MT_FLICKY_02 then s.wait,mo.frame = 16,2 end
    end
    -- p_base.c:421 moves the animal by twice its thrust each tick.
    if ground or mo.type != MT_FLICKY_02 then P_InstaThrust(mo,mo.angle,2*def.speed) end
    s.life = $-1
    if not s.life then P_RemoveMobj(mo) end
end
for kind in pairs(species) do
    addHook("MobjSpawn",rescue,kind)
    addHook("MobjThinker",animal,kind)
end

local function queue(mo)
    if campaign() then pending[#pending+1] = mo end
end

local function watch(kind)
    addHook("MobjSpawn",queue,kind)
    addHook("MobjThinker",queue,kind)
end
for kind in pairs(shields) do watch(kind) end
for kind in pairs(icons) do watch(kind) end
for _,kind in ipairs({MT_OVERLAY,MT_GHOST,MT_SPINFIRE,MT_SPINDUST,MT_JETFUME1,MT_DROWNNUMBERS,
    MT_ARROW,MT_PARTICLE,MT_EGGMOBILE_FIRE,MT_GOOPTRAIL,MT_SMOKE,
    MT_SMALLBUBBLE,MT_MEDIUMBUBBLE,MT_EXTRALARGEBUBBLE,MT_SPLISH,MT_IVSP,
    MT_SPARK,MT_FLINGBLUESPHERE}) do watch(kind) end
for _,kind in ipairs({MT_RING,MT_FLINGRING,MT_TOKEN,MT_BLUESPHERE}) do
    -- Track only collected items, not every ring on the map.
    addHook("MobjDeath",function(mo)
        if campaign() then pickups[mo] = true end
    end,kind)
end
-- A scripted pickup can happen later in PostThinkFrame (demo.lua).
local function drawPickup(mo)
    if mo.valid and mo.health <= 0 then draw(mo) else pickups[mo] = nil end
end
x32level.drawPickup = drawPickup
addHook("PostThinkFrame",function()
    for mo in pairs(pickups) do drawPickup(mo) end
    for i,mo in ipairs(pending) do
        if mo.valid then draw(mo) end
        pending[i] = nil
    end
end)
