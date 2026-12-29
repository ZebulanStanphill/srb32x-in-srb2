-- SRB32X v0.2a, info.c / p_enemy.c / p_base.c. Keep the engine's map
-- thing IDs, player contacts, world collision, scoring and level exits.
-- Only the converted campaign uses these thinkers and sprite slots.
local F = FRACUNIT
freeslot("sfx_x32c5","sfx_x324a","sfx_x32b6")
local campaign = x32level.act

-- Skip one engine update per seven without accumulating timing drift.
-- Cartridge velocities and countdowns below are in 30 Hz units.
local function pause()
    return leveltime*30/TICRATE == (leveltime-1)*30/TICRATE
end

local function distance(a, b)
    return P_AproxDistance(b.x-a.x, b.y-a.y)
end

local function facing(a, b)
    return R_PointToAngle2(a.x,a.y,b.x,b.y)
end

local function live(mo)
    return mo and mo.valid and mo.health > 0
end

-- p_sight.c:392-398 P_CheckSights2 marks MF2_SEETARGET only for a target
-- within 2048 units on each axis and in sight. P_LookForPlayers
-- (p_enemy.c:309) and the attack range checks (p_enemy.c:39, 66) need it.
local SIGHT = 2048*F
local function sees(mo, t)
    return not (mo.x > t.x+SIGHT or mo.x < t.x-SIGHT or mo.y > t.y+SIGHT or mo.y < t.y-SIGHT)
        and P_CheckSight(mo,t)
end

local function look(mo, limit, around)
    for p in players.iterate do
        local t = p.mo
        if p.spectator or not live(t) then continue end
        local d = distance(mo,t)
        if limit and (d > limit or abs(t.z-mo.z) > limit) then continue end
        if not around and d > 70*F then
            local turn = facing(mo,t)-mo.angle
            if turn < -ANGLE_90 or turn > ANGLE_90 then continue end
        end
        if sees(mo,t) then
            mo.target = t
            return true
        end
    end
end

-- p_enemy.c:95 P_Move steps diagonals by 47000/65536 of a unit per axis
-- for each point of speed. SRB2's table uses 46341.
local diagonals = {[1]={1,1},[3]={-1,1},[5]={-1,-1},[7]={1,-1}}
-- After a successful step the cartridge puts a walker on the floor
-- (p_enemy.c:132-133). SRB2 lets one that is in the air fall.
local function walkStep(mo, speed)
    local d = diagonals[mo.movedir]
    local moved
    if not d or not mo.health then
        moved = P_Move(mo,speed)
    elseif P_TryMove(mo,mo.x+d[1]*speed*47000,mo.y+d[2]*speed*47000,false) then
        mo.flags2 = $ & ~MF2_INFLOAT
        moved = true
    else
        -- Let a blocked floater rise or sink as P_Move does.
        return mo.valid and mo.flags & MF_FLOAT != 0 and P_Move(mo,speed)
    end
    if moved and mo.valid and mo.flags & MF_FLOAT == 0 then mo.z = mo.floorz end
    return moved
end
-- The object in a cartridge P_TryMove, which stops at solid middle
-- textures (see solidMiddle below).
local walking
local function step(mo, speed)
    walking = mo
    local moved = walkStep(mo,speed)
    walking = nil
    return moved
end

-- SRB2's P_NewChaseDir takes a first step at the PC enemy's speed.
-- Use the cartridge's speed on direction changes as well as straight runs.
local function turn(mo, speed)
    local target = mo.target
    if distance(mo,target) > 4096*F then mo.target = nil return end
    local old = mo.movedir
    local back = 8
    if old < 8 then back = (old+4)%8 end
    local function try(dir)
        if dir == 8 then return false end
        mo.movedir = dir
        if not step(mo,speed) then return false end
        mo.movecount = P_RandomByte() & 15
        return true
    end
    local dx,dy = target.x-mo.x,target.y-mo.y
    local x,y = 8,8
    if dx > 10*F then x=0 elseif dx < -10*F then x=4 end
    if dy > 10*F then y=2 elseif dy < -10*F then y=6 end
    if x != 8 and y != 8 then
        local diagonal = y + (dx > 0 and -1 or 1)*(dy > 0 and 1 or -1)
        if diagonal != back and try(diagonal) then return end
    end
    if P_RandomByte() > 200 or abs(dy) > abs(dx) then x,y = y,x end
    if (x != back and try(x)) or (y != back and try(y)) or try(old) then return end
    local ascending = P_RandomByte() & 1
    for i=0,7 do
        local dir = i
        if not ascending then dir = 7-i end
        if dir != back and try(dir) then return end
    end
    if not try(back) then mo.movedir = 8 end
end

local function face(mo)
    if mo.movedir < 8 then
        local delta = mo.movedir*ANGLE_45 - mo.angle
        mo.angle = $ + min(ANGLE_45,max(-ANGLE_45,delta))
    end
end

local function chase(mo, speed)
    face(mo)
    mo.movecount = $-1
    if mo.movecount < 0 or mo.movedir >= 8 or not step(mo,speed) then
        turn(mo,speed)
    end
end

local function walk(mo, s)
    if mo.type == MT_SPRINGSHELL and mo.state != mo.info.spawnstate then
        -- P_DoSpring uses the longer PC shell animation. The cartridge
        -- shell immediately resumes its two-frame walking cycle.
        P_SetMobjStateNF(mo, mo.info.spawnstate)
        mo.tics = -1
    end
    if s.wait then return end
    if not live(mo.target) and not look(mo) then
        s.frame, s.wait = 0, 15
        return
    end
    chase(mo,s.speed)
    s.frame, s.wait = s.step % s.frames, s.period
    s.step = $+1
end

local function fish(mo, s)
    if s.wait then return end
    s.wait = 3
    if mo.z <= max(mo.floorz, mo.watertop-64*F) then
        local degrees = AngleFixed(mo.angle)/F
        mo.momz = FixedMul(degrees and degrees*F/4 or 16*F, 56173)
        s.frame = 1
    elseif mo.momz < 0 then
        s.frame = 0
    end
end

-- p_base.c:421 P_XYMovement moves every non-player object by twice its
-- horizontal momentum each tick ("xuse = (mo->momx*2) & ~7"). Vertical
-- momentum moves once. Store cartridge momentum the way it really moves.
local function double(mo)
    mo.momx, mo.momy = 2*mo.momx, 2*mo.momy
end

local function aim(mo, target, speed)
    local dx, dy, dz = target.x-mo.x, target.y-mo.y, target.z-mo.z
    local d = max(F,P_AproxDistance(P_AproxDistance(dx,dy),dz))
    mo.angle = facing(mo,target)
    mo.momx = FixedMul(FixedDiv(dx,d),speed)
    mo.momy = FixedMul(FixedDiv(dy,d),speed)
    mo.momz = FixedMul(FixedDiv(dz,d),speed)
    double(mo)
end

local function buzz(mo, s)
    if s.wait then return end
    s.frame = 1-$
    if not live(mo.target) and not look(mo) then
        mo.momx, mo.momy, mo.momz = 0,0,0
        s.wait = 7
        return
    end
    s.wait = 2
    aim(mo,mo.target,s.speed*F)
    -- Stay above water. P_SpawnMobj leaves watertop at INT32_MAX until the
    -- first water check, and out of water it equals waterbottom.
    if mo.watertop != INT32_MAX and mo.watertop > mo.waterbottom
    and mo.z+mo.momz < mo.watertop then
        mo.momz = max(0,mo.watertop-mo.z)
    end
end

-- info.c S_DETONEXPLODE calls A_MineExplode (p_enemy.c:620-639): the
-- death sound, a 32-unit blast, a centre explosion with a second sound and
-- eight more within 63 units. The Deton itself plays out the explosion
-- frames and is gone, so nothing of it remains to chase or explode again.
local function mineExplode(mo)
    P_RadiusAttack(mo,mo,32*F)
    local blast = P_SpawnMobjFromMobj(mo,0,0,0,MT_SONIC3KBOSSEXPLODE)
    S_StartSound(blast,sfx_s3kb4)
    S_StartSound(blast,sfx_s3k6c)
    for i=1,8 do
        P_SpawnMobjFromMobj(mo,P_RandomRange(-63,63)*F,P_RandomRange(-63,63)*F,
            P_RandomRange(-63,63)*F,MT_SONIC3KBOSSEXPLODE)
    end
    P_RemoveMobj(mo)
end

-- A_DetonChase (p_enemy.c:2279-2312) makes the Deton an MF2_MISSILE. The
-- cartridge moves it first each tick (p_base.c:417-476 P_XYMovement, then
-- 481-583 P_ZMovement), with the momentum the last chase set. A blocked
-- step, the floor or the ceiling sets a missile's late call: L_MissileHit
-- or P_ExplodeMissile (p_enemy.c:2314-2328, p_mobj.c:237-249) puts it in
-- S_DETONEXPLODE. Its momentum is stored doubled, as it moves.
local function detonMove(mo)
    local z = mo.z
    if mo.momx or mo.momy then
        local xleft, yleft = mo.momx & ~7, mo.momy & ~7
        local xuse, yuse = xleft, yleft
        -- MAXMOVE, 30 units
        while abs(xuse) > 30*F or abs(yuse) > 30*F do
            xuse, yuse = $/2, $/2
        end
        for i=1,16 do
            if not (xleft or yleft) then break end
            xleft, yleft = $-xuse, $-yuse
            local moved = P_TryMove(mo,mo.x+xuse,mo.y+yuse,true)
            if not mo.valid then return false end
            if not moved then
                mineExplode(mo)
                return false
            end
        end
    end
    -- SRB2 lifts a missile onto a step of up to 24 units. The cartridge
    -- leaves it below the new floor, so P_ZMovement explodes it.
    if mo.z != z or mo.z != mo.floorz or mo.momz then
        mo.z = z+mo.momz
        if not mo.valid then return false end
        if mo.z <= mo.floorz or mo.z+mo.height > mo.ceilingz then
            mineExplode(mo)
            return false
        end
    end
    return true
end

-- A chasing Deton hits only what the cartridge makes solid: players other
-- than its target and monitors (p_base.c:95-146, info.c MF_SOLID). It
-- passes through its target as a missile passes its shooter and explodes
-- within 16 units of it (A_DetonChase). SRB2 would also hit other robots.
addHook("MobjMoveCollide",function(mo,thing)
    if campaign() and mo.x32 and mo.x32.chasing
    and (thing == mo.target or not (thing.player or thing.flags & MF_MONITOR)) then return false end
end,MT_DETON)

local function deton(mo, s)
    if s.wait then return end
    if not live(mo.target) then
        if not look(mo) then s.wait = 30 return end
        S_StartSound(mo, sfx_s3k86)
    end
    if s.chasing and not detonMove(mo) then return true end
    s.chasing = true
    local dx,dy,dz = mo.target.x-mo.x,mo.target.y-mo.y,mo.target.z-mo.z
    local d = P_AproxDistance(dx,dy)
    local pitch = R_PointToAngle2(0,0,d,dz)
    mo.angle = facing(mo,mo.target)
    P_InstaThrust(mo,mo.angle,FixedMul(cos(pitch),15*F/2))
    double(mo)
    mo.momz = FixedMul(sin(pitch),15*F/2)
    -- A_DetonChase (p_enemy.c:2298-2308) combines Y and Z first for
    -- the warning interval, then checks the level clock, not the bot's age.
    if d < 256*F then
        local interval = max(1,P_AproxDistance(dx,P_AproxDistance(dy,dz))/(64*F))
        if (leveltime*30/TICRATE)%interval == 0 then S_StartSound(mo,sfx_deton) end
    end
    if d < 16*F then
        mineExplode(mo)
        return true
    end
    -- Skip SRB2's own missile movement, which explodes it its own way.
    return true
end

-- p_maputl.c:142-166 FixedSqrt reads its argument as unsigned.
local function below(a, b)
    if (a < 0) == (b < 0) then return a < b end
    return a >= 0
end
local function cartSqrt(x)
    local root, hi, lo = 0, 0, x
    for i=0,23 do
        hi = (hi<<2)|(lo>>30)
        lo = lo<<2
        root = root<<1
        local test = (root<<1)+1
        if not below(hi,test) then
            hi = $-test
            root = $+1
        end
    end
    return root
end
-- The SH-2 divider saturates on overflow (sh2_fixed.s:38-50).
local function cartDiv(a, b)
    if b == 0 then return a < 0 and INT32_MIN or INT32_MAX end
    return FixedDiv(a,b)
end

-- p_mobj.c:796-822 P_SpawnMissile aims 32 units above the shooter along
-- the line to the target. FV3_Normalize (p_maputl.c:169-183) keeps each
-- 16.16 square in 32 bits, so beyond about 181 units the length wraps:
-- the shot still heads straight for its target, at a speed that depends
-- on the distance. The climb is doubled (p_mobj.c:817).
-- P_CheckMissileSpawn (p_mobj.c:776-785) then moves it half a tick ahead
-- and explodes it if it cannot stand there. The horizontal momentum is
-- stored doubled, as the cartridge moves it.
local function half(v) return (v-(v & 1))/2 end
local function spawnMissile(source, dest, kind, speed)
    local th = P_SpawnMobj(source.x,source.y,source.z+32*F,kind)
    if not (th and th.valid) then return end
    th.target, th.angle = source, facing(source,dest)
    local dx, dy, dz = dest.x-th.x, dest.y-th.y, dest.z-th.z
    local m = cartSqrt(FixedMul(dx,dx)+FixedMul(dy,dy)+FixedMul(dz,dz))
    local mx = FixedMul(cartDiv(dx,m),speed)
    local my = FixedMul(cartDiv(dy,m),speed)
    th.momz = 2*FixedMul(cartDiv(dz,m),speed)
    th.momx, th.momy = 2*mx, 2*my
    th.z = $+half(th.momz)
    walking = th
    local moved = P_TryMove(th,th.x+half(mx),th.y+half(my),true)
    walking = nil
    if not moved then
        if th.valid then P_ExplodeMissile(th) end
        return
    end
    return th.valid and th
end

-- p_enemy.c:2212-2277: A_TurretPower and A_TurretFire pick the first live
-- player within 2048 units.
local function inRange(mo)
    for p in players.iterate do
        if live(p.mo) and not p.spectator and distance(mo,p.mo) < 2048*F then return p.mo end
    end
end

-- S_TURRET waits 90 ticks and calls A_TurretPower as it begins. Each
-- S_TURRETFIRE lasts 8 and calls A_TurretFire. A map turret starts its
-- S_TURRET without the action, after 1 to 90 ticks (p_mobj.c:728), with
-- reactiontime 0 (p_mobj.c:331). A_TurretFire sets 15 when it finds 0
-- and returns to S_TURRET when its countdown reaches 0, so that burst
-- fires 15 shots. A_TurretPower plays the power-up sound and sets 15 only
-- with a player in range, which leaves 14 shots. Without one, the next
-- burst starts from 0 again.
local function turret(mo, s)
    if s.wait then return true end
    if s.react > 0 then
        s.react = $-1
        if s.react == 0 then
            s.wait = 90
            if inRange(mo) then
                S_StartSound(mo,sfx_trpowr)
                s.react = 15
            end
            return true
        end
    end
    if s.react == 0 then s.react = 15 end
    s.wait = 8
    local t = inRange(mo)
    if t then
        spawnMissile(mo,t,MT_TURRETLASER,10*F)
        S_StartSound(mo,sfx_trfire)
    end
    return true -- suppress SRB2's independent rapid-fire thinker
end

local function hood(mo, s)
    if s.wait then return end
    if s.jumping then
        if not P_IsObjectOnGround(mo) then return end
        s.jumping = false
        mo.momx, mo.momy = 0,0
    end
    if not live(mo.target) and not look(mo) then
        s.frame, s.wait, s.aiming = 0,30,false
        return
    end
    local t = mo.target
    local d = max(F,distance(mo,t))
    if s.aiming then
        s.aiming, s.wait = false,20
        mo.angle = facing(mo,t)
        local arrow = spawnMissile(mo,t,MT_ARROW,16*F)
        if not arrow then return end
        -- p_enemy.c:1745-1764 P_ParabolicMove from the arrow's position
        -- at 16 units against half a unit of gravity.
        local dx, dy = t.x-arrow.x, t.y-arrow.y
        local dh = max(1,P_AproxDistance(dx,dy))
        arrow.momx = FixedMul(FixedDiv(dx,dh),16*F)
        arrow.momy = FixedMul(FixedDiv(dy,dh),16*F)
        double(arrow)
        dh = max(1,FixedDiv(FixedMul(dh,F/2),16*F))
        arrow.momz = (dh>>1) + FixedDiv(t.z-arrow.z,dh<<1)
        return
    end
    s.frame = 0
    if d < 256*F and abs(t.z-mo.z) < 128*F and not (mo.flags2 & MF2_AMBUSH) then
        s.frame, s.jumping, s.wait, s.cooldown = 1,true,2,30
        mo.angle, mo.momz = -facing(mo,t),6*F
        P_InstaThrust(mo,mo.angle,6*F)
        double(mo)
        return
    end
    -- p_enemy.c:1840-1853 adds the halves of the two signed angles, so a
    -- turn across the back of the circle goes the long way round.
    mo.angle = mo.angle/2 + facing(mo,t)/2
    -- The countdown restarts at 30 whether or not the target is in range.
    s.cooldown = $-1
    if s.cooldown <= 0 then
        s.cooldown = 30
        if d < 3072*F then
            s.aiming, s.frame, s.wait = true,2,30
            S_StartSound(mo,sfx_x324a)
        end
    end
end

-- The guard's shield is a separate engine object. Keep the native shield
-- contact and reflection code, including recoil via extravalue1.
local function guard(mo, s)
    -- A shattered shield keeps its hit point (p_inter.c:370-384).
    local shield = mo.tracer
    if not (live(shield) and shield.state != S_EGGSHIELDBREAK) and not s.angry then
        s.angry, s.frame, s.wait, s.step = true,5,30,0
        mo.flags = $|MF_SPECIAL|MF_SHOOTABLE
        mo.threshold = 42
    end
    if s.wait then return end
    if not live(mo.target) and not look(mo,nil,s.angry) and not s.angry then
        s.frame, s.wait, s.step = 0,3,0
        return
    end
    local mul = (mo.flags2 & MF2_AMBUSH) and 2 or 1
    if s.angry then
        if live(mo.target) then chase(mo,7*mul) end
        s.frame = 6+s.step%4
    else
        local speed = mo.extravalue1*mul*F
        if speed and not P_TryMove(mo,mo.x+FixedMul(speed,cos(mo.angle)),
            mo.y+FixedMul(speed,sin(mo.angle)),false) and speed > 0 then
            local turn = mo.spawnpoint and mo.spawnpoint.args[0]
            mo.angle = $ + (turn == 1 and -ANGLE_90 or turn == 2 and ANGLE_90 or ANGLE_180)
        end
        mo.extravalue1 = min(7,$+1)
        s.frame, s.wait = 1+s.step%4,3
    end
    s.step = $+1
end

-- p_enemy.c:1901-1932 A_FaceStabRev runs in the tick A_Chase picks it.
-- With reactiontime 0 it sets 20 and plays the rev sound without moving.
-- Otherwise it counts down, stepping back 2 units, and charges at zero.
-- The cartridge spawns every mobj with reactiontime 0 (p_mobj.c:331
-- clears it and never copies info.c's 70), so the first rev lasts as
-- long as the rest. Pain keeps a rev's count: the next rev resumes it
-- silently. A_FaceStabHurl and A_FaceStabMiss leave it at 0.
local function rev(mo,s)
    if not s.react then
        s.react = 20
        S_StartSound(mo,sfx_x32c5)
        return
    end
    s.react = $-1
    if not s.react then
        s.phase, s.speed = "charge",3
        mo.angle = facing(mo,mo.target)
        S_StartSound(mo,sfx_x32b6)
    else
        P_TryMove(mo,mo.x-2*cos(mo.angle),mo.y-2*sin(mo.angle),false)
    end
end

local function stab(mo,s)
    if s.hp != mo.health then
        s.hp, s.phase, s.wait = mo.health,"hurt",30
        s.frame, s.speed = 0,0
    end
    if s.wait then
        -- A_FaceStabUnPain clears the flash as the one-tick
        -- S_FACESTABBER_PAIN2 begins, a tick before the Facestabber acts
        -- again (info.c:258-259, p_enemy.c:2026-2029).
        if s.phase == "hurt" and s.wait == 1 then mo.flags2 = $ & ~MF2_FRET end
        return
    end
    if s.phase == "hurt" then s.phase = nil end
    if not live(mo.target) and not look(mo,1024*F,true) then
        s.frame, s.phase = 0,nil
        return
    end
    if s.phase == "rev" then
        rev(mo,s)
    elseif s.phase == "charge" or s.phase == "stop" then
        s.frame = 2
        if s.phase == "charge" then
            -- A_FaceStabHurl checks the target cone before each step.
            -- It keeps the original heading and brakes once the target
            -- has moved outside the cone or the charge hits a wall.
            -- Hurl adds six 32nds to the difference before comparing
            -- it with 45 degrees. Divide first to avoid angle overflow.
            local diff = abs((facing(mo,mo.target)-mo.angle)/32)
            if diff < ANGLE_45/38 then
                s.speed = min(26,$+1)
                if not P_TryMove(mo,mo.x+s.speed*cos(mo.angle),mo.y+s.speed*sin(mo.angle),false) then
                    s.phase = "stop"
                end
            else
                s.phase = "stop"
            end
            if s.phase == "stop" then s.brake = 0 end
        end
        if s.phase == "stop" then
            s.brake = $+1
            if s.brake%3 == 0 then
                s.speed = $-2
                if P_IsObjectOnGround(mo) then
                    local dust = P_SpawnMobjFromMobj(mo,-16*cos(mo.angle),-16*sin(mo.angle),0,MT_DUST)
                    dust.momz = P_RandomRange(1,4)*F
                end
            end
            if s.speed <= 0 or not P_TryMove(mo,mo.x+s.speed*cos(mo.angle),
                mo.y+s.speed*sin(mo.angle),false) then
                s.phase, s.frame = nil,0
            end
        end
    elseif not mo.movecount and sees(mo,mo.target)
    and P_RandomByte() >= min(200,distance(mo,mo.target)/F-64) then
        s.phase, s.frame = "rev",0
        rev(mo,s)
    else
        chase(mo,3)
        s.frame = 1-$
    end
end

-- p_mobj.c:700-706 gives each Facestabber one jet. It thinks after its
-- owner every tick (p_base.c:790-806) and sits 36 units behind it: 72 up
-- during A_FaceStabHurl, else 36. It shows only from the rev to the hurl,
-- not while braking, in pain or walking.
local function stabber(mo,s)
    stab(mo,s)
    local jet = s.jet
    if not (jet and jet.valid) then
        jet = P_SpawnMobjFromMobj(mo,0,0,0,MT_THOK)
        jet.sprite,jet.frame,jet.tics,jet.fuse = SPR_JETF,FF_FULLBRIGHT,-1,0
        s.jet = jet
    end
    -- The first tick of the charge only aims (S_FACESTABBER_CHARGE2).
    local hurl = s.phase == "charge" and s.frame == 2
    if s.phase == "rev" or s.phase == "charge" then
        jet.flags2 = $ & ~MF2_DONTDRAW
    else
        jet.flags2 = $|MF2_DONTDRAW
    end
    P_MoveOrigin(jet,mo.x-36*cos(mo.angle),mo.y-36*sin(mo.angle),mo.z+(hurl and 72 or 36)*F)
    x32follow(jet,mo)
end
addHook("MobjDeath",function(mo)
    local jet = mo.x32 and mo.x32.jet
    if jet and jet.valid then P_RemoveMobj(jet) end
end,MT_FACESTABBER)

-- Contacts use the player's pre-movement position and the full
-- forward half-plane, independently of the narrower charge cone. Only
-- S_FACESTABBER_CHARGE3, the hurl, protects it (p_inter.c:316-327), not
-- the aiming tick before it.
addHook("PlayerCanDamage",function(p,mo)
    if mo and mo.valid and mo.type == MT_FACESTABBER and mo.x32
    and mo.x32.phase == "charge" and mo.x32.frame == 2 and p.mo and p.mo.valid then
        local turn = R_PointToAngle2(mo.x,mo.y,p.mo.x-p.mo.momx,p.mo.y-p.mo.momy)-mo.angle
        if turn > -ANGLE_90 and turn < ANGLE_90 then return false end
    end
end)

-- Private states keep the cartridge's three single-beam attacks local to
-- this boss. SRB2 uses the upper 16 bits for the laser countdown flag.
local function centerBeam(index, offset, after)
    local ids = {}
    for i=1,8 do
        local name = "S_X32BEAM"..index.."_"..i
        freeslot(name)
        ids[i] = _G[name]
    end
    local function step(i,frame,tics,action,a,b)
        states[ids[i]] = {sprite=SPR_EGGM, frame=frame, tics=tics,
            action=action, var1=a or 0, var2=b or 0, nextstate=ids[i+1] or after}
    end
    step(1,0,0,A_PrepareRepeat,45)
    for i=1,4 do step(i+1,offset+i,i == 1 and 15 or 3,A_FaceTarget) end
    step(6,offset+7,1,A_Boss1Laser,MT_LASER,3)
    step(7,offset+6,1,A_Boss1Laser,MT_LASER,3|(1<<16))
    step(8,offset+6,0,A_Repeat,45,ids[6])
    return ids[1]
end
local panic = centerBeam(1,0,centerBeam(2,8,centerBeam(3,0,S_EGGMOBILE_ROFL)))

-- p_enemy.c:309-331: P_LookForPlayers without a target in sight hands
-- the target to the next player in the game and fails.
local function nextPlayer(mo)
    local first, after, pick
    for p in players.iterate do
        local t = p.mo
        if p.spectator or not (t and t.valid) then continue end
        if not first then first = t end
        if after and not pick then pick = t end
        if t == mo.target then after = true end
    end
    mo.target = pick or first
end

-- p_base.c:652-664 P_Boss1Thinker: without a shootable target the boss
-- takes the next player at once (P_LookForPlayers cannot see before it has
-- a target) and waits for the next tick. Then A_Boss1Chase, p_enemy.c
-- 1209-1277, with reactiontime from 0 (p_mobj.c:331): turn, and pick a
-- new direction on the tick after every attack (MF2_JUSTATTACKED).
local function mobile(mo,s)
    if mo.state != S_EGGMOBILE_STND then return end
    mo.tics = -1
    local t = mo.target
    if not (t and t.valid and t.player and t.flags & MF_SHOOTABLE) then
        nextPlayer(mo)
        return
    end
    if s.age <= 5 then mo.movecount = 60 end
    s.cooldown = max(0,$-1)
    if mo.z < mo.floorz+33*F then mo.z = mo.floorz+33*F end
    face(mo)
    if s.attacked then
        s.attacked = nil
        turn(mo,4)
    elseif not mo.movecount and not s.cooldown and distance(mo,t) <= 768*F then
        if mo.health <= 3 then
            mo.state = panic
        else
            mo.state = (P_RandomByte() & 1) and S_EGGMOBILE_RATK1 or S_EGGMOBILE_LATK1
        end
        s.attacked, s.cooldown = true,60
    else
        mo.movecount = $-1
        if mo.movecount < 0 or mo.movedir >= 8 or not step(mo,4) then turn(mo,4) end
    end
end

-- S_EGGMOBILE_STND lasts one tick, so the cartridge runs A_Boss1Chase as
-- each tick's state countdown re-enters it, including the countdown that
-- ends a pain dash or an attack (p_base.c:1056-1066). mobile() runs it on
-- later ticks. Run it, not SRB2's own chase, on the tick of the change.
function A_Boss1Chase(actor,var1,var2)
    if not (campaign() and actor.type == MT_EGGMOBILE and actor.x32) then return super(actor,var1,var2) end
    mobile(actor,actor.x32)
end

-- p_base.c P_MobjThinker for objects that SRB2 would otherwise move with
-- its own speeds, gravity and friction. Each cartridge tick runs
-- P_XYMovement (twice the momentum, in MAXMOVE steps; a blocked move
-- stops dead; friction only on the floor), P_ZMovement (the move, then
-- half a unit of gravity, a third of that under water, or the type's
-- floor and ceiling reactions), the type's own actions and then its
-- state countdown, calling the cartridge action as each state begins.
-- def.height is the cartridge info.c height. Momentum is in cartridge
-- units: this moves it twice, so nothing here is pre-doubled.
local STOPSPEED, FRICTION, MAXMOVE = F/30, 0xd240, 30*F

-- p_mobj.c GetWatertopMo: the surface of the water around the object's
-- middle, or nil where the sector has none.
local function waterTop(mo, height)
    local middle, top = mo.z+height/2, nil
    for rover in mo.subsector.sector.ffloors() do
        if rover.fofflags & FOF_EXISTS and rover.fofflags & FOF_SWIMMABLE
        and rover.bottomheight <= middle and (top == nil or rover.topheight > top) then
            top = rover.topheight
        end
    end
    return top
end

local function cartState(mo, state, def)
    if state == S_NULL then
        P_RemoveMobj(mo)
        return false
    end
    P_SetMobjStateNF(mo, state)
    if not mo.valid then return false end
    mo.tics = def.tics and def.tics[state] or states[state].tics
    local action = def.actions and def.actions[state]
    if action then action(mo, def) end
    return mo.valid
end

local function cartThink(mo, def, specific)
    if not mo.x32cart then
        mo.x32cart = true
        if def.tics and def.tics[mo.state] then mo.tics = def.tics[mo.state] end
    end
    -- p_base.c:417-476 P_XYMovement
    if mo.momx or mo.momy then
        local xleft, yleft = (2*mo.momx) & ~7, (2*mo.momy) & ~7
        local xuse, yuse = xleft, yleft
        while abs(xuse) > MAXMOVE or abs(yuse) > MAXMOVE do
            xuse, yuse = $/2, $/2
        end
        local blocked = false
        for i=1,16 do
            if not (xleft or yleft) then break end
            xleft, yleft = $-xuse, $-yuse
            local x, y = mo.x+xuse, mo.y+yuse
            if def.noclip then P_MoveOrigin(mo,x,y,mo.z)
            elseif not P_TryMove(mo,x,y,true) then blocked = true end
            if not mo.valid then return end
            if blocked then
                mo.momx, mo.momy = 0,0
                break
            end
        end
        -- p_base.c:388-411 P_ApplyFriction, on the floor only.
        if not blocked and mo.z <= mo.floorz then
            if abs(mo.momx) < STOPSPEED and abs(mo.momy) < STOPSPEED then
                mo.momx, mo.momy = 0,0
            else
                mo.momx, mo.momy = FixedMul(mo.momx,FRICTION), FixedMul(mo.momy,FRICTION)
            end
        end
    end
    -- p_base.c:481-583 P_ZMovement. Setting z also checks contacts and
    -- updates floorz and ceilingz, as SRB2's own P_ZMovement does.
    if mo.z != mo.floorz or mo.momz then
        mo.z = $+mo.momz
        if not mo.valid then return end
        if mo.z <= mo.floorz then
            mo.z = mo.floorz
            if def.floor then
                if not def.floor(mo, def) then return end
            elseif mo.momz < 0 then
                mo.momz = 0
            end
        elseif not (mo.flags & MF_NOGRAVITY) then
            local top = waterTop(mo, def.height)
            mo.momz = $ - ((top != nil and top > mo.z+def.height/2) and F/2/3 or F/2)
        end
        if mo.z+def.height > mo.ceilingz then
            mo.z = mo.ceilingz-def.height
            if def.ceiling then
                P_RemoveMobj(mo)
                return
            elseif mo.momz > 0 then
                mo.momz = 0
            end
        end
    end
    if specific and not specific(mo, def) then return end
    if not mo.valid then return end
    if mo.tics >= 0 then
        mo.tics = $-1
        if not mo.tics then cartState(mo, states[mo.state].nextstate, def) end
    end
end

-- p_enemy.c:1151-1169 A_BubbleRise, run as each bubble state begins: a
-- 1/32 rise per tick (the big bubble sets 1.2), a half-unit drift now and
-- then, and removal once the middle leaves the water.
local function bubbleRise(mo, def)
    if mo.type == MT_EXTRALARGEBUBBLE then
        mo.momz = 78643
    else
        mo.momz = $+F/32
    end
    local turn
    if P_RandomByte() < 32 then
        turn = 0
        if P_RandomByte() & 1 then turn = ANGLE_90 end
    elseif P_RandomByte() < 32 then
        turn = ANGLE_180
        if P_RandomByte() & 1 then turn = -ANGLE_90 end
    end
    if turn != nil then
        P_InstaThrust(mo,mo.angle+turn,(P_RandomByte() & 1) and F/2 or -F/2)
    end
    local top = waterTop(mo, def.height)
    if top == nil or mo.z+def.height/2 > top then P_RemoveMobj(mo) end
end
local rising = {[S_SMALLBUBBLE]=bubbleRise, [S_MEDIUMBUBBLE]=bubbleRise,
    [S_LARGEBUBBLE1]=bubbleRise, [S_LARGEBUBBLE2]=bubbleRise, [S_EXTRALARGEBUBBLE]=bubbleRise}
local function pop(mo)
    P_RemoveMobj(mo)
    return false
end
-- p_base.c:505-523: a medium bubble that reaches the floor splits into
-- four small ones, thrown out at up to 4, 8, 16 and 12 units.
local function split(mo)
    for _,spread in ipairs({{32,1,1},{64,1,-1},{128,-1,1},{96,-1,-1}}) do
        local small = P_SpawnMobj(mo.x,mo.y,mo.z,MT_SMALLBUBBLE)
        if small and small.valid then
            small.momx = $+spread[2]*(P_RandomByte()%spread[1])*F/8
            small.momy = $+spread[3]*(P_RandomByte()%spread[1])*F/8
        end
    end
    return pop(mo)
end
local bubbles = {
    [MT_SMALLBUBBLE]={height=4*F, noclip=true, floor=pop, ceiling=true, actions=rising},
    [MT_MEDIUMBUBBLE]={height=8*F, noclip=true, floor=split, ceiling=true, actions=rising},
    [MT_EXTRALARGEBUBBLE]={height=43*F, noclip=true, ceiling=true, actions=rising}
}
for kind,def in pairs(bubbles) do
    addHook("MobjThinker",function(mo)
        if not campaign() then return end
        -- SRB2's own breath and splash bubbles for 32X Sonic. New thinkers
        -- run in the tic they spawn, so these never show. P_DoBubbleBreath
        -- marks its bubbles with threshold 42 after spawning them.
        if mo.x32native == "breath" and mo.threshold == 42 or mo.x32native == "splash" then
            P_RemoveMobj(mo)
            return true
        end
        if not pause() then
            x32step(mo)
            cartThink(mo,def)
        end
        return true
    end,kind)
end

-- p_enemy.c:1648-1680 A_BubbleSpawn, every 7 ticks on alternate frames,
-- with SRB2's own 8 tics and extra-large window replaced.
local spawnBubble = function(mo)
    local top = waterTop(mo,8*F)
    if top == nil or mo.z >= top-32*F then
        mo.flags2 = $|MF2_DONTDRAW
        return
    end
    mo.flags2 = $ & ~MF2_DONTDRAW
    local near = false
    for p in players.iterate do
        if p.mo and p.mo.valid and distance(mo,p.mo) < 1024*F then near = true break end
    end
    if not near then return end
    local prandom = P_RandomByte()
    local kind
    if (leveltime*30/TICRATE)%90 < 8 then kind = MT_EXTRALARGEBUBBLE
    elseif prandom > 128 then kind = MT_SMALLBUBBLE
    elseif prandom < 128 and prandom > 96 then kind = MT_MEDIUMBUBBLE end
    if kind then P_SpawnMobj(mo.x,mo.y,mo.z+4*F,kind) end
end
local SPAWNER = {height=8*F, tics={[S_BUBBLES1]=7,[S_BUBBLES2]=7,[S_BUBBLES3]=7,[S_BUBBLES4]=7},
    actions={[S_BUBBLES1]=spawnBubble,[S_BUBBLES3]=spawnBubble}}
addHook("MobjThinker",function(mo)
    if not campaign() then return end
    if pause() then return true end
    if not mo.x32cart then
        mo.x32cart = true
        mo.tics = 7
    end
    mo.tics = $-1
    if not mo.tics then cartState(mo,states[mo.state].nextstate,SPAWNER) end
    return true
end,MT_BUBBLES)

-- p_enemy.c:937-958 P_SpawnBoss1Junk throws the Eggmobile's two pods
-- sideways at 4 units and up at 4 for 30 ticks. They pass through walls
-- (info.c MT_BOSSJUNK is MF_NOCLIP) and don't blink. The cartridge's
-- A_BossDeath (p_enemy.c:994-1000) spawns no junk for Egg Slimer.
local JUNK = {height=64*F, noclip=true, tics={[S_BOSSEGLZ1]=30,[S_BOSSEGLZ2]=30}}
addHook("MobjThinker",function(mo)
    if not campaign() then return end
    if not mo.x32cart and mo.state != S_BOSSEGLZ1 and mo.state != S_BOSSEGLZ2 then
        P_RemoveMobj(mo)
        return true
    end
    mo.flags2 = $ & ~MF2_DONTDRAW
    if not pause() then
        x32step(mo)
        cartThink(mo,JUNK)
    end
    return true
end,MT_BOSSJUNK)

-- p_inter.c:370-384: the shattered Egg Guard shield flies along its
-- facing at 3 units and up at 4 under gravity for TICRATE/2 ticks.
local SHIELD = {height=128*F, tics={[S_EGGSHIELDBREAK]=15}}

-- Egg Slimer's goop (p_enemy.c:1419-1446 A_GooSpray, 1500-1525
-- A_Boss2Pogo) lasts 255 ticks. It stops dead and sticks where it lands
-- (p_base.c:535-540). A touch removes it (p_inter.c:422-425), and so does
-- the boss's defeat (p_inter.c:553-559).
local GOOP = {height=4*F, tics={[S_GOOP1]=2,[S_GOOP2]=2}}
GOOP.floor = function(mo)
    mo.momx,mo.momy,mo.momz = 0,0,0
    if not cartState(mo,S_GOOP3,GOOP) then return false end
    S_StartSound(mo,sfx_ghit)
    return true
end
local function goopLife(mo)
    mo.reactiontime = $-1
    if mo.reactiontime <= 0 or mo.x32spent then
        P_RemoveMobj(mo)
        return false
    end
    return true
end
local function goop(mo, x, y, z, momx, momy)
    local g = P_SpawnMobj(x,y,z,MT_GOOP)
    if not (g and g.valid) then return end
    g.momx,g.momy,g.momz,g.reactiontime,g.x32goop = momx,momy,4*F,255,true
    return g
end
addHook("MobjThinker",function(mo)
    if not campaign() or not mo.x32goop then return end
    if not pause() then
        x32step(mo)
        cartThink(mo,GOOP,goopLife)
    end
    return true
end,MT_GOOP)
-- The cartridge's goop is a pickup (MF_SPECIAL): a touch removes it even
-- while the player flashes, unless P_CanPickupItem refuses pickups just
-- after a hit. ShouldDamage sees every touch before SRB2's flash check.
-- p_inter.c:56-62 refuses them while pw_flashing is above
-- (FLASHINGTICS/4)*3 = 66 of FLASHINGTICS = 90 cartridge ticks. The hit
-- sets 90 (p_inter.c:615), which holds through the pain hop. As the pain
-- state ends p_mobj.c:200-204 drops it to 89, and p_user.c:1832-1833
-- takes one off each tick after that, so pickups resume 23 cartridge
-- ticks after the landing tick. SRB2's 105-tic timer allows them 26 tics
-- after it, up to a tic early.
-- 32X Sonic's own lockout comes from the character pack (sonic.lua).
-- Other characters keep SRB2's P_CanPickupItem, for the goop as well.
addHook("ShouldDamage",function(mo,inflictor)
    if not (campaign() and inflictor and inflictor.valid and inflictor.x32goop and mo.player) then return end
    local sonic = mo.skin == "sonic32x" and rawget(_G,"x32sonic")
    if sonic and sonic.canPickup(mo.player)
    or not sonic and P_CanPickupItem(mo.player,false) then
        inflictor.x32spent = true
    end
end,MT_PLAYER)
addHook("MobjDeath",function()
    if not campaign() then return end
    for mo in mobjs.iterate() do
        if mo.type == MT_GOOP and mo.x32goop then mo.x32spent = true end
    end
end,MT_EGGMOBILE2)

-- p_enemy.c:1528-1576 A_Boss2PogoTarget with S_EGGMOBILE2_POGO2's 9 and
-- 8: bounce 9 units up and wander at speed 2 times 8, back off the same
-- way while the target flashes, or within 512 units bounce 11.25 up and
-- aim to land on the target's head. Its airtime uses half a unit of
-- gravity, positive, so the thrust it negates comes out forward.
local function pogoTarget(mo)
    local t = mo.target
    if not t or not t.valid then return end
    local dist = P_AproxDistance(mo.x-t.x,mo.y-t.y)
    local jump, wander = 9*F, 2*8*F
    if (t.player and t.player.powers[pw_flashing] > TICRATE) or mo.flags2 & MF2_FRET then
        local prandom = P_RandomByte()
        mo.z = $+1
        mo.momz = jump
        mo.angle = facing(mo,t) + ((P_RandomByte() & 1) and -prandom or prandom)
        P_InstaThrust(mo,mo.angle+ANGLE_180,wander)
    elseif dist < 512*F then
        mo.z = $+1
        mo.momz = jump + (jump>>2)
        -- P_GetPlayerHeight() is info.c's 48 for MT_PLAYER.
        local zoffs = 24*F + (t.floorz-mo.floorz)
        local airtime = 2*FixedDiv(-mo.momz - FixedSqrt(FixedMul(mo.momz,mo.momz)+zoffs), F/2)
        mo.angle = facing(mo,t)
        P_InstaThrust(mo,mo.angle,-FixedDiv(dist,airtime))
    else
        local prandom = P_RandomByte()
        mo.z = $+1
        mo.momz = jump
        mo.angle = facing(mo,t) + ((P_RandomByte() & 1) and -(prandom>>2) or prandom>>2)*ANG1
        P_InstaThrust(mo,mo.angle,wander)
    end
    if not mo.valid then return end
    S_StartSound(mo,sfx_pogo)
    mo.reactiontime = 1
end
local SLIMER = {height=84*F, actions={[S_EGGMOBILE2_POGO2]=pogoTarget}}

-- p_enemy.c:1486-1525 A_Boss2Pogo: land in POGO1 within 8 units of the
-- floor, or spray eight goops on the way down once per bounce.
local function pogo(mo)
    if mo.z <= mo.floorz+8*F and mo.momz <= 0 then
        if mo.state != S_EGGMOBILE2_POGO1 then cartState(mo,S_EGGMOBILE2_POGO1,SLIMER) end
    elseif mo.momz < 0 and mo.reactiontime then
        for i=1,8 do
            mo.movedir = ($+1)%8
            local a = mo.movedir*ANGLE_45
            goop(mo,mo.x,mo.y,mo.z+84*F+24*F,3*cos(a),3*sin(a))
        end
        mo.reactiontime = 0
        S_StartSound(mo,sfx_gspray)
    end
    return mo.valid
end

-- p_base.c:689-745 P_Boss2Thinker in the pinch phase: clear the flash and
-- stop on the last pain tick, pick a player, then pogo from the standing
-- and pogo states only.
local function boss2(mo)
    if mo.flags2 & MF2_FRET and states[mo.state].nextstate == S_EGGMOBILE2_STND and mo.tics == 1 then
        mo.flags2 = $ & ~(MF2_FRET|MF2_SKULLFLY)
        mo.momx,mo.momy,mo.momz = 0,0,0
    end
    if not mo.tracer then A_BossJetFume(mo,0,0) end
    local t = mo.target
    if not (t and t.valid and t.health > 0 and t.flags & MF_SHOOTABLE) then
        -- P_LookForPlayers takes the next player in the game as its target.
        for p in players.iterate do
            if p.mo and p.mo.valid and not p.spectator then mo.target = p.mo break end
        end
        return true
    end
    if mo.state == S_EGGMOBILE2_STND
    or (mo.state >= S_EGGMOBILE2_POGO1 and mo.state <= S_EGGMOBILE2_POGO4) then
        mo.flags = $ & ~MF_NOGRAVITY
        return pogo(mo)
    end
    return true
end

local function slimer(mo, s)
    if mo.health > 3 then return end
    -- A_Boss2TakeDamage sets reactiontime 1, which SRB2's P_DamageMobj
    -- clears again. It lets the fall after each hit spray goop.
    if s.hp != mo.health then s.hp, mo.reactiontime = mo.health,1 end
    cartThink(mo,SLIMER,boss2)
    return true
end

-- Egg Slimer circles a fixed 256-unit axis at three degrees per tick.
-- At three hits left slimer() runs the cartridge's pogo phase.
addHook("BossThinker",function(mo)
    if not campaign() or not mo.x32 then return end
    -- P_Boss2Thinker clears the cartridge's flash on the last pain tic.
    -- Our orbit replaces the PC thinker that would count down movecount.
    if mo.state == S_EGGMOBILE2_PAIN and mo.tics == 1 then
        mo.flags2 = $ & ~(MF2_FRET|MF2_SKULLFLY)
        mo.movecount, mo.momx, mo.momy, mo.momz = 0,0,0,0
    end
    if mo.health <= 3 or mo.state != S_EGGMOBILE2_STND then return end
    -- The orbit bypasses the PC jet spawner until the first hit.
    if not mo.tracer then A_BossJetFume(mo,0,0) end
    local s = mo.x32
    if s.cx == nil then
        for point in mapthings.iterate do
            if point.type == 1700 then
                s.cx, s.cy = point.x*F,point.y*F
                s.orbit = FixedAngle((point.angle%360)*F)
                break
            end
        end
        if s.cx == nil then return end
        -- A_Boss2Chase (p_enemy.c:1452-1466) turns movecount 0 into -1
        -- and decrements reactiontime, an unsigned char that starts at 0
        -- (p_mobj.c:331), so the first reversal comes on the 256th tick.
        s.direction, s.reverse = -1,256
    end
    -- A_Boss2TakeDamage (p_enemy.c:1586-1590) sets reactiontime 1, so the
    -- orbit also reverses on the first tick after each hit.
    if s.hp != mo.health then s.hp, s.reverse = mo.health,1 end
    s.reverse = $-1
    if not s.reverse then
        s.reverse, s.direction = max(60,P_RandomByte()),-s.direction
    end
    s.orbit = $+s.direction*FixedAngle(3*F)
    local x,y = s.cx+256*cos(s.orbit),s.cy+256*sin(s.orbit)
    mo.angle = R_PointToAngle2(mo.x,mo.y,x,y)
    P_MoveOrigin(mo,x,y,mo.z)
    if s.age % (mo.health*15/10) == 1 then
        local a = P_RandomByte()<<24
        local speed = (P_RandomByte() & 1) and 6 or (P_RandomByte()>128 and 9 or 3)
        goop(mo,mo.x,mo.y,mo.z+84*F+56*F,speed*cos(a),speed*sin(a))
        S_StartSound(mo,sfx_gspray)
    end
    return true
end, MT_EGGMOBILE2)

-- The cartridge blinks all three exhaust sprites on alternate game tics.
addHook("MobjThinker",function(mo)
    if not campaign() or not mo.target or not mo.target.x32 then return end
    if leveltime*30/TICRATE & 1 then mo.flags2 = $|MF2_DONTDRAW
    else mo.flags2 = $ & ~MF2_DONTDRAW end
    -- SRB2 places the exhaust behind the boss's game position each tic.
    x32follow(mo,mo.target)
end,MT_JETFUME1)

-- Contact and damage can change states after an actor has already
-- thought. Select the final artwork once all contacts have run.
local pending, natives = {}, {}

-- p_base.c:631-646: each tick of the dash leaves an opaque copy of the
-- pilot's state and the vehicle, MT_GHOSTs that p_base.c:917-937 removes
-- when their reactiontime of 12 runs out. A new one counts its first tick
-- at once, so each shows for 11 ticks. The pack's boss frames already
-- combine pilot and vehicle. SRB2's own fading ghosts are removed.
addHook("MobjSpawn",function(mo)
    if campaign() then natives[#natives+1] = mo end
end,MT_GHOST)
local function afterimages(mo)
    local s = mo.x32
    if not s or mo.x32thought != leveltime-1 then return end
    local list = s.ghosts or {}
    s.ghosts = list
    for i=#list,1,-1 do
        local g = list[i]
        if g.valid then g.x32life = $-1 end
        if not (g.valid and g.x32life > 0) then
            if g.valid then P_RemoveMobj(g) end
            table.remove(list,i)
        end
    end
    if not mo.x32dash then return end
    local g = P_SpawnMobj(mo.x,mo.y,mo.z,MT_THOK)
    if not (g and g.valid) then return end
    g.sprite, g.frame, g.angle, g.tics, g.fuse = mo.sprite, mo.frame, mo.angle, -1, 0
    g.x32life = 11
    list[#list+1] = g
end
local function bossFrame(mo)
    local first = mo.type == MT_EGGMOBILE
    if mo.state == S_EGGMOBILE2_PAIN2 then
        -- The cartridge uses the same 24-tic pain state during pogo
        -- jumps and orbit. Keep the damage action that already ran.
        local left = mo.tics
        P_SetMobjStateNF(mo,S_EGGMOBILE2_PAIN)
        mo.tics = left
    elseif mo.state == S_EGGMOBILE_RATK2 then
        mo.tics = min($,5)
    elseif mo.state == S_EGGMOBILE_ROFL then
        -- One long hold, one two-tic laugh and one two-tic return.
        mo.tics = min($,34)
        mo.frame = (mo.tics <= 4 and mo.tics > 2) and 18 or 17
    end
    mo.sprite = first and SPR_XGGM or SPR_XGGN
    local frame = min(mo.frame & FF_FRAMEMASK, first and 21 or 6)
    mo.frame = ($ & ~FF_FRAMEMASK) | frame
end

-- p_enemy.c:965-980 P_DoBossDefaultDeath: the cartridge's boss heads for
-- the map's first fly point, climbing half a unit a tick for 2*TICRATE
-- ticks. SRB2 would climb 2 units a tic for 35 tics, turn on the way and
-- never stop. flee() runs the cartridge's flight instead.
function A_BossDeath(actor,var1,var2)
    super(actor,var1,var2)
    if not (campaign() and actor.valid and actor.flags2 & MF2_BOSSFLEE
    and (actor.type == MT_EGGMOBILE or actor.type == MT_EGGMOBILE2)) then return end
    local fly
    for mo in mobjs.iterate() do
        if mo.type == MT_BOSSFLYPOINT then fly = mo break end
    end
    actor.target, actor.x32flee = fly, {wait=2*30}
    actor.momx, actor.momy, actor.momz = 0,0,F/2
    actor.movedir, actor.extravalue1 = 0,0
end

-- S_EGGMOBILE_PAIN2 calls A_SkullAttack (p_enemy.c:681-761). The cartridge
-- dashes at SKULLSPEED, 24 units of momentum, moved twice per tick
-- (p_base.c:417-476). Its search for open floor never succeeds at the
-- range of a hit: a line attack aimed dist units out cannot land more
-- than dist + 2*radius away, so the last angle tried wins, 80 degrees to
-- one side of the target, as the macro adds i twice. SRB2 uses 20 units.
function A_SkullAttack(actor,var1,var2)
    if not (campaign() and actor.type == MT_EGGMOBILE) then return super(actor,var1,var2) end
    local t = actor.target
    if not (t and t.valid) then return end
    actor.flags2, actor.x32skull = $|MF2_SKULLFLY, true
    S_StartSound(actor,actor.info.activesound)
    actor.angle = facing(actor,t)
    P_RandomByte() -- i and j only swap: i+j is 36 either way
    -- dostuff(j-8) ends at (36-8)*10 degrees, dostuff(j+8) at (36+8)*10.
    actor.angle = $+((P_RandomByte() & 1) and 28 or 44)*(ANGLE_90/9)
    actor.momx, actor.momy, actor.momz = 24*cos(actor.angle), 24*sin(actor.angle), 0
    double(actor)
end

-- info.c alternates the fleeing bosses' explosions: FLEE1 passes
-- MT_EXPLODE to A_BossScream and FLEE2 keeps the S3K default.
function A_BossScream(actor,var1,var2)
    if campaign() and (actor.state == S_EGGMOBILE_FLEE1 or actor.state == S_EGGMOBILE2_FLEE1) then
        var2 = MT_EXPLODE
    end
    super(actor,var1,var2)
end

-- A_BossScream also emits a two-tic spark at the supplied height.
-- Use the final state transition so a skipped tic never spawns it twice.
freeslot("SPR_XFRT")
local sparks = {[S_FACESTABBER_DIE1]=1,[S_FACESTABBER_DIE2]=1,
    [S_EGGMOBILE_FLEE1]=90,[S_EGGMOBILE2_FLEE1]=90}
local function contactFrame(mo)
    if mo.health <= 0 and mo.state != mo.x32lastdeath then
        mo.x32lastdeath = mo.state
        local height = sparks[mo.state]
        if height then
            local spark = P_SpawnMobjFromMobj(mo,0,0,height*F,MT_THOK)
            local now = (leveltime-1)*30/TICRATE
            spark.sprite,spark.frame = SPR_XFRT,0
            spark.tics = ((now+2)*TICRATE+29)/30 - (leveltime-1)
        end
    end
    if mo.type == MT_EGGMOBILE or mo.type == MT_EGGMOBILE2 then
        bossFrame(mo)
        if mo.type == MT_EGGMOBILE then afterimages(mo) end
    elseif mo.type == MT_FACESTABBER and mo.sprite == SPR_CBFS then
        -- Pain and the alternating two-tic death poses use frame A.
        -- Leave the invisible poses and final explosion alone.
        mo.sprite,mo.frame = SPR_XBFS,0
    elseif mo.type == MT_EGGSHIELD and mo.state == S_EGGSHIELDBREAK then
        mo.sprite,mo.tics = SPR_XSHI,min(mo.tics,15)
        mo.flags2 = $ & ~MF2_DONTDRAW
    elseif mo.type == MT_SPRINGSHELL and mo.health > 0 and mo.sprite == SPR_SSHL then
        mo.sprite,mo.frame = SPR_XSHL,mo.x32 and mo.x32.frame or 0
    elseif mo.state == S_ARROWBONK or mo.state == S_TURRETLASEREXPLODE2 then
        -- Arrows vanish on impact. Turret shots have a single impact pose.
        P_RemoveMobj(mo)
    elseif mo.type == MT_TURRET and mo.state == S_TURRETSHOCK1 then
        -- The cartridge's falling block destroys the turret immediately
        -- and throws a ring of explosions around the impact (p_floor.c:341-
        -- 354), with only sfx_s3k_3d and no electric fizzle.
        S_StopSoundByID(mo,mo.info.painsound)
        S_StartSound(mo,mo.info.deathsound)
        for i=0,7 do
            local a = i*ANGLE_45
            P_SpawnMobjFromMobj(mo,112*cos(a),112*sin(a),0,MT_EXPLODE)
        end
        P_SetMobjStateNF(mo,S_XPLD1)
    end
end
addHook("PostThinkFrame",function()
    for i,mo in ipairs(natives) do
        local t = mo.valid and mo.target
        if t and t.valid and t.type == MT_EGGMOBILE then P_RemoveMobj(mo) end
        natives[i] = nil
    end
    for i,mo in ipairs(pending) do
        -- p_tick.c:366-382 runs every P_PlayerThink before P_RunMobjBase,
        -- so a shield shattered in a tick moves and counts that tick. One
        -- that already thought this tic before Sonic reached it catches up.
        if mo.valid and mo.x32late then
            mo.x32late = nil
            x32step(mo,leveltime-1)
            cartThink(mo,SHIELD)
        end
        if mo.valid then contactFrame(mo) end
        pending[i] = nil
    end
end)

-- p_base.c:592-617 and 683-708, in the order P_MobjThinker runs them
-- (p_base.c:1025-1066): move without clipping by twice the momentum, climb,
-- then count down. At zero the boss turns to the fly point and takes a
-- climb of the slope over 256, nearly level. It flies at 12 units of
-- momentum until it is within 32 units, then stops for good: MF2_BOSSFLEE
-- clears, which turns the camera back to the map's centre (p_camera.c
-- 208-211), and its state holds. SRB2's own flight never runs.
local function flee(mo)
    local f = mo.x32flee
    if f.stopped then return true end
    if mo.momx or mo.momy then
        P_MoveOrigin(mo,mo.x+((2*mo.momx) & ~7),mo.y+((2*mo.momy) & ~7),mo.z)
        if not mo.valid then return true end
    end
    if mo.z != mo.floorz or mo.momz then
        mo.z = $+mo.momz
        if not mo.valid then return true end
        if mo.z <= mo.floorz then
            mo.z = mo.floorz
            if mo.momz < 0 then mo.momz = 0 end
        end
        if mo.z+mo.height > mo.ceilingz then
            mo.z = mo.ceilingz-mo.height
            if mo.momz > 0 then mo.momz = 0 end
        end
    end
    local t = mo.target
    if f.wait then
        f.wait = $-1
        if not f.wait then
            if t and t.valid then
                local d = P_AproxDistance(mo.x-t.x,mo.y-t.y)
                mo.momz = FixedMul(cartDiv(t.z-mo.z,d),F>>8)
                mo.angle = R_PointToAngle2(mo.x,mo.y,t.x,t.y)
            else
                mo.momz = 8*F
            end
        end
    elseif t and t.valid then
        P_InstaThrust(mo,mo.angle,12*F)
        if P_AproxDistance(mo.x-t.x,mo.y-t.y) < 32*F then
            mo.flags2 = $ & ~MF2_BOSSFLEE
            mo.momx, mo.momy, mo.momz = 0,0,0
            mo.tics, f.stopped = -1,true
            return true
        end
    end
    if mo.tics > 0 then
        mo.tics = $-1
        if not mo.tics then mo.state = states[mo.state].nextstate end
    end
    return true
end

local function enemy(kind, sprite, think, delay, speed, frames, period)
    freeslot("SPR_"..sprite)
    local art = _G["SPR_"..sprite]
    local boss = kind == MT_EGGMOBILE or kind == MT_EGGMOBILE2
    local contact = boss or kind == MT_EGGSHIELD or kind == MT_FACESTABBER
        or kind == MT_SPRINGSHELL or kind == MT_TURRET
    addHook("MobjThinker",function(mo)
        if not campaign() then return end
        if contact then pending[#pending+1] = mo end
        if not boss and not mo.x32 and mo.health > 0 then mo.sprite,mo.frame = art,0 end
        if pause() then return true end
        if kind != MT_EGGSHIELD or mo.state == S_EGGSHIELDBREAK then x32step(mo) end
        mo.x32thought = leveltime
        if kind == MT_EGGMOBILE then
            -- P_Boss1Thinker ends the dash on its last tick before any
            -- afterimage, but after the cartridge has moved it (p_base.c
            -- 625-646, 1029-1046). SRB2 would end it before the move.
            -- A blocked dash stops dead but keeps MF2_SKULLFLY, and its
            -- afterimages, until then (p_base.c:440-466). SRB2 clears it.
            local last = mo.state == S_EGGMOBILE_PAIN2 and mo.tics == 1
            local dash = mo.x32skull and mo.state == S_EGGMOBILE_PAIN2
            mo.x32dash = dash and not last
            if last then mo.x32skull = nil end
            if dash and last and (mo.flags2 & MF2_SKULLFLY) and (mo.momx or mo.momy)
            and not P_TryMove(mo,mo.x+mo.momx,mo.y+mo.momy,true) and mo.valid then
                mo.momx, mo.momy = 0,0
            end
            if not mo.valid then return true end
        end
        if kind == MT_EGGSHIELD and mo.state == S_EGGSHIELDBREAK then
            -- A shattered shield keeps its hit point (player.lua). SRB2
            -- kills one other characters shatter, with the same 3 and 4
            -- units of momentum. Clear its PC height exemption and move it.
            mo.flags = $ & ~MF_NOCLIPHEIGHT
            cartThink(mo,SHIELD)
            return true
        end
        if mo.health <= 0 then
            -- All six BOM1 frames last two 32X tics.
            if mo.sprite == SPR_BOM1 then mo.tics = min($,2) end
            if boss and mo.x32flee then return flee(mo) end
            return
        end
        if not mo.x32 then
            mo.x32 = {age=0, frame=0, step=0, hp=mo.health, cooldown=delay,
                wait=delay and P_RandomRange(1,delay) or 0,
                frames=frames, speed=speed, period=period}
            if kind == MT_DETON then mo.flags = $ & ~MF_SHOOTABLE end
            -- Every cartridge mobj starts with reactiontime 0 (p_mobj.c:331),
            -- an unsigned char (doomdef.h:320). A_HoodThink's first
            -- decrement makes it 255, so the first shot comes on the 256th
            -- think unless A_HoodFall has set 30 (p_enemy.c:1855-1881).
            if kind == MT_ROBOHOOD then mo.x32.cooldown = 256 end
            -- p_enemy.c:2237-2249: a map turret's first A_TurretFire finds 0.
            if kind == MT_TURRET then mo.x32.react = 0 end
            -- SRB2's buzzes slide along walls (MF_SLIDEME). A blocked
            -- cartridge mover stops dead (p_base.c:440-466).
            if kind == MT_GOLDBUZZ or kind == MT_REDBUZZ then mo.flags = $ & ~MF_SLIDEME end
        end
        local s = mo.x32
        s.age = $+1
        s.wait = max(0,$-1)
        if not boss then mo.tics = -1 end
        local skip
        if think then skip = think(mo,s) end
        if mo.valid and not boss then mo.sprite, mo.frame = art,s.frame end
        return skip
    end,kind)
end

enemy(MT_BLUECRAWLA, "XOSS", walk,15,2,3,4)
enemy(MT_REDCRAWLA, "XPOS", walk,15,4,3,1)
enemy(MT_GFZFISH, "XISH", fish,2)
enemy(MT_GOLDBUZZ, "XUZZ", buzz,7,4)
enemy(MT_REDBUZZ, "XBUZ", buzz,7,8)
enemy(MT_SPRINGSHELL, "XSHL", walk,15,7,2,4)
enemy(MT_DETON, "XETN", deton,30)
enemy(MT_TURRET, "XRET", turret,90)
enemy(MT_ROBOHOOD, "XRCH", hood,30)
enemy(MT_FACESTABBER, "XBFS", stabber,1)
enemy(MT_EGGGUARD, "XPSH", guard,3)
enemy(MT_EGGSHIELD, "XSHI", function(mo)
    A_EggShield(mo)
    if mo.valid and mo.target then x32follow(mo, mo.target) end
end,0)
enemy(MT_EGGMOBILE, "XGGM", mobile,0)
enemy(MT_EGGMOBILE2, "XGGN", slimer,8)

addHook("MobjThinker",function(mo)
    if not campaign() or mo.state < S_XPLD1 or mo.state > S_XPLD6 then return end
    mo.tics = min($,2)
    if pause() then return true end
end,MT_EXPLODE)

-- Related projectiles also move at the cartridge rate.
for _,kind in ipairs({MT_ARROW,MT_TURRETLASER,MT_EGGMOBILE_FIRE}) do
    addHook("MobjThinker",function(mo)
        if not campaign() then return end
        if mo.type == MT_ARROW or mo.type == MT_TURRETLASER then pending[#pending+1] = mo end
        if pause() then return true end
        x32step(mo)
    end,kind)
end

-- Line flag 512 makes a front middle texture solid only in the
-- cartridge's P_TryMove (p_move.c:244-291): players, enemy steps and the
-- missile spawn check. P_XYMovement moves every other object by its
-- momentum and ignores it (p_base.c:201-241), so shots, Buzz Bombers,
-- spilled rings and Flickies pass Greenflower's fences and Techno Hill
-- 2's glass. SRB2's ML_MIDSOLID stops every move. Let these objects
-- through when they fit between the two floors and ceilings, where the
-- texture is all the line would change.
local function solidMiddle(mo, line)
    if walking == mo or not (line.flags & ML_MIDSOLID) or line.flags & ML_IMPASSIBLE
    or not line.backsector or line.frontside.midtexture == 0 or not campaign() then return end
    if line.flags & ML_BLOCKMONSTERS and mo.flags & (MF_ENEMY|MF_BOSS)
    and not (mo.flags & MF_MISSILE) then return end
    local f, b = line.frontsector, line.backsector
    if mo.z >= max(f.floorheight,b.floorheight)
    and mo.z+mo.height <= min(f.ceilingheight,b.ceilingheight) then return false end
end
for _,kind in ipairs({MT_GOLDBUZZ,MT_REDBUZZ,MT_DETON,MT_ROBOHOOD,MT_EGGMOBILE,
    MT_EGGMOBILE2,MT_EGGSHIELD,MT_EGGMOBILE_FIRE,MT_GOOP,MT_FLINGRING,MT_GFZDEBRIS,
    MT_FLICKY_01,MT_FLICKY_02,MT_FLICKY_03,MT_FLICKY_12}) do
    addHook("MobjLineCollide",solidMiddle,kind)
end

-- A blocking line stops every move on the cartridge, a missile's too
-- (p_base.c:211-212, p_move.c:208-209), so a turret laser or an arrow
-- explodes at a two-sided wall such as Techno Hill 2's glass. SRB2 lets
-- missiles cross ML_IMPASSIBLE (its p_map.c:1983-1991).
for _,kind in ipairs({MT_TURRETLASER,MT_ARROW}) do
    addHook("MobjLineCollide",function(mo,line)
        if line.backsector and line.flags & ML_IMPASSIBLE and campaign() then return true end
        return solidMiddle(mo,line)
    end,kind)
end
