local HZ = 30
local shortLock = (HZ/4)*TICRATE/HZ

-- SRB2 routes jump, roll, dash, pain etc. through S_SKIN. These events
-- have no skin slot. Only redirect sounds emitted by 32X Sonic himself.
freeslot("sfx_x32ngs","sfx_x32wdj","sfx_x32dwn","sfx_x323b","sfx_x3235","sfx_x3243")
local playerSounds = {
    [sfx_ngskid]=sfx_x32ngs, [sfx_wdjump]=sfx_x32wdj, [sfx_dwnind]=sfx_x32dwn,
    [sfx_drown]=sfx_x323b, [sfx_shldls]=sfx_x3235, [sfx_s3k43]=sfx_x3243
}
addHook("PostThinkFrame",function()
    for p in players.iterate do
        local mo = p.mo
        if not mo or not mo.valid or mo.skin != "sonic32x" then continue end
        for original,sample in pairs(playerSounds) do
            if S_SoundPlaying(mo,original) then
                S_StopSoundByID(mo,original)
                S_StartSound(mo,sample)
            end
        end
    end
end)

local function isChain(t)
    return t.type == MT_SMALLGRABCHAIN or t.type == MT_BIGGRABCHAIN
end

-- Cartridge homing targets that P_LookForEnemies leaves out: the grab ends
-- of swinging chains, Egg Guards still behind their shields and the
-- shields themselves, even shattered ones. p_user.c:920-991
-- PIT_LookForTarget takes any MF2_ENEMY or MF2_SHOOTABLE object with
-- health, and info.c gives the guard MF2_ENEMY and its shield
-- MF2_SHOOTABLE and one hit point, which a shatter keeps. It takes the
-- closest by 3D distance between bases within 512 units, not above the
-- top of Sonic's hitbox and not behind him, without a sight check.
-- P_LookForTarget only visits blockmap cells within 512 units
-- (p_user.c:993-1039). Skip anything farther first: the approximate
-- distance of an object across the map overflows and turns negative.
local function cartTarget(mo, target)
    local reach = 512*FRACUNIT
    local function distance(t)
        local dx,dy,dz = t.x-mo.x,t.y-mo.y,t.z-mo.z
        if abs(dx) >= reach or abs(dy) >= reach or abs(dz) >= reach then return nil end
        return P_AproxDistance(P_AproxDistance(dx,dy),dz)
    end
    local best, limit = nil,reach
    if target then limit = min(limit,distance(target) or reach) end
    for t in mobjs.iterate() do
        if isChain(t) then
            if not t.tracer then continue end
        elseif t.type == MT_EGGGUARD then
            -- An unshielded guard is shootable, so SRB2 already finds it.
            if t.health <= 0 or t.flags & MF_SHOOTABLE then continue end
        elseif t.type != MT_EGGSHIELD or t.health <= 0 then
            continue
        end
        if t.z > mo.z+mo.height then continue end
        local dist = distance(t)
        if dist == nil then
            if t != target then continue end
            dist = limit
        end
        -- SRB2 itself aims at shields (MF2_INVERTAIMABLE), so keep its pick.
        if (dist < limit or t == target) and cos(R_PointToAngle2(mo.x,mo.y,t.x,t.y)-mo.angle) >= 0 then
            best, limit = t,dist
        end
    end
    return best
end

-- Keep an unsuccessful second jump available until a target comes into reach.
addHook("AbilitySpecial", function(p)
    if not (p.mo and p.mo.valid and p.mo.skin == "sonic32x") then return end
    if p.pflags & PF_THOKKED then return end
    local enemy = P_LookForEnemies(p, true, false)
    local lock = cartTarget(p.mo,enemy)
    if lock then
        -- p_user.c:1108-1115: 2*TICRATE*2 ticks of homing.
        p.mo.x32lock = lock
        p.mo.x32lockend = leveltime + 4*TICRATE
        p.mo.x32spinheld = p.cmd.buttons & BT_SPIN
        p.pflags = $|PF_THOKKED
        S_StartSound(p.mo,sfx_thok)
        return true
    elseif not enemy then
        S_StartSound(p.mo, sfx_x32ngs)
        return true
    end
    -- SRB2 divides actionspd by 1.5 for CA_HOMINGTHOK.
    p.actionspd = 45*FRACUNIT*HZ/TICRATE
end)

-- SRB32X p_user.c runs at 30 Hz. Sample its piecewise-linear movement at
-- SRB2's tick boundaries. Carry the division remainder between samples so
-- a jump clears the exact same ledge, down to the last fixed-point bit.
local function sample(before, after, left, remainder)
    local total = before*left + after*(HZ-left) + remainder
    local move = total/TICRATE
    return move, total - move*TICRATE
end

local function advanceVertical(mo, j, gravity)
    j.water = mo.eflags & MFE_UNDERWATER
    local before = j.v
    local left = min(HZ, j.left)
    if j.left < HZ then
        j.v = $ + gravity
        if j.pending and j.v > 0 then j.v = $/2 end
        j.pending = false
        j.left = $ + TICRATE
    end
    j.left = $ - HZ
    -- A short or underwater jump can peak between samples. Show that peak
    -- for one frame and carry the skipped descent into the following frame.
    if before > 0 and j.v < 0 and left > 0 then
        mo.momz, j.remainder = sample(before, 0, left, j.remainder)
        j.remainder = $ + j.v*(HZ-left)
    else
        mo.momz, j.remainder = sample(before, j.v, left, j.remainder)
    end
    -- P_CheckGravity runs after movement and doubles gravity at zero.
    j.expected = mo.momz + (mo.momz == 0 and 2 or 1)*gravity
end

-- Techno Hill gas jets fire once when the first steam frame starts.
-- The cartridge uses seven two-tic frames and a fifteen-tic pause.
-- SRB2 normally checks contact for two tics and applies 20 units at 35 Hz.
local function ventMap()
    return gamestate == GS_LEVEL and gamemap >= spstage_start+3 and gamemap <= spstage_start+5
end

addHook("MapThingSpawn",function(jet)
    if ventMap() then
        jet.flags = ($ & ~MF_SPECIAL)|MF_NOGRAVITY
        jet.tics = -1
    end
end,MT_STEAM)

addHook("MobjThinker",function(jet)
    if not ventMap() then return end
    local time = leveltime*HZ/TICRATE
    -- At the first recorded input the cartridge has already run its
    -- four-second level intro. Spawn tics are randomized to one or two.
    if not jet.x32burst then
        jet.x32burst = 27+P_RandomKey(2)-(4*HZ+1)%29
    end
    local phase = (time+29-jet.x32burst)%29
    jet.frame = min(6,phase/2)
    if phase >= 14 then jet.flags2 = $|MF2_DONTDRAW
    else jet.flags2 = $ & ~MF2_DONTDRAW end
    if time < jet.x32burst then return true end
    jet.x32burst = $+29
    S_StartSound(jet,P_RandomKey(8) and jet.info.painsound or jet.info.deathsound)
    for p in players.iterate do
        local mo = p.mo
        if not mo or not mo.valid or not mo.health or p.spectator or P_PlayerInPain(p)
        or mo.z < jet.z or mo.z > jet.z+8*FRACUNIT
        or P_AproxDistance(mo.x-jet.x,mo.y-jet.y) > jet.radius+mo.radius then continue end
        P_ResetPlayer(p)
        if mo.skin == "sonic32x" then
            mo.state = S_PLAY_FALL
            local j = {v=20*FRACUNIT,left=TICRATE,remainder=0,cut=true}
            mo.x32jump,mo.x32ground,mo.x32shell = j,false,nil
            advanceVertical(mo,j,P_GetMobjGravity(mo))
            j.launch = mo.momz
        else
            -- The vent fires on the cartridge's cycle. Its push on other
            -- characters is SRB2's own (p_inter.c:413-433).
            mo.eflags = $|MFE_SPRUNG
            mo.momz = P_MobjFlip(jet)*FixedMul(jet.info.mass,FixedSqrt(FixedMul(jet.scale,mo.scale)))
            if p.panim != PA_FALL then mo.state = S_PLAY_FALL end
        end
    end
    return true
end,MT_STEAM)

-- A title replay ends inside P_Ticker, which then finishes the tic with
-- the level torn down (g_demo.c G_StopDemo), so check the game state first.
local function canSpring(spring, mo)
    return gamestate == GS_LEVEL and mo.player and mo.skin == "sonic32x" and spring.health and mo.health
        and not mo.player.spectator and not mo.player.powers[pw_carry]
        and not (mo.eflags & (MFE_SPRUNG|MFE_VERTICALFLIP))
        and not (spring.eflags & MFE_VERTICALFLIP)
        and mo.scale == FRACUNIT and spring.scale == FRACUNIT
end

-- Reuse collision placement and sound, but sample both launch axes
-- at the cartridge rate. The PC launch has a different speed and arc.
local function launch(spring,mo)
    if not canSpring(spring,mo) or not (spring.flags & MF_SPRING)
    or mo.z > spring.z+spring.height or mo.z+mo.height < spring.z then return end
    local diag = spring.type == MT_YELLOWDIAG or spring.type == MT_REDDIAG
    local lock = diag or mo.player.homing
    if not P_DoSpring(spring,mo) then return end
    local yellow = spring.type == MT_YELLOWSPRING or spring.type == MT_YELLOWDIAG
    local speed = (yellow and 20 or 32)*FRACUNIT
    local j = {v=speed,left=TICRATE,remainder=0,cut=true}
    mo.x32jump,mo.x32shell,mo.x32ground,mo.x32move = j,nil,false,nil
    if diag then P_InstaThrust(mo,spring.angle,speed*HZ/TICRATE) end
    mo.x32lockuntil = lock and leveltime+TICRATE or nil
    advanceVertical(mo,j,P_GetMobjGravity(mo))
    j.launch = mo.momz
    return true
end
for _,kind in ipairs({MT_YELLOWSPRING,MT_REDSPRING,MT_YELLOWDIAG,MT_REDDIAG}) do
    addHook("MobjCollide",launch,kind)
end

-- Sideways springs roll the player immediately, even in midair.
local function horizontalSpring(spring, mo)
    if not canSpring(spring, mo) or not (spring.flags & MF_SPRING)
    or mo.z > spring.z + spring.height or mo.z + mo.height < spring.z then return end
    if not P_DoSpring(spring, mo) then return end
    mo.player.pflags = $ | PF_SPINNING
    mo.state = S_PLAY_ROLL
    mo.height = P_GetPlayerSpinHeight(mo.player)
    mo.z, mo.momz = spring.z, 0
    mo.x32move,mo.x32ground,mo.x32shell = nil,false,nil
    mo.x32lockuntil = leveltime+shortLock
    -- A sideways launch over a pit starts with one zero-velocity step.
    -- The engine applies double gravity to that step.
    mo.x32jump = {v=0,left=TICRATE-HZ,remainder=0,cut=true,
        launch=0,expected=2*P_GetMobjGravity(mo)}
    local speed = spring.type == MT_YELLOWHORIZ and 40 or 60
    P_InstaThrust(mo, spring.angle, speed*FRACUNIT*HZ/TICRATE)
    return true
end
addHook("MobjCollide", horizontalSpring, MT_YELLOWHORIZ)
addHook("MobjCollide", horizontalSpring, MT_REDHORIZ)

-- Only a bounce off the top of a Spring Shell arms the delayed curl.
addHook("MobjCollide", function(shell, mo)
    if not canSpring(shell, mo) then return end
    local gap = mo.z - (shell.z + shell.height)
    if not ((gap > 0 and gap + mo.momz <= 0)
        or (gap > -12*FRACUNIT and gap < 0)) then return end
    local homing = mo.player.homing
    if not P_DoSpring(shell, mo) then return end
    mo.x32lockuntil = homing and leveltime+shortLock or nil

    local j = {v=22*FRACUNIT, left=TICRATE, remainder=0, cut=true}
    mo.x32jump, mo.x32shell, mo.x32ground = j, true, false
    advanceVertical(mo, j, P_GetMobjGravity(mo))
    -- Collision checks can run either before or after vertical movement.
    j.launch = mo.momz
    return false
end, MT_SPRINGSHELL)

local function curl(p, mo)
    p.pflags = ($ & ~(PF_THOKKED|PF_NOJUMPDAMAGE|PF_STARTJUMP)) | PF_JUMPED
    mo.state = S_PLAY_JUMP
    mo.height = P_GetPlayerSpinHeight(p)
end

-- The cartridge stops steering as soon as a multi-hit target takes
-- damage, even on the final hit. Leave the attack spent and keep the
-- engine's reflected velocity. Otherwise next tic's failed lock turns
-- into an upright, harmless spring launch.
addHook("MobjDamage",function(target,mo,source,damage,kind)
    if kind or not (mo and mo == source and mo.player and mo.skin == "sonic32x")
    or target.info.spawnhealth <= 1 or not (target.flags & (MF_BOSS|MF_ENEMY)) then return end
    local p = mo.player
    if not (p.homing and p.pflags & PF_JUMPED and p.pflags & PF_THOKKED) then return end
    p.homing,mo.tracer = 0,nil
    mo.x32jump = {recoil=true,cut=true,left=TICRATE,remainder=0}
end)

-- p_inter.c:349-384: either face of an Egg Guard's shield ends homing and
-- halves and reverses Sonic's vertical speed. The front pushes him along
-- its facing at his own speed. The back shatters it and sends him back
-- at half speed. The shield keeps its hit point and its MF_SPECIAL, so
-- the shattered shield can be hit, blocked from the front and shattered
-- again: p_inter.c:378-381 restarts S_EGGSHIELDBREAK's TICRATE/2 and
-- relaunches it at 3 units along its facing and 4 up.
addHook("TouchSpecial",function(shield,mo)
    local broken = shield.state == S_EGGSHIELDBREAK
    if mo.skin != "sonic32x" then
        -- SRB2 has no contact with a shattered shield.
        if broken then return true end
        return
    end
    -- p_inter.c:349-385 runs once per cartridge move. SRB2 finds the same
    -- overlap several times in one tic, and each pass would halve and
    -- reverse Z again. Keep the first.
    if mo.x32shield == leveltime then return true end
    mo.x32shield = leveltime
    local p = mo.player
    if mo.x32lock then
        -- The homing step ends here. Fall on from the contact at 30 Hz.
        mo.x32lock = nil
        mo.x32jump = {recoil=true,cut=true,left=TICRATE,remainder=0}
    end
    p.homing = 0
    local front = cos(R_PointToAngle2(shield.x,shield.y,mo.x,mo.y)-shield.angle) >= 0
    if front and not broken then
        -- The engine pushes, reverses Z and makes the guard recoil.
        mo.momz = $/2
        return
    end
    mo.momz = -mo.momz/2
    if front then
        local speed = max(FRACUNIT,P_AproxDistance(mo.momx,mo.momy))
        mo.momx,mo.momy = P_ReturnThrustX(shield.angle,speed),P_ReturnThrustY(shield.angle,speed)
        S_StartSound(mo,shield.info.painsound)
    else
        mo.momx,mo.momy = -mo.momx/2,-mo.momy/2
        P_SetMobjStateNF(shield,S_EGGSHIELDBREAK)
        -- Cartridge ticks, counted by the shield's thinker in enemies.lua,
        -- which runs a late tick if it already thought this tic.
        shield.tics = 15
        shield.x32late = shield.x32thought == leveltime
        P_InstaThrust(shield,shield.angle,3*FRACUNIT)
        shield.momz = 4*FRACUNIT
        shield.flags = $ & ~MF_NOGRAVITY
        S_StartSound(mo,sfx_wbreak)
    end
    return true
end,MT_EGGSHIELD)

-- S_SKIN disables SRB2's shield actions, its Attraction dash and its
-- second-jump Whirlwind. These are P_MovePlayer's, all on a fresh Spin
-- while curled. Skip SRB2's piercing stomp and ground fire. An ordinary
-- attacking jump already reflects full downward speed on enemies and monitors.
local function shieldAction(p, mo)
    if p.powers[pw_super] then return false end
    local shield = p.powers[pw_shield] & SH_NOSTACK
    if shield == SH_ARMAGEDDON then
        -- The cartridge detonates even after a homing attack.
        P_BlackOw(p)
    elseif shield == SH_WHIRLWIND and not (p.pflags & PF_THOKKED) then
        -- An uncurled 12-unit jump at 30 Hz, vulnerable and without homing.
        p.pflags = ($ & ~(PF_JUMPED|PF_SPINNING|PF_STARTJUMP))|PF_THOKKED
        mo.state = S_PLAY_FALL
        mo.x32jump = {v=12*FRACUNIT,recoil=true,cut=true,left=TICRATE,remainder=0}
        S_StartSound(mo,sfx_wdjump)
    elseif (p.powers[pw_shield] & ~(SH_FORCEHP|SH_STACK)) == SH_FORCE
    and not (p.pflags & PF_THOKKED) then
        -- Stop dead horizontally and keep falling. SRB2 also stops the fall.
        p.pflags = $|PF_THOKKED
        -- move() resumes from rmom, which P_MovePlayer took before this.
        mo.momx,mo.momy,p.rmomx,p.rmomy,mo.x32move = 0,0,0,0,nil
        if mo.x32jump then mo.x32jump.recoil = true end
        S_StartSound(mo,sfx_ngskid)
        local flash = P_SpawnMobj(mo.x,mo.y,mo.z,MT_GHOST)
        if flash and flash.valid then flash.state = S_FORC21 end
    elseif shield == SH_ELEMENTAL and not (mo.x32jump and mo.x32jump.slam and mo.momz < 0) then
        -- Elemental can stomp again after a rebound, even with homing spent.
        p.pflags = ($ & ~(PF_SPINNING|PF_STARTJUMP|PF_NOJUMPDAMAGE))|PF_THOKKED
        mo.momx,mo.momy,p.rmomx,p.rmomy,mo.x32move = 0,0,0,0,nil
        P_SetObjectMomZ(mo,-28*FRACUNIT*HZ/TICRATE,false)
        mo.x32jump = {slam=true,cut=true,left=TICRATE,remainder=0}
        S_StartSound(mo,sfx_x3243)
    else
        return false
    end
    return true
end

-- A fresh Spin also cancels homing without refunding it.
addHook("JumpSpinSpecial",function(p)
    local mo = p.mo
    if mo.skin != "sonic32x" or p.pflags & PF_SPINDOWN then return end
    local used = shieldAction(p, mo)
    if p.homing or mo.x32lock then
        p.homing,mo.tracer,mo.x32lock = 0,nil,nil
        S_StartSound(mo,sfx_x32ngs)
    end
    if used then return true end
end)

-- The cartridge shows no lock-on marker, and has no Elemental fire trail.
-- Markers are scenery, and SRB2 names their player only after spawning.
local markers = {}
addHook("MobjSpawn",function(marker) markers[#markers+1] = marker end,MT_LOCKON)
addHook("PostThinkFrame",function()
    for i,marker in ipairs(markers) do
        local p = marker.valid and marker.drawonlyforplayer
        if p and p.mo and p.mo.valid and p.mo.skin == "sonic32x" then
            marker.flags2 = $|MF2_DONTDRAW
        end
        markers[i] = nil
    end
end)
addHook("MobjThinker",function(fire)
    local owner = fire.target
    if owner and owner.valid and owner.player and owner.skin == "sonic32x" then
        P_RemoveMobj(fire)
        return true
    end
end,MT_SPINFIRE)

-- SRB32X treats both grab-chain sizes as spinning carries. Grab only
-- on descent, then let the engine move the player with the chain.
local function grab(chain, mo)
    local p = mo.player
    if not p or mo.skin != "sonic32x" or not chain.tracer or not mo.health
    or p.spectator or p.powers[pw_carry] or p.powers[pw_flashing]
    or mo.momz > 0 or mo.z > chain.z+chain.height or mo.z+mo.height < chain.z then return end
    P_ResetPlayer(p)
    mo.tracer, mo.x32lock = chain,nil
    p.powers[pw_carry] = CR_MACESPIN
    p.pflags = $|PF_JUMPSTASIS
    mo.state = S_PLAY_ROLL
    mo.height = P_GetPlayerSpinHeight(p)
    S_StartSound(mo,sfx_spin)
    return true
end
addHook("TouchSpecial",grab,MT_BIGGRABCHAIN)
addHook("TouchSpecial",grab,MT_SMALLGRABCHAIN)

-- p_user.c:1041-1082 P_HomingAttack: 30 units a tick toward the target's
-- base. A chain end must still swing; anything else must keep its health.
local function homeToLock(p,mo)
    local target = mo.x32lock
    local spin = p.cmd.buttons & BT_SPIN
    local cancel = spin and not mo.x32spinheld
    mo.x32spinheld = spin
    if not (target and target.valid and (p.pflags & PF_THOKKED) and (p.pflags & PF_JUMPED)
    and (isChain(target) and target.tracer or not isChain(target) and target.health > 0))
    or P_IsObjectOnGround(mo) or cancel or leveltime >= mo.x32lockend then
        if cancel then S_StartSound(mo,sfx_x32ngs) end
        mo.x32lock = nil
        return false
    end
    local dx,dy,dz = target.x-mo.x,target.y-mo.y,target.z-mo.z
    local dist = max(FRACUNIT,P_AproxDistance(P_AproxDistance(dx,dy),dz))
    local speed = min(dist,30*FRACUNIT*HZ/TICRATE)
    mo.momx,mo.momy = FixedMul(FixedDiv(dx,dist),speed),FixedMul(FixedDiv(dy,dist),speed)
    mo.momz = FixedMul(FixedDiv(dz,dist),speed)
    p.drawangle = R_PointToAngle2(mo.x,mo.y,target.x,target.y)
    return true
end

-- P_PlayerThink kills the controls while exiting, but movement goes on.
local function active(p, mo)
    return mo.health and not p.spectator
        and not p.powers[pw_carry] and not p.powers[pw_nocontrol]
        and not (p.pflags & (PF_SLIDING|PF_STASIS|PF_SHIELDABILITY|PF_NOJUMPDAMAGE))
        and not (mo.eflags & (MFE_VERTICALFLIP|MFE_GOOWATER))
        and (not (mo.eflags & MFE_SPRUNG) or mo.x32shell or mo.x32jump and mo.x32jump.launch != nil)
        and not (mo.flags & MF_NOGRAVITY) and not (mo.flags2 & MF2_TWOD)
        and not twodlevel and mo.scale == FRACUNIT and not P_PlayerInPain(p)
end

local function inputLocked(mo)
    return mo.x32lockuntil and leveltime < mo.x32lockuntil
end

-- Give the host normal forward input for facing, animation, autobrake and
-- landing. The synced command heading already carries the camera direction.
addHook("PreThinkFrame",function()
    for p in players.iterate do
        local cmd,mo = p.cmd,p.mo
        if p.exiting and mo and mo.valid and mo.skin == "sonic32x" then
            cmd.forwardmove,cmd.sidemove,cmd.buttons = 0,0,0
            continue
        end
        if not (cmd.buttons & BT_CUSTOM1) or cmd.forwardmove or cmd.sidemove then continue end
        if not mo or not mo.valid or mo.skin != "sonic32x" or not active(p,mo)
        or p.homing or mo.x32lock or mo.standingslope or p.pflags & PF_SPINNING then continue end
        if not inputLocked(mo) then cmd.forwardmove,mo.x32pedal = 50,leveltime end
    end
end)

local rollSpeed = 5*FRACUNIT*HZ/TICRATE

local function roll(p,mo)
    p.pflags = $|PF_SPINNING
    mo.state = S_PLAY_ROLL
    mo.height = P_GetPlayerSpinHeight(p)
end

-- The host compares speed to five units per *host* tic before PlayerThink.
-- Intercept only the narrow band in which it would charge instead of roll.
addHook("SpinSpecial",function(p)
    local mo = p.mo
    if not mo or mo.skin != "sonic32x" or p.speed < rollSpeed or p.speed > 5*FRACUNIT
    or p.pflags & (PF_SPINDOWN|PF_SPINNING|PF_JUMPED)
    or mo.momz or not P_IsObjectOnGround(mo) or mo.standingslope or not active(p,mo) then return end
    roll(p,mo)
    p.pflags = $|PF_SPINDOWN
    S_StartSound(mo,sfx_spin)
    return true
end)

-- Curl as descent starts, before the next tick processes jump input.
addHook("ThinkFrame", function()
    for p in players.iterate do
        local mo = p.mo
        if not (mo and mo.valid and mo.skin == "sonic32x") then continue end
        -- A roll carried off a ledge survives landing without holding Spin.
        -- P_PlayerHitFloor clears the flag, then halves unsteered motion.
        local m = mo.x32move
        if m and m.rolling and mo.eflags & MFE_JUSTHITFLOOR
        and not (p.pflags & PF_SPINNING) and mo.health and not mo.momz
        and not p.powers[pw_carry] and not P_PlayerInPain(p) then
            if not (p.cmd.forwardmove or p.cmd.sidemove or p.cmomx or p.cmomy) then
                mo.momx,mo.momy = mo.momx*2,mo.momy*2
            end
            roll(p,mo)
        end
        -- P_PlayerHitFloor ends the score chain unless Sonic stays rolling.
        if mo.eflags & MFE_JUSTHITFLOOR and not (p.pflags & PF_SPINNING) then
            p.scoreadd = 0
        end
        if not mo.health or p.powers[pw_carry] or P_IsObjectOnGround(mo)
        or P_PlayerInPain(p) then
            mo.x32shell = nil
            continue
        end
        local lock = mo.x32lock
        if (p.homing and (p.pflags & PF_THOKKED) and mo.tracer
        and mo.tracer.valid and not mo.tracer.health)
        or (lock and lock.valid and not isChain(lock) and lock.health <= 0) then
            -- A destroyed homing target leaves Sonic curled for another lock
            -- (p_user.c:1507-1524).
            p.homing,mo.x32lock = 0,nil
            mo.momx, mo.momy = mo.momx/2, mo.momy/2
            local speed = max(8*FRACUNIT, mo.momz*TICRATE/(2*HZ))
            mo.x32jump = {v=speed, left=TICRATE, remainder=0, cut=true, expected=mo.momz}
            curl(p, mo)
        elseif mo.x32shell and mo.state != S_PLAY_SPRING then
            mo.x32shell = nil
        elseif mo.x32shell and mo.momz < 0 then
            mo.x32shell = nil
            curl(p, mo)
        end
    end
end)

local function vertical(p, mo)
    local j = mo.x32jump
    local wasGrounded = mo.x32ground
    mo.x32ground = P_IsObjectOnGround(mo) and not mo.momz
    if mo.x32ground or (p.pflags & PF_THOKKED and not (j and (j.recoil or j.slam))) then
        mo.x32jump = nil
        return
    end

    local gravity = P_GetMobjGravity(mo)
    if (p.pflags & PF_STARTJUMP) and mo.z == mo.floorz+1 and mo.momz > 0 then
        -- P_DoJump raises z by one fixed-point bit. Leave moving-platform
        -- boosts, enemy rebounds and other nonstandard launches alone.
        local factor = (mo.eflags & MFE_UNDERWATER) and 38338 or FRACUNIT
        local native = FixedMul(39*FRACUNIT/4, factor)
        if mo.momz != FixedMul(native, p.jumpfactor) then
            mo.x32jump = nil
            return
        end
        j = {v=12*factor, left=TICRATE, remainder=0}
        mo.x32jump = j
    elseif wasGrounded and mo.momz == 2*gravity then
        -- Walked off an edge. SRB2 already spent one tick at zero velocity.
        j = {v=0, left=TICRATE-HZ, remainder=0, cut=true}
        mo.x32jump = j
    elseif not j then
        return
    elseif j.slam and mo.momz > 0 then
        j.slam,j.recoil,j.left,j.remainder = nil,true,TICRATE,0
        j.v = mo.momz*TICRATE/HZ
    elseif (j.slam or j.recoil) and j.expected == nil then
        -- Contacts can run on either side of this tic's vertical movement.
        -- A Whirlwind jump sets its cartridge velocity directly.
        if j.v == nil then j.v = mo.momz*TICRATE/HZ end
    elseif j.launch != nil and mo.momz == j.launch then
        j.launch = nil -- spring fired after movement, first step still pending
        return
    elseif not j.cut and not (p.pflags & PF_STARTJUMP)
    and j.expected > 0 and mo.momz == j.expected/2 then
        -- SRB2 has already cut this tick's momentum. Cut the next cartridge
        -- step once, preserving the unconsumed part of the previous step.
        j.cut = true
        j.pending = true
    elseif j.water and not (mo.eflags & MFE_UNDERWATER) and j.v > 0 and mo.momz > 0 then
        -- The engine boosts a sampled velocity as the player's midpoint
        -- clears the surface. Apply the boost to the 30 Hz velocity once
        -- instead, retaining our gravity clock for the rest of the arc.
        j.v = FixedMul(j.v,111855)
        j.left = TICRATE
    elseif j.expected < 0 and mo.momz > 0 and (abs(mo.momz+j.expected) <= 2*abs(gravity)
    or not (p.pflags & PF_STARTJUMP) and abs(2*mo.momz+j.expected) <= 2*abs(gravity)) then
        -- An enemy or monitor reversed the descent, before or after this
        -- tic's gravity. P_TouchSpecialThing reverses the 30 Hz velocity, so
        -- keep the cartridge arc instead of SRB2's lower 35 Hz rebound.
        -- If Jump was already up, both games halve the bounce on the next
        -- tick (p_user.c:1126-1129), as SRB2 just did.
        j.v,j.left,j.remainder,j.cut,j.pending = mo.momz*TICRATE/HZ,TICRATE,0,true,false
    elseif mo.momz != j.expected then
        -- The engine hit a ceiling or applied another external impulse.
        mo.x32jump = nil
        return
    end

    advanceVertical(mo, j, gravity)
end

local function thrust(x, y, angle, amount)
    return x + P_ReturnThrustX(angle, amount), y + P_ReturnThrustY(angle, amount)
end

-- One cartridge step, in map units per 30 Hz tick. Use the same approximate
-- distance for steering, rolling and the speed cap as P_MovePlayer does.
local function steer(p, mo, x, y)
    local speed = P_AproxDistance(x, y)
    local rolling = p.pflags & PF_SPINNING
    local ground = P_IsObjectOnGround(mo)
    local cmd = p.cmd
    local top = (rolling and 80 or 30)*FRACUNIT
    local locked = inputLocked(mo)
    local gas = not locked and (cmd.buttons & BT_CUSTOM1)
    if (cmd.forwardmove or cmd.sidemove) and not locked then
        local forward,side = cmd.forwardmove,cmd.sidemove
        if gas and not rolling and side then
            -- P_MovePlayer adds a quarter of one D-pad axis before finding
            -- the heading. Keep the ratio for scaled diagonals and sticks.
            forward,side = 4*forward+max(abs(forward),abs(side)),4*side
        end
        local angle = (cmd.angleturn << 16)
            + R_PointToAngle2(0, 0, forward*FRACUNIT, -side*FRACUNIT)
        local acc = (rolling and 1 or 3)*FRACUNIT/8
        if p.powers[pw_sneakers] then acc = $*2 end
        if mo.eflags & MFE_UNDERWATER then acc = $/4 end
        if rolling then
            top = min(top, speed)
        else
            if not (p.pflags & PF_JUMPED) then
                if not gas and FixedMul(x, cos(angle)) + FixedMul(y, sin(angle)) < 0 then
                    acc = $*2
                end
                if ground and speed then
                    x, y = thrust(28*x, 28*y, angle, speed)
                    x, y = x/29, y/29
                end
            end
            if speed < 10*FRACUNIT then
                acc = FixedMul(acc, 2*FRACUNIT - speed/10)
            end
        end
        x, y = thrust(x, y, angle, acc)
        speed = P_AproxDistance(x, y)
    -- Gas alone preserves a roll without accelerating or steering it.
    elseif ground and not gas and speed <= top then
        local drag = rolling and FRACUNIT/4 or FRACUNIT
        if speed <= FRACUNIT/16 then return 0, 0 end
        if speed < drag then return x*7/8, y*7/8 end
        return thrust(x, y, R_PointToAngle2(0, 0, x, y), -drag)
    end
    if speed > top then
        return thrust(x, y, R_PointToAngle2(0, 0, x, y), top-speed)
    end
    return x, y
end

local function move(p, mo)
    if not (p.rmomx or p.rmomy or p.cmd.forwardmove or p.cmd.sidemove) then
        mo.x32move = nil
        return
    end
    -- rmom is the pre-input velocity with conveyor motion removed. If the
    -- world changed it (wall slide, landing, etc.), resume from that result.
    local m = mo.x32move
    if not m or p.rmomx != m.dx or p.rmomy != m.dy then
        m = {x=p.rmomx*TICRATE/HZ, y=p.rmomy*TICRATE/HZ, left=0, rx=0, ry=0}
        mo.x32move = m
    end
    local x, y = m.x, m.y
    local left = min(HZ, m.left)
    if m.left < HZ then
        m.x, m.y = steer(p, mo, x, y)
        m.left = $ + TICRATE
    end
    m.left = $ - HZ
    m.dx, m.rx = sample(x, m.x, left, m.rx)
    m.dy, m.ry = sample(y, m.y, left, m.ry)
    mo.momx, mo.momy = m.dx + p.cmomx, m.dy + p.cmomy
    mo.friction = FRACUNIT -- steer already applied drag
    m.rolling = (p.pflags & (PF_SPINNING|PF_JUMPED)) == PF_SPINNING
end

local function fitGap(p,mo)
    local clearance = mo.ceilingz-mo.floorz
    if clearance < P_GetPlayerSpinHeight(p) or clearance >= P_GetPlayerHeight(p)
    or p.pflags & (PF_JUMPED|PF_SPINNING) then return false end
    P_ResetScore(p)
    roll(p,mo)
    return true
end

-- Moving geometry can crush a standing player before PlayerThink runs.
-- Block only that hit, and only if the smaller hitbox actually fits.
addHook("ShouldDamage",function(mo,inflictor,source,damage,kind)
    if kind == DMG_CRUSHED and mo.skin == "sonic32x" and active(mo.player,mo)
    and fitGap(mo.player,mo) then return false end
end,MT_PLAYER)

local function step()
    return leveltime*HZ/TICRATE != (leveltime-1)*HZ/TICRATE
end

-- P_MovePlayer's skid is only dust and a sound: no skid state, and only
-- above 12.5 units per tick with the controls more than 90 degrees back.
local function skid(p, mo)
    if not step() then return end
    local cmd,t = p.cmd,max(0,(mo.x32skid or 0)-1)
    if P_IsObjectOnGround(mo) and not (p.pflags & (PF_JUMPED|PF_SPINNING)) then
        if t > 0 then
            if t & 1 then
                local dust = P_SpawnMobj(mo.x,mo.y,mo.z,MT_SPINDUST)
                if dust and dust.valid then P_SetObjectMomZ(dust,FRACUNIT*HZ/TICRATE,false) end
            end
        -- ControlDirection ignores the pedal's added forward input.
        elseif (cmd.forwardmove or cmd.sidemove) and mo.x32pedal != leveltime
        and P_AproxDistance(p.rmomx,p.rmomy)*TICRATE/HZ >= 25*FRACUNIT/2 then
            local input = (cmd.angleturn<<16)
                + R_PointToAngle2(0,0,cmd.forwardmove*FRACUNIT,-cmd.sidemove*FRACUNIT)
            local turn = input - R_PointToAngle2(0,0,p.rmomx,p.rmomy)
            if turn > ANGLE_90 or turn < -ANGLE_90 then
                t = HZ/2
                S_StartSound(mo,sfx_skid)
            end
        end
    end
    mo.x32skid = t
end

-- p_user.c:1534-1544 P_MovePlayer splashes while running or charging in
-- shallow water: above 25 units per tick or during a spindash charge,
-- with no vertical motion, on every fifth cartridge tick, at the player's
-- own position. SRB2's splash above runspeed every fifth SRB2 tic, a
-- radius behind the player (p_user.c:8570-8594), is removed below.
local function splash(p, mo)
    if not step() or (leveltime*HZ/TICRATE) % (HZ/6) or mo.momz then return end
    local top = mo.watertop
    if not (mo.eflags & MFE_TOUCHWATER) or mo.z+mo.height < top or mo.z > top then return end
    if P_AproxDistance(p.rmomx,p.rmomy)*TICRATE/HZ <= 25*FRACUNIT
    and not (p.pflags & PF_STARTDASH) then return end
    local water = P_SpawnMobj(mo.x,mo.y,top,MT_SPLISH)
    if water and water.valid then S_StartSound(water,sfx_wslap) end
end
addHook("MobjSpawn",function(water)
    for p in players.iterate do
        local mo = p.mo
        if mo and mo.valid and mo.skin == "sonic32x" and water.z == mo.watertop
        and water.x == mo.x-FixedMul(mo.radius,cos(mo.angle))
        and water.y == mo.y-FixedMul(mo.radius,sin(mo.angle)) then
            water.x32native = true
        end
    end
end,MT_SPLISH)
addHook("MobjThinker",function(water)
    if not water.x32native then return end
    S_StopSound(water)
    P_RemoveMobj(water)
    return true
end,MT_SPLISH)

-- P_DoPlayerPain (p_inter.c:598-616) lifts Sonic one fixed-point bit and
-- hops 6.9 units per 30 Hz tick (4 underwater), then p_user.c:368-382
-- P_PlayerZMovement moves and pulls him down half a unit (a sixth under
-- water) each tick. It throws him back six units against his own motion,
-- not away from the hazard.
addHook("MobjDamage",function(mo)
    if mo.skin != "sonic32x" then return end
    mo.x32hurt = (mo.momx or mo.momy) and R_PointToAngle2(0,0,mo.momx,mo.momy) or mo.angle
    mo.x32hurtz, mo.x32hurtwater = mo.z, mo.eflags & MFE_UNDERWATER
end,MT_PLAYER)

-- Start the hop at the end of the tic of the hit. A contact during
-- Sonic's own move has already carried him a whole tic at SRB2's launch.
-- Put him where the 30 Hz hop is 30/35 of a tick in instead. A hit after
-- his move, from an enemy's own thinker, starts the hop with the next tic.
addHook("PostThinkFrame",function()
    for p in players.iterate do
        local mo = p.mo
        if not (mo and mo.valid) or mo.x32hurtz == nil then continue end
        local z = mo.x32hurtz
        mo.x32hurtz = nil
        if mo.skin != "sonic32x" or mo.x32hurt == nil or not P_PlayerInPain(p)
        or mo.scale != FRACUNIT or mo.eflags & MFE_VERTICALFLIP
        or mo.flags2 & MF2_TWOD or twodlevel then continue end
        local v = mo.x32hurtwater and 4*FRACUNIT or 452198
        local j = {v=v,left=TICRATE,remainder=0,cut=true}
        if mo.z > z+1 then
            j.left, j.remainder = TICRATE-HZ, v*HZ%TICRATE
            mo.z = z+1+v*HZ/TICRATE
        end
        j.expected, j.thrust = mo.momz, mo.x32hurt
        mo.x32pain = j
    end
end)

local function hurt(p, mo)
    local j = mo.x32pain
    if not j or j.done or not P_PlayerInPain(p) then return end
    if mo.momz != j.expected then
        j.done = true
        return
    end
    -- Throw him back after P_MovePlayer, which would trim the speed.
    if j.thrust != nil then
        P_InstaThrust(mo,j.thrust,-6*FRACUNIT*HZ/TICRATE)
        j.thrust = nil
    end
    advanceVertical(mo,j,P_GetMobjGravity(mo))
end

-- 32X Sonic's movement state. Fields on player_t outlive map loads and
-- deaths, and fields on his object outlive a skin change, so start both
-- afresh whenever either happens.
local cartFields = {"x32jump","x32move","x32charge","x32ground","x32shell","x32lock",
    "x32lockend","x32lockuntil","x32spinheld","x32dash","x32skid","x32pain","x32hurt",
    "x32hurtz","x32hurtwater","x32carried","x32pose","x32pedal","x32shield","x32wet"}
addHook("PlayerSpawn",function(p)
    p.x32homing = nil
    if p.mo and p.mo.valid then p.mo.x32skin = p.mo.skin end
end)
addHook("PlayerThink",function(p)
    local mo = p.mo
    if not (mo and mo.valid) or mo.x32skin == mo.skin then return end
    for _,field in ipairs(cartFields) do mo[field] = nil end
    mo.x32skin,p.x32homing = mo.skin,nil
end)

addHook("PlayerThink", function(p)
    local mo = p.mo
    if not (mo and mo.valid and mo.skin == "sonic32x") then return end
    -- The cartridge homes for 2*TICRATE*2 of its 30 Hz ticks.
    -- SRB2 has already counted this tic down by the time the hook runs.
    -- The stretched countdown passes 104 again; only stretch a new lock.
    if p.homing == 3*TICRATE-1 and p.x32homing != 3*TICRATE then p.homing = 4*TICRATE-1 end
    p.x32homing = p.homing
    if not (p.pflags & PF_STARTDASH) then p.mindash = skins[mo.skin].mindash end
    if p.powers[pw_carry] == CR_MACESPIN then
        mo.x32carried = true
    elseif mo.x32carried then
        mo.x32carried = nil
        if p.cmd.buttons & BT_JUMP and active(p,mo) and not P_IsObjectOnGround(mo) then
            curl(p,mo)
            if gamemap == spstage_start+6 then
                -- SRB2 doubles every component of the chain's displacement.
                -- The 32X doubles only Y and Z. The chain already moves at
                -- host rate, so convert Z back for the cartridge gravity step.
                p.rmomx = $/2
                mo.x32jump = {v=mo.momz*TICRATE/HZ, expected=mo.momz,
                    left=TICRATE, remainder=0, cut=true}
            end
        end
    end
    if not active(p, mo) or p.homing or mo.standingslope then
        mo.x32jump, mo.x32move, mo.x32charge, mo.x32ground = nil, nil, nil, nil
        mo.x32shell, mo.x32lock, mo.x32dash, mo.x32skid = nil, nil, nil, nil
        hurt(p, mo)
        mo.x32hurt = nil
        return
    end
    mo.x32pain, mo.x32hurt = nil, nil
    if mo.x32lock and homeToLock(p,mo) then return end
    -- The cartridge's clearance check also runs while airborne.
    fitGap(p,mo)
    vertical(p, mo)
    -- A title replay sets x32replay: its dust and splashes would come from
    -- the host's own motion, not the recording's (demo.lua).
    if not mo.x32replay then
        skid(p, mo)
        splash(p, mo)
    end
    if p.pflags & PF_STARTDASH then
        mo.x32move = nil
        -- p_user.c:748 starts the charge at conveyor speed. SRB2's autobrake
        -- pushes back after P_DoSpinAbility does the same, if forward was
        -- released on this tic.
        if not mo.x32charge then mo.momx,mo.momy = p.cmomx,p.cmomy end
        mo.x32charge = (mo.x32charge or 0) + 1
        local ticks = (mo.x32charge - 1)*HZ/TICRATE
        local charge = min(60, 1 + ticks)
        p.dashspeed = charge*FRACUNIT*HZ/TICRATE
        -- SRB2 revs at its own sixths of the dash range. Silence those.
        p.mindash = p.maxdash
        if mo.x32dash == nil then
            -- The default cartridge option faces the camera, then Left and
            -- Right turn the charge 2.8125 degrees per tick. Forward does not.
            mo.x32dash = p.cmd.angleturn << 16
        elseif ticks != (mo.x32charge - 2)*HZ/TICRATE then
            mo.x32dash = $ - p.cmd.sidemove*((1<<25)/50)
            if 6*charge/60 != 6*min(60,ticks)/60 then S_StartSound(mo,sfx_spndsh) end
        end
        mo.angle, p.drawangle = mo.x32dash, mo.x32dash
    elseif mo.x32charge then
        -- Keep SRB2's launch impulse on the release tick, along the charge.
        if mo.x32dash != nil and not (p.cmd.buttons & BT_SPIN) and p.pflags & PF_SPINNING then
            P_InstaThrust(mo, mo.x32dash, p.speed)
            mo.angle, p.drawangle = mo.x32dash, mo.x32dash
        end
        mo.x32charge, mo.x32dash = nil, nil
        mo.friction = FRACUNIT
    else
        if mo.x32ground and p.speed < 5*FRACUNIT then
            if p.pflags & PF_SPINNING and p.speed < rollSpeed
            and mo.ceilingz-mo.floorz < P_GetPlayerHeight(p) then
                -- In a crawlspace the cartridge pushes Sonic through at
                -- eight units per tick, even with no directional input.
                mo.x32move = nil
                P_InstaThrust(mo,mo.angle,8*FRACUNIT*HZ/TICRATE)
                return
            elseif mo.x32move and mo.x32move.rolling and not (p.pflags & PF_SPINNING) then
                if p.speed < rollSpeed then
                    mo.momx,mo.momy = p.cmomx,p.cmomy
                    mo.x32move = nil
                    return
                end
                roll(p,mo)
            end
        end
        move(p, mo)
    end
end)

-- Keep SRB2's player states for physics and actions. Its animation clock
-- uses different speed bands and slows the early part of a spindash.
local poses = {
    [S_PLAY_STND]=SPR2_STND, [S_PLAY_WAIT]=SPR2_STND,
    [S_PLAY_WALK]=SPR2_WALK, [S_PLAY_RUN]=SPR2_WALK,
    [S_PLAY_JUMP]=SPR2_ROLL, [S_PLAY_ROLL]=SPR2_ROLL,
    [S_PLAY_SPINDASH]=SPR2_SPIN, [S_PLAY_FALL]=SPR2_FALL, [S_PLAY_EDGE]=SPR2_EDGE
}
local lengths = {
    [SPR2_STND]=1, [SPR2_WAIT]=2, [SPR2_WALK]=8, [SPR2_RUN]=4,
    [SPR2_ROLL]=5, [SPR2_SPIN]=4, [SPR2_FALL]=2, [SPR2_EDGE]=2
}

local function nextPose(p,mo,sprite)
    local speed = p.speed*TICRATE/HZ
    local unit = mo.scale
    if sprite == SPR2_STND or sprite == SPR2_WAIT then return SPR2_WAIT,8 end
    if sprite == SPR2_FALL then
        local fall = abs(mo.momz)*TICRATE/HZ
        return sprite,fall < 20*unit and 3 or (fall < 30*unit and 2 or 1)
    end
    if sprite == SPR2_ROLL then return sprite,speed > 13*unit and 1 or 2 end
    if sprite == SPR2_SPIN then return sprite,1 end
    if sprite == SPR2_EDGE then return sprite,12 end
    if speed >= 25*unit then return SPR2_RUN,speed > 44*unit and 1 or 2 end
    if sprite == SPR2_RUN then return SPR2_WALK,4 end
    return SPR2_WALK,speed > 20*unit and 1 or (speed > 10*unit and 2 or (speed > 4*unit and 3 or 4))
end

addHook("PostThinkFrame",function()
    for p in players.iterate do
        local mo = p.mo
        if not mo or not mo.valid or mo.skin != "sonic32x" then continue end
        local group = poses[mo.state]
        if group == nil or not leveltime or mo.sprite != SPR_PLAY or p.powers[pw_super] then
            mo.x32pose = nil
            continue
        end
        local a = mo.x32pose
        if not a or a.group != group then
            a = {group=group,sprite=group,frame=0,start=leveltime,
                 due=states[mo.state].tics}
            if group == SPR2_SPIN then a.due = 1 end
            mo.x32pose = a
        elseif (leveltime-a.start)*HZ/TICRATE >= a.due then
            local sprite,hold = nextPose(p,mo,a.sprite)
            a.frame = sprite == a.sprite and (a.frame+1)%lengths[sprite] or 0
            a.sprite,a.due = sprite,a.due+hold
        end
        mo.sprite2 = a.sprite
        mo.frame = (mo.frame & ~FF_FRAMEMASK)|a.frame
    end
end)

-- P_MovePlayer leaves an afterimage on every tick of a homing attack, and
-- with speed shoes above 20 units per tick (p_user.c:1306-1312). It is an
-- ordinary MT_GHOST, so the renderer draws it solid (r_phase3.c:184-198).
-- It takes the player's state at his position before he moves, then runs
-- that state's normal tics. It thinks in the same tick and counts down six
-- reactiontime ticks (p_base.c:915-930), so it shows for five.
-- The skin's thokitem is MT_NULL, which keeps SRB2's fading ghosts away.
local ghostTics = {[SPR2_ROLL]=1, [SPR2_RUN]=1, [SPR2_SPIN]=1, [SPR2_WALK]=4,
    [SPR2_FALL]=2, [SPR2_WAIT]=8, [SPR2_EDGE]=12, [SPR2_STND]=105}
local ghosts = {}
addHook("MapChange",function() ghosts = {} end)
addHook("PlayerThink",function(p)
    local mo = p.mo
    if not (mo and mo.valid and mo.skin == "sonic32x" and mo.health) or p.spectator
    or mo.sprite != SPR_PLAY or not step() then return end
    if not (p.homing > 0 or mo.x32lock or (p.powers[pw_sneakers]
    and p.speed*TICRATE/HZ > 20*FRACUNIT)) then return end
    local ghost = P_SpawnMobj(mo.x,mo.y,mo.z,MT_GHOST)
    if not (ghost and ghost.valid) then return end
    -- A state change earlier in this tic may have reset the frame. Take
    -- the pose shown since the last tic.
    local pose = mo.x32pose
    ghost.skin, ghost.color = mo.skin, mo.color
    ghost.sprite, ghost.sprite2 = SPR_PLAY, pose and pose.sprite or mo.sprite2
    ghost.frame = pose and pose.frame or mo.frame & FF_FRAMEMASK
    ghost.angle = p.drawangle
    ghost.tics, ghost.fuse = -1, 0
    ghost.dontdrawforviewmobj = mo
    ghost.x32ghost = {start=leveltime*HZ/TICRATE, frame=ghost.frame,
        tics=ghostTics[ghost.sprite2], length=lengths[ghost.sprite2] or 1}
    ghosts[#ghosts+1] = ghost
end)
addHook("PostThinkFrame",function()
    -- PlayerThink runs before leveltime advances.
    local now = (leveltime-1)*HZ/TICRATE
    for i = #ghosts,1,-1 do
        local ghost = ghosts[i]
        local g = ghost.valid and ghost.x32ghost
        if g and now-g.start >= 5 then P_RemoveMobj(ghost) end
        if not (ghost.valid and g) then
            table.remove(ghosts,i)
        elseif g.tics then
            ghost.frame = (g.frame + (now-g.start+1)/g.tics) % g.length
        end
    end
end)

-- The 32X timer spends one extra tic when submerged. The host deducts
-- five extra even at the surface, before ThinkFrame, and can end the stage.
local function sphereStage()
    return gamestate == GS_LEVEL and gamemap >= sstage_start and gamemap < sstage_start+6
end

addHook("PlayerThink",function(p)
    if not sphereStage() or p.spectator or p.exiting or not p.nightstime then return end
    local flags = p.mo.eflags
    local protection = (flags & MFE_TOUCHLAVA) and SH_PROTECTFIRE or SH_PROTECTWATER
    if flags & (MFE_TOUCHWATER|MFE_UNDERWATER) and not (p.powers[pw_shield] & protection) then
        p.nightstime = $+5
    end
    if flags & MFE_UNDERWATER then p.nightstime = $-1 end
end)

-- The cartridge switches straight to the jingle on the last sphere.
-- Leave the award and exit to the engine, without the NiGHTS orbit.
addHook("MobjSpawn",function(mo)
    if sphereStage() then mo.flags2 = $|MF2_DONTDRAW end
end,MT_GOTEMERALD)

-- Award the short cartridge jingle on a successful sphere collection.
local previousEmeralds
addHook("MapLoad", function() previousEmeralds = emeralds end)
addHook("ThinkFrame", function()
    if sphereStage() and previousEmeralds != nil and emeralds > previousEmeralds then
        S_StopSoundByID(nil,sfx_cgot)
        S_ChangeMusic("32CHAO", false)
    end
    previousEmeralds = emeralds
end)

-- SRB2 expects seven stages. The demo has six, so clear surplus tokens
-- only within this pack, including any queued while earning emerald six.
addHook("ThinkFrame", function()
    if (gamemap >= spstage_start and gamemap < spstage_start+7)
    or (gamemap >= sstage_start and gamemap < sstage_start+6) then
        if (emeralds & 63) == 63 then token = 0 end
    end
end)

-- Techno Hill Act 2 uses a cartridge-only executor to drop the block
-- over its turret. Its front row offset is an absolute destination.
local drop
addHook("MapLoad", function() drop = nil end)
addHook("LinedefExecute", function(line)
    drop = {tag = line.tag, height = line.frontside.rowoffset}
end, "X32DROP")

addHook("ThinkFrame", function()
    if not drop then return end
    local done = true
    for sec in sectors.iterate do
        if sec.tag == drop.tag and sec.floorheight > drop.height then
            sec.floorheight = max(drop.height, sec.floorheight - 8*FRACUNIT)
            done = false
        end
    end
    if done then
        drop = nil
        for mo in mobjs.iterate() do
            if mo.type == MT_TURRET and mo.health > 0 then
                P_KillMobj(mo)
                break
            end
        end
    end
end)
addHook("NetVars", function(net) drop = net(drop) end)
