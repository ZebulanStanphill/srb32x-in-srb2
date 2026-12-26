local HZ = 30
local shortLock = (HZ/4)*TICRATE/HZ
-- p_user.c's 30-unit top speed, 25-unit running animation and 60-unit
-- dash, in SRB2 units per tic. S_SKIN rounds them to 26, 21 and 51.
local TOP_SPEED,RUN_SPEED,MAX_DASH = 30*FRACUNIT*HZ/TICRATE,25*FRACUNIT*HZ/TICRATE,60*FRACUNIT*HZ/TICRATE

-- 32X Sonic's frame hooks run as one list per phase. The level pack
-- (SL_SRB32X) runs these lists from its Lua/32X.lua, where the single
-- pack ran them between its world and enemy hooks, whichever pack loads
-- first. Without the level pack, this pack runs them itself. The level
-- pack also reaches the character through this table (steam vents, goop
-- pickups and the Greenflower visitor).
local frames = {PreThinkFrame={},ThinkFrame={},PostThinkFrame={},PlayerThink={}}
local sonic = {frames=frames}
rawset(_G,"x32sonic",sonic)
for _,phase in ipairs({"PreThinkFrame","ThinkFrame","PostThinkFrame","PlayerThink"}) do
    local list = frames[phase]
    addHook(phase,function(p)
        if rawget(_G,"x32level") then return end
        for _,fn in ipairs(list) do fn(p) end
    end)
end
local function frame(phase,fn) table.insert(frames[phase],fn) end

-- Converted acts (MAPX1-X7), whose world hooks the level pack runs.
-- False on every other map and without the level pack.
local function act()
    local level = rawget(_G,"x32level")
    return level and level.act()
end

-- SRB2 routes jump, roll, dash, pain etc. through S_SKIN. These events
-- have no skin slot. Only redirect sounds emitted by 32X Sonic himself.
freeslot("sfx_x32ngs","sfx_x32wdj","sfx_x32dwn","sfx_x323b","sfx_x3235","sfx_x3243")
sonic.missSound = sfx_x32ngs
local playerSounds = {
    [sfx_ngskid]=sfx_x32ngs, [sfx_wdjump]=sfx_x32wdj, [sfx_dwnind]=sfx_x32dwn,
    [sfx_drown]=sfx_x323b, [sfx_shldls]=sfx_x3235, [sfx_s3k43]=sfx_x3243
}
frame("PostThinkFrame",function()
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

-- The air warning with 25, 20 and 15 seconds left is sfx_s3k_a9 on the
-- cartridge (p_user.c:1762-1766) and sfx_wtrdng in SRB2 (p_user.c:3097-
-- 3101). SRB2 starts its sound without an origin, which Lua cannot stop,
-- so hold 32X Sonic's air one tic lower while P_PlayerThink checks it,
-- then put it back where SRB2 counted it and ring the cartridge sound.
-- Nothing else in P_PlayerThink tells those values apart.
freeslot("sfx_x32air")
local warnings = {[25*TICRATE+1]=true,[20*TICRATE+1]=true,[15*TICRATE+1]=true}
local heldAir = {}
frame("PreThinkFrame",function()
    for p in players.iterate do
        local mo, air = p.mo, p.powers[pw_underwater]
        if warnings[air] and mo and mo.valid and mo.skin == "sonic32x" then
            heldAir[#p] = air
            p.powers[pw_underwater] = air-1
        end
    end
end)
frame("PlayerThink",function(p)
    local air = heldAir[#p]
    if not air then return end
    heldAir[#p] = nil
    local now = p.powers[pw_underwater]
    if now == air-2 then
        -- SRB2 checked the air and counted it down (p_user.c:12396-12397).
        p.powers[pw_underwater] = air-1
        if not p.bot then S_StartSound(nil,sfx_x32air,p) end
    elseif now == air-1 then
        -- An early return skipped the check and the count.
        p.powers[pw_underwater] = air
    end
end)

local function isChain(t)
    return t.type == MT_SMALLGRABCHAIN or t.type == MT_BIGGRABCHAIN
end

-- Match SRB2's collision exclusions when acquiring and following a lock.
local function available(t,p)
    if t.health <= 0 or t.flags & MF_NOCLIPTHING then return false end
    if not isChain(t) then return not (t.flags2 & MF2_FRET) end
    if not t.tracer or not (t.flags & MF_SPECIAL) then return false end
    -- SRB2's latch timeout covers hanging chains. Its high bit extends
    -- the restriction to spinning chains (P_TouchSpecialThing).
    local ignore = p.powers[pw_ignorelatch]
    return not ignore or not (ignore & (1<<15) or t.tracer.flags2 & MF2_STRONGBOX)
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

local function canMove(p,mo)
    return active(p,mo) and not p.homing and not mo.standingslope
end

-- The side itself belongs to the front. The fine cosine table rounds
-- some angles just beyond a quarter turn to zero, including back hits
-- that SRB2 would then shatter with native momentum and timing.
local function inFront(angle)
    return angle >= -ANGLE_90 and angle <= ANGLE_90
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
-- The guard and shield targets need the level pack's Egg Guard routines,
-- so other maps keep SRB2's own pick of the shield.
local function cartTarget(mo, target)
    local reach = 512*FRACUNIT
    local guards = act()
    local function distance(t)
        local dx,dy,dz = t.x-mo.x,t.y-mo.y,t.z-mo.z
        if abs(dx) >= reach or abs(dy) >= reach or abs(dz) >= reach then return nil end
        return P_AproxDistance(P_AproxDistance(dx,dy),dz)
    end
    local best, limit = nil,reach
    if target then
        local d = distance(target)
        if d != nil then limit = min(limit,d) end
    end
    for t in mobjs.iterate() do
        if not isChain(t) then
            if not guards then continue end
            -- An unshielded guard is shootable, so SRB2 already finds it.
            if t.type != MT_EGGSHIELD and (t.type != MT_EGGGUARD or t.flags & MF_SHOOTABLE) then continue end
        end
        if t.z > mo.z+mo.height or not available(t,mo.player) then continue end
        local dist = distance(t)
        -- The native pick wins ties, but cannot displace a closer chain
        -- or guard just because its thinker runs later.
        if dist == nil or dist >= reach then continue end
        if (dist < limit or (dist == limit and t == target))
        and inFront(R_PointToAngle2(mo.x,mo.y,t.x,t.y)-mo.angle) then
            best, limit = t,dist
        end
    end
    return best
end

-- 32X Sonic's movement state. Fields on player_t outlive map loads and
-- deaths, and fields on his object outlive a skin change, so start both
-- afresh whenever either happens.
local cartFields = {"x32jump","x32move","x32charge","x32ground","x32shell","x32lock",
    "x32lockend","x32lockuntil","x32spinheld","x32dash","x32skid","x32pain","x32hurt",
    "x32hurtz","x32hurtwater","x32carried","x32pose","x32pedal","x32shield","x32wet","x32pmomz","x32fallz","x32jumped","x32dead"}
addHook("PlayerSpawn",function(p)
    p.x32homing = nil
    if p.mo and p.mo.valid then p.mo.x32skin = p.mo.skin end
end)
-- Another add-on can change skins in PreThinkFrame. The ability hooks
-- run before PlayerThink, so clear the old skin's fields before those
-- hooks write this tic's lock or shield jump.
local function syncSkin(p)
    local mo = p.mo
    if not (mo and mo.valid) or mo.x32skin == mo.skin then return end
    for _,field in ipairs(cartFields) do mo[field] = nil end
    mo.x32skin,p.x32homing = mo.skin,nil
end
frame("PlayerThink",syncSkin)

-- Keep an unsuccessful second jump available until a target comes into reach.
addHook("AbilitySpecial", function(p)
    if not (p.mo and p.mo.valid and p.mo.skin == "sonic32x") then return end
    if p.pflags & PF_THOKKED then return end
    syncSkin(p)
    local enemy = P_LookForEnemies(p, true, false)
    -- Only spend a custom lock when PlayerThink can move Sonic this tic.
    -- Otherwise leave SRB2's own target available, including in 2D.
    local lock
    if canMove(p,p.mo) then
        lock = cartTarget(p.mo,enemy)
    end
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

-- Techno Hill's steam vents (level pack, Lua/32X.lua) launch 32X Sonic
-- at 20 units per cartridge tick, sampled like a jump.
function sonic.steam(mo)
    mo.state = S_PLAY_FALL
    local j = {v=20*FRACUNIT,left=TICRATE,remainder=0,cut=true}
    mo.x32jump,mo.x32ground,mo.x32shell = j,false,nil
    advanceVertical(mo,j,P_GetMobjGravity(mo))
    j.launch = mo.momz
end

-- A title replay ends inside P_Ticker, which then finishes the tic with
-- the level torn down (g_demo.c G_StopDemo), so check the game state first.
local function canSpring(spring, mo)
    if gamestate != GS_LEVEL then return false end
    local p = mo.player
    return p and mo.skin == "sonic32x" and spring.health and mo.health
        and not p.spectator and not p.powers[pw_carry] and not p.powers[pw_nocontrol]
        and not (p.pflags & PF_STASIS)
        and not (mo.eflags & (MFE_SPRUNG|MFE_VERTICALFLIP|MFE_GOOWATER))
        and not (spring.eflags & MFE_VERTICALFLIP)
        and not (mo.flags & MF_NOGRAVITY) and not (mo.flags2 & MF2_TWOD) and not twodlevel
        and mo.scale == FRACUNIT and spring.scale == FRACUNIT and not P_PlayerInPain(p)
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
    -- p_inter.c:160-174 keeps the jump and spent air move on a
    -- sideways launch. SRB2 restores the jump but clears PF_THOKKED.
    local p = mo.player
    local spent = p.pflags & PF_THOKKED
    if not P_DoSpring(spring, mo) then return end
    P_ResetScore(p) -- p_inter.c:130 starts a new roll here.
    p.pflags = $ | PF_SPINNING | spent
    mo.x32lock = nil
    mo.state = S_PLAY_ROLL
    mo.height = P_GetPlayerSpinHeight(p)
    mo.z, mo.momz = spring.z, 0
    mo.x32move,mo.x32ground,mo.x32shell = nil,false,nil
    mo.x32lockuntil = leveltime+shortLock
    -- A sideways launch over a pit starts with one zero-velocity step.
    -- The engine applies double gravity to that step. Mark a spent
    -- attack as recoil so vertical() keeps this arc instead of starting
    -- a new fall from the engine's doubled gravity.
    mo.x32jump = {v=0,left=TICRATE-HZ,remainder=0,cut=true,recoil=spent != 0,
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
    -- A horizontal move can reach the shell exactly at its top. Count
    -- that contact only on descent (p_inter.c:302-310).
    if not ((gap >= 0 and mo.momz < 0 and gap + mo.momz <= 0)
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
-- relaunches it at 3 units along its facing and 4 up. The level pack's
-- shield thinker moves the shattered shield (enemies.lua), so other maps
-- keep SRB2's own contact for every character.
addHook("TouchSpecial",function(shield,mo)
    if not act() then return end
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
    local front = inFront(R_PointToAngle2(shield.x,shield.y,mo.x,mo.y)-shield.angle)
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

local function diving(mo)
    return mo.x32jump and mo.x32jump.slam and mo.momz*P_MobjFlip(mo) < 0
end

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
        -- The movement fallback clears x32jump before it can lift Sonic.
        -- SRB2's jump shield accounts for scale, 2D and inverted gravity.
        if not canMove(p,mo) then
            P_DoJumpShield(p)
            return true
        end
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
        local flash = P_SpawnMobjFromMobj(mo,0,0,0,MT_GHOST)
        if flash and flash.valid then flash.state = S_FORC21 end
    elseif shield == SH_ELEMENTAL and not diving(mo) then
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
    syncSkin(p)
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
frame("PostThinkFrame",function()
    for i,marker in ipairs(markers) do
        local p = marker.valid and marker.drawonlyforplayer
        if p and p.mo and p.mo.valid and p.mo.skin == "sonic32x" then
            marker.flags2 = $|MF2_DONTDRAW
        end
        markers[i] = nil
    end
end)
addHook("MobjThinker",function(fire)
    if not fire.valid then return end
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
    if not p or mo.skin != "sonic32x" or not available(chain,p) or not mo.health
    or p.spectator or p.powers[pw_carry] or p.powers[pw_flashing]
    or mo.momz*P_MobjFlip(mo) > 0 or mo.z > chain.z+chain.height or mo.z+mo.height < chain.z then return end
    P_ResetPlayer(p)
    mo.tracer, mo.x32lock = chain,nil
    -- p_inter.c:270-271 locks the controls for TICRATE>>2 ticks, so a
    -- Jump pressed at once lets go only as the lock ends.
    mo.x32lockuntil = leveltime+shortLock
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
-- base. Drop a lock if the target dies or the chain stops accepting grabs.
local function homeToLock(p,mo)
    local target = mo.x32lock
    local spin = p.cmd.buttons & BT_SPIN
    local cancel = spin and not mo.x32spinheld
    mo.x32spinheld = spin
    if not (target and target.valid and (p.pflags & PF_THOKKED) and (p.pflags & PF_JUMPED)
    and available(target,p))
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

local function inputLocked(mo)
    return mo.x32lockuntil and leveltime < mo.x32lockuntil
end

-- Give the host normal forward input for facing, animation, autobrake and
-- landing. The synced command heading already carries the camera direction.
frame("PreThinkFrame",function()
    for p in players.iterate do
        local cmd,mo = p.cmd,p.mo
        if mo and mo.valid and mo.skin == "sonic32x" then
            -- S_SKIN holds whole units. Give SRB2's own physics, which takes
            -- over on slopes and elsewhere (active below), the cartridge's
            -- exact top, run and dash speeds per second.
            p.normalspeed,p.runspeed,p.maxdash = TOP_SPEED,RUN_SPEED,MAX_DASH
            -- The platform momentum a jump this tic adds (vertical below).
            mo.x32pmomz = mo.pmomz
            -- p_user.c:619-627: a spring's justSprung lock clears every
            -- button too, so Jump, Spin and the pedal wait for it, and a
            -- button still held afterwards counts as a fresh press.
            if inputLocked(mo) then
                -- Steerable grab chains and native movement (e.g. after
                -- a size change) read these axes before steer() runs.
                cmd.forwardmove,cmd.sidemove = 0,0
                cmd.buttons = $ & ~(BT_JUMP|BT_SPIN|BT_CUSTOM1)
            end
        end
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

addHook("SpinSpecial",function(p)
    local mo = p.mo
    if not mo or mo.skin != "sonic32x" then return end
    if p.pflags & PF_STARTDASH then
        -- Silence SRB2's revs only on tics where we replace its charge.
        -- Leaving this minimum set would force a full charge on a switch
        -- to native movement (p_user.c:4764-4774).
        if mo.x32charge and canMove(p,mo) then p.mindash = p.maxdash end
        return
    end
    -- Intercept only the narrow band in which SRB2 charges instead of rolling.
    if p.speed < rollSpeed or p.speed > 5*FRACUNIT
    or p.pflags & (PF_SPINDOWN|PF_SPINNING|PF_JUMPED)
    or mo.momz or not P_IsObjectOnGround(mo) or mo.standingslope or not active(p,mo) then return end
    -- P_DoSpinDash uses strict comparisons on both sides of five.
    p.pflags = $|PF_SPINDOWN
    if p.speed == rollSpeed then return true end
    P_ResetScore(p)
    roll(p,mo)
    S_StartSound(mo,sfx_spin)
    return true
end)

-- The cartridge's signed v>>2. BLUA's >> is unsigned.
local function quarter(v)
    if v >= 0 then return v/4 end
    return -((3-v)/4)
end

-- Curl as descent starts, before the next tick processes jump input.
frame("ThinkFrame", function()
    for p in players.iterate do
        local mo = p.mo
        if not (mo and mo.valid and mo.skin == "sonic32x") then continue end
        -- p_user.c:856-864 P_PlayerHitFloor keeps a roll without a jump,
        -- with or without Spin held, and ends every jump uncurled. SRB2's
        -- P_PlayerHitFloor instead clears the flag, then halves unsteered
        -- motion, unless Spin is held, which rolls on landing. A roll after
        -- a jump needs a fresh press (p_user.c:785-791), as in SRB2, whose
        -- PF_SPINDOWN stays set while Spin is held. SRB2 has cleared
        -- PF_JUMPED by now, so keep the tic before's.
        local m = mo.x32move
        local rolled = m and m.rolling
        local jumped = mo.x32jumped
        mo.x32jumped = (p.pflags & PF_JUMPED) != 0
        if mo.eflags & MFE_JUSTHITFLOOR and mo.health and not mo.momz
        and not p.powers[pw_carry] and not P_PlayerInPain(p) then
            local unsteered = not (p.cmd.forwardmove or p.cmd.sidemove or p.cmomx or p.cmomy)
            if not jumped and rolled and not (p.pflags & PF_SPINNING) then
                if unsteered then mo.momx,mo.momy = mo.momx*2,mo.momy*2 end
                roll(p,mo)
            elseif jumped and p.pflags & PF_SPINNING and not (p.pflags & PF_STARTDASH) then
                p.pflags = $ & ~PF_SPINNING
                S_StopSoundByID(mo,sfx_spin)
                if unsteered then mo.momx,mo.momy = mo.momx/2,mo.momy/2 end
                mo.state = (mo.momx or mo.momy) and S_PLAY_WALK or S_PLAY_STND
                -- The cartridge's clearance check curls him again where
                -- he cannot stand (fitGap).
                if mo.ceilingz-mo.floorz >= P_GetPlayerHeight(p) then
                    mo.height = P_GetPlayerHeight(p)
                end
            end
        end
        -- p_mobj.c:884-893 P_MobjCheckWater: a roll that skips off the
        -- water also loses a quarter of its horizontal speed. SRB2's skip
        -- (p_mobj.c:3231-3243) only reverses the fall. move() resumes from
        -- the cut speed. SRB2 can skip him in P_PlayerThink or in his
        -- mobj thinker, so compare with the speed of the tic before.
        local fell = mo.x32fallz
        mo.x32fallz = mo.momz
        if fell and fell < 0 and mo.momz > 0 and mo.health
        and (p.pflags & (PF_SPINNING|PF_JUMPED)) == PF_SPINNING
        and mo.eflags & (MFE_TOUCHWATER|MFE_UNDERWATER) and not P_IsObjectOnGround(mo)
        and abs(mo.momz-min(-fell/2,6*FRACUNIT)) <= 2*abs(P_GetMobjGravity(mo)) then
            mo.momx,mo.momy = mo.momx-quarter(mo.momx),mo.momy-quarter(mo.momy)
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
    if mo.x32ground then
        mo.x32jump = nil
        return
    end
    if p.pflags & PF_THOKKED and not (j and (j.recoil or j.slam)) then
        -- A homing attack that a fresh Spin cancelled or that timed out
        -- (p_user.c:1507-1524, 1560-1600) leaves him falling from the
        -- homing speed under the cartridge's gravity (p_user.c:400-427).
        -- So does a Force stop. Take the current speed as the arc's start.
        j = {recoil=true,cut=true,left=TICRATE,remainder=0}
        mo.x32jump = j
    end

    local gravity = P_GetMobjGravity(mo)
    if (p.pflags & PF_STARTJUMP) and mo.z == mo.floorz+1 and mo.momz > 0 then
        -- P_DoJump raises z by one fixed-point bit and adds a rising
        -- platform's momentum (p_user.c:4652-4657 in SRB2). The cartridge
        -- jump is always 12 units (p_user.c:886-904), so drop that boost.
        -- Leave enemy rebounds and other nonstandard launches alone.
        local factor = (mo.eflags & MFE_UNDERWATER) and 38338 or FRACUNIT
        local native = FixedMul(FixedMul(39*FRACUNIT/4, factor), p.jumpfactor)
        local boost = mo.momz-native
        if boost != 0 and boost != max(0,mo.x32pmomz or 0) then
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
        if mo.momz == 0 or mo.momz == 2*gravity then
            -- A ceiling (p_user.c:416-423) or an air bubble (p_inter.c:450-453)
            -- stopped him. The cartridge falls on from zero. SRB2 already
            -- spent this tic at zero when it added double gravity.
            j.v,j.remainder,j.cut,j.pending = 0,0,true,false
            if mo.momz != 0 then j.left = TICRATE-HZ end
        else
            -- The engine applied another external impulse.
            mo.x32jump = nil
            return
        end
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
    -- Converted spring routes rely on the cartridge's immediate brake.
    -- Elsewhere, carry excess momentum in the air and shed one unit per
    -- ground step. Take the limit before input so thrust can't raise it.
    local carry = false
    if not rolling and speed > top then
        local level = rawget(_G,"x32level")
        if not level or not (level.act() or level.stage()) then
            carry = true
            top = ground and max(top, speed-FRACUNIT) or speed
        end
    end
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
        if carry then
            -- Rescale in the same distance metric. Subtracting the
            -- excess as thrust would keep braking diagonal launches.
            local ratio = FixedDiv(top, speed)
            return FixedMul(x, ratio), FixedMul(y, ratio)
        end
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
-- A player object can outlive its player, so check the player first.
addHook("ShouldDamage",function(mo,inflictor,source,damage,kind)
    if kind == DMG_CRUSHED and mo.player and mo.skin == "sonic32x" and active(mo.player,mo)
    and fitGap(mo.player,mo) then return false end
end,MT_PLAYER)

local function step()
    return leveltime*HZ/TICRATE != (leveltime-1)*HZ/TICRATE
end

-- 32X Sonic's dust puffs, on every map. Both are opaque SPR_DUST frames
-- that the cartridge runs on its own clock: the skid's MT_DUST for 4, 5,
-- 3 and 2 ticks (info.c:753-756) and the spindash's S_SPINDUST ghosts for
-- 6, 4, 2 and 2 (info.c:463-466). A puff thinks in the tick it spawns
-- (p_base.c:1058-1065), so its first frame shows one tick less. SRB2's
-- MT_DUST carries no thinker of its own, so these spawn as MT_DUST and
-- keep their frames here, with or without the level pack. p_base.c:421
-- moves an object twice its momentum each tick, and p_base.c:385-411
-- slows it by 0xd240 on the floor.
local SKID_DUST,DASH_DUST = {3,8,11,13},{5,9,11,13}
-- Offsets are relative to Sonic's feet. SRB2 scales them and measures
-- from the ceiling when gravity is reversed.
local function puff(mo,dx,dy,frames,angle,speed)
    local dust = P_SpawnMobjFromMobj(mo,dx,dy,0,MT_DUST)
    if not (dust and dust.valid) then return end
    dust.tics,dust.frame = -1,0
    dust.x32puff = {tick=leveltime*HZ/TICRATE,frames=frames,angle=angle or 0,v=speed or 0}
    return dust
end
addHook("MobjThinker",function(dust)
    local f = dust.x32puff
    if not f then return end
    local now = leveltime*HZ/TICRATE
    if f.last != nil and f.last != now and f.v and P_IsObjectOnGround(dust) then
        f.v = FixedMul(f.v,0xd240)
        if abs(f.v) < FRACUNIT/30 then f.v = 0 end
    end
    f.last = now
    local age,frames = now-f.tick,f.frames
    if age >= frames[4] then
        P_RemoveMobj(dust)
        return true
    end
    local frame = 0
    while age >= frames[frame+1] do frame = $+1 end
    dust.frame = frame
    dust.friction = FRACUNIT
    dust.momx,dust.momy = P_ReturnThrustX(f.angle,2*f.v*HZ/TICRATE),
        P_ReturnThrustY(f.angle,2*f.v*HZ/TICRATE)
end,MT_DUST)

-- p_user.c:827-852 P_DoSpinDash: while charging on the ground, on 7 of
-- every 8 ticks, a puff 16 units out at 135 degrees to either side of his
-- facing, thrust back at 4 units. The skin's nospindashdust keeps SRB2's
-- own random spray away.
local function dashDust(p,mo)
    local tick = leveltime*HZ/TICRATE
    if not step() or tick & 7 == 0 or not P_IsObjectOnGround(mo) then return end
    local radius = 16*FRACUNIT
    for _,turn in ipairs({ANGLE_135,-ANGLE_135}) do
        local a = mo.angle+turn
        puff(mo,P_ReturnThrustX(a,radius),P_ReturnThrustY(a,radius),
            DASH_DUST,mo.angle,-4*mo.scale)
    end
end

-- P_MovePlayer's skid is only dust and a sound: no skid state, and only
-- above 12.5 units per tick with the controls more than 90 degrees back.
-- p_user.c:1282-1287 P_SpawnSkidDust raises each puff one unit a tick.
local function skid(p, mo)
    if not step() then return end
    local cmd,t = p.cmd,max(0,(mo.x32skid or 0)-1)
    if P_IsObjectOnGround(mo) and not (p.pflags & (PF_JUMPED|PF_SPINNING)) then
        if t > 0 then
            if t & 1 then
                local dust = puff(mo,0,0,SKID_DUST)
                if dust then P_SetObjectMomZ(dust,FRACUNIT*HZ/TICRATE,false) end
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
        and water.y == mo.y-FixedMul(mo.radius,sin(mo.angle))
        -- Keep the engine splash when movement falls back to SRB2.
        and (mo.x32replay or canMove(p,mo)) then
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
    -- Due east is angle zero, which SRB2 Lua treats as false.
    if mo.momx or mo.momy then
        mo.x32hurt = R_PointToAngle2(0,0,mo.momx,mo.momy)
    else
        mo.x32hurt = mo.angle
    end
    mo.x32hurtz, mo.x32hurtwater = mo.z, mo.eflags & MFE_UNDERWATER
end,MT_PLAYER)

-- Start the hop at the end of the tic of the hit. A contact during
-- Sonic's own move has already carried him a whole tic at SRB2's launch.
-- Put him where the 30 Hz hop is 30/35 of a tick in instead. A hit after
-- his move, from an enemy's own thinker, starts the hop with the next tic.
frame("PostThinkFrame",function()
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

-- p_inter.c:496-499 P_KillMobj tosses Sonic up at 14 units a tick, or
-- floats a drowned Sonic up at 1/8, and p_user.c:385-393 then moves him and
-- pulls him down GRAVITY/2 each tick, a third of that under water. SRB2
-- (p_mobj.c:8222-8225) tosses at 14 and pulls 2/3 a tic, or sinks a
-- drowned player at 1/2 from rest. Sample the cartridge arc instead. SRB2's
-- pull comes before the move (p_mobj.c:10222-10268), so add it back.
local function deathToss(p, mo)
    if mo.scale != FRACUNIT or mo.eflags & MFE_VERTICALFLIP or mo.flags2 & MF2_TWOD or twodlevel then return end
    local j = mo.x32dead
    if not j then
        j = {v=mo.movedir == DMG_DROWNED and FRACUNIT/8 or 14*FRACUNIT,left=TICRATE,remainder=0}
        mo.x32dead = j
    end
    local gravity = -FRACUNIT/2
    if mo.eflags & MFE_UNDERWATER then gravity = $/3 end
    advanceVertical(mo,j,gravity)
    mo.momz = $+(mo.movedir == DMG_DROWNED and FRACUNIT/2 or 2*FRACUNIT/3)
end

frame("PlayerThink", function(p)
    local mo = p.mo
    if not (mo and mo.valid and mo.skin == "sonic32x") then return end
    if p.playerstate == PST_DEAD then
        deathToss(p,mo)
        return
    end
    -- The cartridge homes for 2*TICRATE*2 of its 30 Hz ticks.
    -- SRB2 has already counted this tic down by the time the hook runs.
    -- The stretched countdown passes 104 again; only stretch a new lock.
    if p.homing == 3*TICRATE-1 and p.x32homing != 3*TICRATE then p.homing = 4*TICRATE-1 end
    p.x32homing = p.homing
    p.mindash = skins[mo.skin].mindash
    if p.powers[pw_carry] == CR_MACESPIN then
        mo.x32carried = true
    elseif mo.x32carried then
        mo.x32carried = nil
        if p.cmd.buttons & BT_JUMP and active(p,mo) and not P_IsObjectOnGround(mo) then
            curl(p,mo)
            local level = rawget(_G,"x32level")
            if level and level.castle() then
                -- SRB2 doubles every component of the chain's displacement.
                -- The 32X doubles only Y and Z. The chain already moves at
                -- host rate, so convert Z back for the cartridge gravity step.
                p.rmomx = $/2
                mo.x32jump = {v=mo.momz*TICRATE/HZ, expected=mo.momz,
                    left=TICRATE, remainder=0, cut=true}
            end
        end
    end
    if not canMove(p,mo) then
        if p.pflags & PF_STARTDASH and not mo.x32replay then dashDust(p,mo) end
        -- Keep the dive pose and block a second stomp until rebound.
        -- If cartridge movement resumes mid-dive, sample the current
        -- velocity instead of continuing the arc from before the switch.
        if diving(mo) and p.pflags & PF_JUMPED and not p.powers[pw_carry]
        and (p.powers[pw_shield] & SH_NOSTACK) == SH_ELEMENTAL then
            local j = mo.x32jump
            j.v,j.expected,j.left,j.remainder = nil,nil,TICRATE,0
        else
            mo.x32jump = nil
        end
        mo.x32move, mo.x32charge, mo.x32ground = nil, nil, nil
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
        if not mo.x32charge then
            mo.momx,mo.momy = p.cmomx,p.cmomy
            -- SRB2 starts at one unit and may already have charged for
            -- several tics in 2D or at another scale. Resume at the first
            -- host tic for the corresponding whole cartridge charge.
            local elapsed = max(0,min(60,60*p.dashspeed/MAX_DASH)-1)
            mo.x32charge = (elapsed*TICRATE+HZ-1)/HZ
        end
        mo.x32charge = $+1
        local ticks = (mo.x32charge - 1)*HZ/TICRATE
        local charge = min(60, 1 + ticks)
        p.dashspeed = charge*FRACUNIT*HZ/TICRATE
        local rev = mo.x32charge > 1 and ticks != (mo.x32charge - 2)*HZ/TICRATE
        if not (p.pflags & PF_ANALOGMODE) then
            -- In Manual mode, the mouse/turn angle aims the spindash directly.
            mo.x32dash = p.cmd.angleturn << 16
        elseif mo.x32dash == nil then
            -- The default cartridge option faces the camera, then Left and
            -- Right turn the charge 2.8125 degrees per tick. Forward does not.
            mo.x32dash = p.cmd.angleturn << 16
        elseif rev then
            mo.x32dash = $ - p.cmd.sidemove*((1<<25)/50)
        end
        if rev and 6*charge/60 != 6*min(60,ticks)/60 then S_StartSound(mo,sfx_spndsh) end
        mo.angle, p.drawangle = mo.x32dash, mo.x32dash
        if not mo.x32replay then dashDust(p,mo) end
    elseif mo.x32charge then
        -- Keep SRB2's launch impulse on the release tick, along the charge.
        local aim = mo.x32dash
        if not (p.pflags & PF_ANALOGMODE) then aim = p.cmd.angleturn << 16 end
        if aim != nil and not (p.cmd.buttons & BT_SPIN) and p.pflags & PF_SPINNING then
            P_InstaThrust(mo, aim, p.speed)
            mo.angle, p.drawangle = aim, aim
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
                    P_ResetScore(p)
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

-- now is the leveltime that PostThinkFrame sees for this tic. G_WriteGhostTic
-- records Record Attack ghosts after ThinkFrame and before PostThinkFrame
-- (p_tick.c:865-874 in SRB2), so pose there first, and again after the
-- remaining hooks of the tic, which may change his state. A pose advances
-- at most once a tic.
local function pose(now)
    for p in players.iterate do
        local mo = p.mo
        if not mo or not mo.valid or mo.skin != "sonic32x" then continue end
        local group = poses[mo.state]
        if group == nil or not now or mo.sprite != SPR_PLAY or p.powers[pw_super] then
            mo.x32pose = nil
            continue
        end
        local a = mo.x32pose
        if not a or a.group != group then
            a = {group=group,sprite=group,frame=0,start=now,at=now,
                 due=states[mo.state].tics}
            if group == SPR2_SPIN then a.due = 1 end
            mo.x32pose = a
        elseif a.at != now and (now-a.start)*HZ/TICRATE >= a.due then
            local sprite,hold = nextPose(p,mo,a.sprite)
            a.frame = sprite == a.sprite and (a.frame+1)%lengths[sprite] or 0
            a.sprite,a.due = sprite,a.due+hold
        end
        a.at = now
        mo.sprite2 = a.sprite
        mo.frame = (mo.frame & ~FF_FRAMEMASK)|a.frame
    end
end
frame("ThinkFrame",function() pose(leveltime+1) end)
frame("PostThinkFrame",function() pose(leveltime) end)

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
-- A player joining a netgame needs the list to remove the same ghosts.
addHook("NetVars",function(net) ghosts = net(ghosts) end)
-- A replay calls this before SRB2 changes the captured pose or position.
function sonic.afterimage(p,pose)
    local mo = p.mo
    if mo.sprite != SPR_PLAY or not step() then return end
    local ghost = P_SpawnMobjFromMobj(mo,0,0,0,MT_GHOST)
    if not (ghost and ghost.valid) then return end
    ghost.skin, ghost.color = mo.skin, mo.color
    ghost.sprite = SPR_PLAY
    if pose then ghost.sprite2,ghost.frame = pose.sprite,pose.frame
    else ghost.sprite2,ghost.frame = mo.sprite2,mo.frame & FF_FRAMEMASK end
    ghost.angle = p.drawangle
    ghost.tics, ghost.fuse = -1, 0
    ghost.dontdrawforviewmobj = mo
    ghost.x32ghost = {start=leveltime*HZ/TICRATE, frame=ghost.frame,
        tics=ghostTics[ghost.sprite2], length=lengths[ghost.sprite2] or 1}
    ghosts[#ghosts+1] = ghost
end
frame("PlayerThink",function(p)
    local mo = p.mo
    if not (mo and mo.valid and mo.skin == "sonic32x" and mo.health) or p.spectator
    or mo.x32replay then return end
    if p.homing > 0 or mo.x32lock or (p.powers[pw_sneakers]
    and p.speed*TICRATE/HZ > 20*FRACUNIT) then
        -- A state change earlier in this tic may have reset the frame.
        sonic.afterimage(p,mo.x32pose)
    end
end)
frame("PostThinkFrame",function()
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
