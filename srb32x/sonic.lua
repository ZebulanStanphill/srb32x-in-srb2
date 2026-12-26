-- 32X Sonic's own effects on shared objects, on every map: his ring
-- loss, his pickup lockout, his enemy chain score, and his breath and dive
-- bubbles. These came
-- from the level pack's objects.lua and enemies.lua, which still draw
-- and move the objects themselves on the converted maps.
local F = FRACUNIT
local sonic = rawget(_G,"x32sonic") -- player.lua
local function frame(phase,fn) table.insert(sonic.frames[phase],fn) end
local function act()
    local level = rawget(_G,"x32level")
    return level and level.act()
end

-- Save Select draws SIGN frame A. Keep the smaller frame B on the
-- vanilla sign, with the paper flag and height of S_PLAY_SIGN.
freeslot("S_X32SIGN")
states[S_X32SIGN] = {sprite=SPR_PLAY, frame=SPR2_SIGN|FF_PAPERSPRITE, tics=-1, var2=29}
addHook("MobjThinker",function(mo)
    -- A title replay can end before the last overlay thinker runs.
    if gamestate != GS_LEVEL then return end
    if mo.state == S_PLAY_SIGN and mo.skin == "sonic32x" then
        mo.state = S_X32SIGN
        mo.frame = ($ & ~FF_FRAMEMASK)|B
    end
end,MT_OVERLAY)

-- p_user.c P_PlayerRingBurst spills each ring in a random direction at
-- 1 unit of momentum, or 1.5 past the sixteenth, which p_base.c:421
-- moves twice each cartridge tick: 60 or 90 units a second. Rings rise at 4
-- or 5, doubled for odd rings. Each hit before a placed ring is collected
-- takes two seconds off the eight-second lifetime, down to two seconds,
-- and rings blink on alternate ticks for their last three. Scale the
-- launch and the gravity so the 35 Hz arc takes the cartridge's time.
-- This is 32X Sonic's own ring loss, on every map. Other characters keep
-- SRB2's burst.
local SLOW = FixedDiv(30,35)
local spilled,flung = {},{}
addHook("MapChange",function() spilled,flung = {},{} end)
addHook("NetVars",function(net) flung = net(flung) end)
addHook("MobjSpawn",function(mo)
    spilled[#spilled+1] = {mo,mo.x,mo.y,mo.z}
end,MT_FLINGRING)
addHook("PlayerSpawn",function(p) p.x32loss = 0 end)
addHook("MobjDeath",function(mo,inflictor,source)
    if source and source.valid and source.player then source.player.x32loss = 0 end
end,MT_RING)
addHook("MobjThinker",function(mo)
    if not mo.x32spill then return end
    -- p_base.c:469 never slows a spilled ring, even on the floor.
    mo.friction = FRACUNIT
    if P_IsObjectOnGround(mo) then return end
    mo.momz = $-FixedMul(P_GetMobjGravity(mo),F-FixedMul(SLOW,SLOW))
end,MT_FLINGRING)
local function spill()
    local counts = {}
    for _,entry in ipairs(spilled) do
        local mo = entry[1]
        local owner = mo.valid and mo.target
        local p = owner and owner.valid and owner.skin == "sonic32x" and owner.player
        if p and mo.health > 0 and not mo.x32spill then
            local i = counts[p] or 0
            counts[p] = i+1
            local speed = i > 15 and 3*F/2 or F
            local lift = (i > 15 and 5 or 4)*F*((i&1) == 1 and 2 or 1)
            P_SetOrigin(mo,entry[2],entry[3],entry[4])
            P_InstaThrust(mo,((P_RandomByte()<<5)&8191)<<19,FixedMul(FixedMul(2*speed,SLOW),mo.scale))
            -- In a 2D section P_InstaThrust checks the ring's flags,
            -- but only its owner has MF2_TWOD.
            if owner.flags2 & MF2_TWOD then mo.momy = 0 end
            mo.momz = FixedMul(FixedMul(lift,SLOW),mo.scale)*P_MobjFlip(mo)
            mo.fuse = (8-(p.x32loss or 0))*TICRATE
            mo.x32spill,flung[mo] = true,true
        end
    end
    for p in pairs(counts) do p.x32loss = min(6,(p.x32loss or 0)+2) end
    spilled = {}
end
local function blink(mo)
    if mo.fuse < 3*TICRATE and (leveltime*30/TICRATE)&1 then mo.flags2 = $|MF2_DONTDRAW
    else mo.flags2 = $ & ~MF2_DONTDRAW end
end

frame("PostThinkFrame",function()
    if spilled[1] then spill() end
    for mo in pairs(flung) do
        if not mo.valid then
            flung[mo] = nil
        elseif mo.health > 0 then
            blink(mo)
        else
            -- The pickup sparkle reuses this object, even if the ring
            -- was invisible on the tic it was collected.
            mo.flags2 = $ & ~MF2_DONTDRAW
            mo.x32spill,flung[mo] = nil,nil
        end
    end
end)

-- p_inter.c:56-62 refuses pickups while pw_flashing is above
-- (FLASHINGTICS/4)*3 = 66 of FLASHINGTICS = 90 cartridge ticks. The hit
-- sets 90 (p_inter.c:615), which holds through the pain hop. As the pain
-- state ends p_mobj.c:200-204 drops it to 89, and p_user.c:1832-1833
-- takes one off each tick after that, so pickups resume 23 cartridge
-- ticks after the landing tick. SRB2's 105-tic timer allows them 26 tics
-- after it, up to a tic early.
-- This lockout is 32X Sonic's own, on every map. Other characters keep
-- SRB2's P_CanPickupItem. The level pack's Egg Slimer goop, a pickup on
-- the cartridge, asks sonic.canPickup.
local PICKUP_LOCK = (90-1) - (90/4)*3
-- player_t fields outlive the player's object. leveltime restarts with
-- every map load, including a death reload, so a landing tic left over
-- from the previous map would refuse pickups until leveltime passed it.
addHook("PlayerSpawn",function(p) p.x32inpain,p.x32landed = nil,nil end)
frame("PlayerThink",function(p)
    if not (p.mo and p.mo.valid) then return end
    local pain = P_PlayerInPain(p)
    -- The pain state ended during the previous tic's thinkers.
    if p.x32inpain and not pain then p.x32landed = leveltime-1 end
    p.x32inpain = pain
end)
local function canPickup(p)
    if not p.mo.health or P_PlayerInPain(p) or p.x32inpain then return false end
    local landed = p.x32landed
    return landed == nil or landed >= leveltime
        or leveltime*30/TICRATE - landed*30/TICRATE >= PICKUP_LOCK
end
sonic.canPickup = canPickup
local function cartPlayer(mo)
    return mo.player and mo.skin == "sonic32x"
end
-- p_inter.c:205 and 417 refuse rings, tokens, spheres, fling rings and
-- air bubbles with the same lockout. SRB2's own lockout never ends later.
for _,kind in ipairs({MT_RING,MT_FLINGRING,MT_TOKEN,MT_BLUESPHERE,MT_EXTRALARGEBUBBLE}) do
    addHook("TouchSpecial",function(special,toucher)
        if cartPlayer(toucher) and not canPickup(toucher.player) then return true end
    end,kind)
end

-- 32X Sonic's bubbles, spawned as the cartridge does. Each SRB2 source
-- has the same rule for any character, at its own rate:
-- p_user.c:1547-1556 (P_MovePlayer) breathes once per tick underwater: a
-- small bubble when P_Random()%16 is 0, otherwise a medium one when
-- P_Random()%96 is 0, at the base plus the hitbox height over 1.25, 31
-- units curled or in pain (p_user.c:1482-1487) and 48 otherwise. SRB2's
-- P_DoBubbleBreath has the same odds, but on every tic.
-- p_mobj.c:863-938 (P_MobjCheckWater): crossing into water outside the
-- shallows while falling spills one bubble per whole unit of falling
-- speed, at most eight, each medium when P_Random() < 32 and thrown down
-- at a sixteenth of that speed. Leaving the water spills none. SRB2 spills
-- two per unit, up to 128, a quarter of them medium, both ways.
-- SRB2's own bubbles for him are marked here. On the converted acts
-- enemies.lua removes them along with moving every bubble the cartridge
-- way. Elsewhere the thinker below removes them, and the bubbles move
-- as SRB2 moves them.
-- The cartridge offsets assume upright, full-size hitboxes. Let SRB2
-- place and scale both kinds of bubble when those assumptions fail.
local function cartBubbles(mo)
    return mo.scale == F and not (mo.eflags & MFE_VERTICALFLIP)
end
local function native(mo)
    for p in players.iterate do
        local pm = p.mo
        if not (pm and pm.valid and pm.skin == "sonic32x" and cartBubbles(pm)) then continue end
        if mo.x == pm.x and mo.y == pm.y and mo.z == pm.z+FixedDiv(pm.height,5*(F/4)) then
            return "breath"
        end
        local dx,dy,dz = abs(mo.x-pm.x),abs(mo.y-pm.y),mo.z-pm.z
        if pm.x32wet != nil and pm.x32wet != (pm.eflags & MFE_UNDERWATER != 0)
        and dx <= 255*F/8 and dy <= 255*F/8 and dz >= 0 and dz <= 255*F/4
        and dx % (F/8) == 0 and dy % (F/8) == 0 and dz % (F/4) == 0 then
            return "splash"
        end
    end
end
local own = false
for _,kind in ipairs({MT_SMALLBUBBLE,MT_MEDIUMBUBBLE}) do
    addHook("MobjSpawn",function(mo)
        if not own then mo.x32native = native(mo) end
    end,kind)
    addHook("MobjThinker",function(mo)
        if act() or not mo.valid then return end
        -- New thinkers run in the tic they spawn, so these never show.
        -- P_DoBubbleBreath marks its bubbles with threshold 42 after
        -- spawning them.
        if mo.x32native == "breath" and mo.threshold == 42 or mo.x32native == "splash" then
            P_RemoveMobj(mo)
            return true
        end
    end,kind)
end
-- The cartridge's signed >>. BLUA's >> is unsigned.
local function shift(v, bits)
    local d = 1<<bits
    if v >= 0 then return v/d end
    return -((d-1-v)/d)
end
local function bubble(x,y,z,kind)
    own = true
    local b = P_SpawnMobj(x,y,z,kind)
    own = false
    return b
end
frame("PostThinkFrame",function()
    -- The thinkers that just ran saw leveltime-1.
    local tick = (leveltime-1)*30/TICRATE != (leveltime-2)*30/TICRATE
    for p in players.iterate do
        local mo = p.mo
        if not (mo and mo.valid and mo.skin == "sonic32x") then continue end
        local wet = mo.eflags & MFE_UNDERWATER != 0
        local was = mo.x32wet
        mo.x32wet = wet
        if p.spectator or p.playerstate != PST_LIVE or not cartBubbles(mo) then continue end
        local j = mo.x32jump
        local momz = mo.momz*TICRATE/30
        if j and j.v != nil then momz = j.v end
        if was == false and wet and momz < 0 and mo.watertop-mo.floorz > 24*F then
            for i=1,min(8,abs(shift(momz,16))) do
                local r = {}
                for k=0,5 do r[k] = P_RandomByte() end
                local b = bubble(mo.x+(r[1]<<13)*((r[2] & 1) and 1 or -1),
                    mo.y+(r[3]<<13)*((r[4] & 1) and 1 or -1),mo.z+(r[5]<<14),
                    r[0] < 32 and MT_MEDIUMBUBBLE or MT_SMALLBUBBLE)
                if b and b.valid then b.momz = shift(momz,4) end
            end
        end
        if tick and wet then
            local height = (P_PlayerInPain(p) or p.pflags & (PF_SPINNING|PF_JUMPED)) and 31 or 48
            local z = mo.z+FixedDiv(height*F,5*(F/4))
            if not (P_RandomByte()%16) then bubble(mo.x,mo.y,z,MT_SMALLBUBBLE)
            elseif not (P_RandomByte()%96) then bubble(mo.x,mo.y,z,MT_MEDIUMBUBBLE) end
        end
    end
end)

-- p_inter.c:520-546 pays 100, 200, 500, then 1000 points for every later
-- enemy of a chain. SRB2 (p_inter.c:2609-2624) adds the enemy's spawn
-- health to the chain counter and pays 10000 once it passes 14, so hold
-- 32X Sonic's counter at the last 1000 step. Other characters keep
-- SRB2's chain.
addHook("MobjDeath",function(mo,inflictor,source)
    if mo.flags & MF_ENEMY and source and source.valid and source.player
    and source.skin == "sonic32x" then
        source.player.scoreadd = max(0,min($,14-mo.info.spawnhealth))
    end
end)

-- Extra lives. The level pack redirects _1UP for everyone in converted
-- acts and special stages. Elsewhere use the character pack's own track.
-- SRB2 shares the music and the originless Sound cue across both views.
local function localSonic()
    local p = consoleplayer
    if p and skins[p.skin].name == "sonic32x" then return p end
    if splitscreen then
        p = secondarydisplayplayer
        if p and skins[p.skin].name == "sonic32x" then return p end
    end
end

addHook("MusicChange",function(old,new)
    if (gamestate != GS_LEVEL and gamestate != GS_INTERMISSION)
    or new:lower() != "_1up" or not localSonic() then return end
    local level = rawget(_G,"x32level")
    local kind = level and level.which()
    if kind != "act" and kind != "stage" then return "32LIFE" end
end)

-- In Sound mode SRB2 starts a singular effect with no origin. Replace
-- that channel with a silent copy at the player so we can stop it, then
-- use the usual jingle stack and restore timer (P_PlayLivesJingle).
local oneup = CV_FindVar("1upsound")
local function lifeSound()
    if not (oneup.value or use1upSound) then return end
    local p = localSonic()
    if p and S_IdPlaying(sfx_oneup) and sfxinfo[sfx_oneup].singular then return p end
end
frame("PostThinkFrame",function()
    local p = lifeSound()
    if not (p and p.mo and p.mo.valid) then return end
    S_StartSoundAtVolume(p.mo,sfx_oneup,0)
    S_StopSoundByID(p.mo,sfx_oneup)
    if S_IdPlaying(sfx_oneup) then return end
    P_PlayJingle(p,JT_1UP)
    p.powers[pw_extralife] = extralifetics+1
end)

-- The tally awards lives after the player object is gone. Let the
-- silent replacement finish on its own and trigger once per sound.
local quiet
addHook("MapChange",function() quiet = nil end)
addHook("IntermissionThinker",function()
    if not lifeSound() then quiet = nil return end
    if quiet then return end
    quiet = true
    S_StartSoundAtVolume(nil,sfx_oneup,0)
    P_PlayJingle(nil,JT_1UP)
end)
