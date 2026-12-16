-- SRB32X v0.2a, info.c / p_enemy.c / p_base.c. Keep the engine's map
-- thing IDs, player contacts, world collision, scoring and level exits.
-- Only the converted campaign uses these thinkers and sprite slots.
local F = FRACUNIT
freeslot("sfx_s3kc5","sfx_x324a","sfx_x32b6")
local function campaign()
    return gamestate == GS_LEVEL and gamemap >= spstage_start and gamemap < spstage_start+7
end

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

local function look(mo, limit, around)
    for p in players.iterate do
        local t = p.mo
        if p.spectator or not live(t) then continue end
        local d = distance(mo,t)
        if limit and (d > limit or abs(t.z-mo.z) > limit) then continue end
        if not around and d > 70*F and cos(facing(mo,t)-mo.angle) < 0 then continue end
        if P_CheckSight(mo,t) then
            mo.target = t
            return true
        end
    end
end

-- p_enemy.c:95 P_Move steps diagonals by 47000/65536 of a unit per axis
-- for each point of speed. SRB2's table uses 46341.
local diagonals = {[1]={1,1},[3]={-1,1},[5]={-1,-1},[7]={1,-1}}
local function step(mo, speed)
    local d = diagonals[mo.movedir]
    if not d or not mo.health then return P_Move(mo,speed) end
    if P_TryMove(mo,mo.x+d[1]*speed*47000,mo.y+d[2]*speed*47000,false) then
        mo.flags2 = $ & ~MF2_INFLOAT
        return true
    end
    -- Let a blocked floater rise or sink as P_Move does.
    return mo.valid and mo.flags & MF_FLOAT != 0 and P_Move(mo,speed)
end

-- SRB2's P_NewChaseDir takes a first step at the PC enemy's speed.
-- Use the cartridge's speed on direction changes as well as straight runs.
local function turn(mo, speed)
    local target = mo.target
    if distance(mo,target) > 4096*F then mo.target = nil return end
    local old = mo.movedir
    local back = old < 8 and (old+4)%8 or 8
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

local function chase(mo, speed)
    if mo.movedir < 8 then
        local delta = mo.movedir*ANGLE_45 - mo.angle
        mo.angle = $ + min(ANGLE_45,max(-ANGLE_45,delta))
    end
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

local function deton(mo, s)
    if s.wait then return end
    if not live(mo.target) then
        if not look(mo) then s.wait = 30 return end
        S_StartSound(mo, sfx_s3k86)
    end
    local d = distance(mo,mo.target)
    local dz = mo.target.z-mo.z
    local pitch = R_PointToAngle2(0,0,d,dz)
    mo.angle = facing(mo,mo.target)
    P_InstaThrust(mo,mo.angle,FixedMul(cos(pitch),15*F/2))
    double(mo)
    mo.momz = FixedMul(sin(pitch),15*F/2)
    if d < 256*F and s.age % max(1,P_AproxDistance(d,dz)/(64*F)) == 0 then
        S_StartSound(mo,sfx_deton)
    end
    if d < 16*F then
        -- A_MineExplode adds a centre blast and a second sound to the ring.
        P_RadiusAttack(mo,mo,32*F)
        local blast = P_SpawnMobjFromMobj(mo,0,0,0,MT_SONIC3KBOSSEXPLODE)
        S_StartSound(blast,sfx_s3kb4)
        S_StartSound(blast,sfx_s3k6c)
        for i=1,8 do
            P_SpawnMobjFromMobj(mo,P_RandomRange(-63,63)*F,P_RandomRange(-63,63)*F,
                P_RandomRange(-63,63)*F,MT_SONIC3KBOSSEXPLODE)
        end
        P_RemoveMobj(mo)
        return true
    end
end

local function turret(mo, s)
    if s.wait then return true end
    if not s.burst then
        s.burst, s.wait = 14, 90
        for p in players.iterate do
            if live(p.mo) and not p.spectator and distance(mo,p.mo) < 2048*F then
                S_StartSound(mo,sfx_trpowr)
                break
            end
        end
    else
        s.burst, s.wait = s.burst-1, 8
        for p in players.iterate do
            if not live(p.mo) or p.spectator or distance(mo,p.mo) >= 2048*F then continue end
            local shot = P_SpawnMobjFromMobj(mo,0,0,32*F,MT_TURRETLASER)
            shot.target = mo
            -- p_mobj.c:817 doubles the climb to match the doubled step.
            aim(shot,p.mo,10*F)
            shot.momz = $*2
            S_StartSound(mo,sfx_trfire)
            break
        end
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
        local arrow = P_SpawnMobjFromMobj(mo,0,0,32*F,MT_ARROW)
        arrow.target, arrow.angle = mo,mo.angle
        arrow.momx = FixedMul(FixedDiv(t.x-mo.x,d),16*F)
        arrow.momy = FixedMul(FixedDiv(t.y-mo.y,d),16*F)
        double(arrow)
        arrow.momz = d/64 + FixedDiv(t.z-arrow.z,d/16)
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
    mo.angle = $ + (facing(mo,t)-mo.angle)/2
    s.cooldown = max(0,$-1)
    if not s.cooldown and d < 3072*F then
        s.cooldown, s.aiming, s.frame, s.wait = 30,true,2,30
        S_StartSound(mo,sfx_x324a)
    end
end

-- The guard's shield is a separate engine object. Keep the native shield
-- contact and reflection code, including recoil via extravalue1.
local function guard(mo, s)
    if not live(mo.tracer) and not s.angry then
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

local function stabber(mo,s)
    if s.hp != mo.health then
        s.hp, s.phase, s.wait = mo.health,"hurt",30
        s.frame, s.speed = 0,0
    end
    if s.wait then return end
    if s.phase == "hurt" then
        mo.flags2 = $ & ~MF2_FRET
        s.phase = nil
    end
    if not live(mo.target) and not look(mo,1024*F,true) then
        s.frame, s.phase = 0,nil
        return
    end
    if s.phase == "rev" then
        s.rev = $-1
        if not s.rev then
            s.phase, s.speed = "charge",3
            mo.angle = facing(mo,mo.target)
            S_StartSound(mo,sfx_x32b6)
        else
            P_TryMove(mo,mo.x-2*cos(mo.angle),mo.y-2*sin(mo.angle),false)
        end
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
                s.phase, s.frame, mo.reactiontime = nil,0,0
            end
        end
    elseif not mo.movecount and P_CheckSight(mo,mo.target)
    and P_RandomByte() >= min(200,distance(mo,mo.target)/F-64) then
        s.phase, s.frame, s.rev = "rev",0,mo.reactiontime or 20
        S_StartSound(mo,sfx_s3kc5)
    else
        chase(mo,3)
        s.frame = 1-$
    end
    if (s.phase == "rev" or s.phase == "charge") and s.age%2 then
        local height = s.phase == "charge" and 72 or 36
        local jet = P_SpawnMobjFromMobj(mo,-36*cos(mo.angle),-36*sin(mo.angle),height*F,MT_THOK)
        jet.sprite,jet.frame,jet.tics = SPR_JETF,FF_FULLBRIGHT,2
    end
end

-- Contacts use the player's pre-movement position and the full
-- forward half-plane, independently of the narrower charge cone.
addHook("PlayerCanDamage",function(p,mo)
    if mo and mo.valid and mo.type == MT_FACESTABBER and mo.x32
    and mo.x32.phase == "charge" and p.mo
    and cos(R_PointToAngle2(mo.x,mo.y,p.mo.x-p.mo.momx,p.mo.y-p.mo.momy)-mo.angle) > 0 then
        return false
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

local function mobile(mo,s)
    if mo.state != S_EGGMOBILE_STND then return end
    mo.tics = -1
    if not live(mo.target) or not mo.target.player then
        if not look(mo,nil,true) then return end
    end
    if mo.z < mo.floorz+33*F then mo.z = mo.floorz+33*F end
    s.cooldown = max(0,$-1)
    if s.age <= 5 then mo.movecount = 60 end
    if not mo.movecount and not s.cooldown and distance(mo,mo.target) <= 768*F then
        if mo.health <= 3 then
            mo.state = panic
        else
            mo.state = (P_RandomByte() & 1) and S_EGGMOBILE_LATK1 or S_EGGMOBILE_RATK1
        end
        s.cooldown, mo.movecount = 60,1
    else
        chase(mo,4)
    end
end

-- Egg Slimer circles a fixed 256-unit axis at three degrees per tick.
-- At three hits left the shared pogo/landing and death states take over.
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
        s.direction, s.reverse = -1,8
    end
    s.reverse = $-1
    if not s.reverse then
        s.reverse, s.direction = max(60,P_RandomByte()),-s.direction
    end
    s.orbit = $+s.direction*FixedAngle(3*F)
    local x,y = s.cx+256*cos(s.orbit),s.cy+256*sin(s.orbit)
    mo.angle = R_PointToAngle2(mo.x,mo.y,x,y)
    P_MoveOrigin(mo,x,y,mo.z)
    if s.age % (mo.health*15/10) == 1 then
        local goo = P_SpawnMobjFromMobj(mo,0,0,mo.height+56*F,MT_GOOP)
        local speed = (P_RandomByte() & 1) and 6 or (P_RandomByte()>128 and 9 or 3)
        P_InstaThrust(goo,P_RandomByte()<<24,speed*F)
        double(goo)
        goo.momz, goo.fuse = 4*F,255
        S_StartSound(mo,sfx_gspray)
    end
    return true
end, MT_EGGMOBILE2)

-- The cartridge blinks all three exhaust sprites on alternate game tics.
addHook("MobjThinker",function(mo)
    if not campaign() or not mo.target or not mo.target.x32 then return end
    if leveltime*30/TICRATE & 1 then mo.flags2 = $|MF2_DONTDRAW
    else mo.flags2 = $ & ~MF2_DONTDRAW end
end,MT_JETFUME1)

-- Contact and damage can change states after an actor has already
-- thought. Select the final artwork once all contacts have run.
local pending = {}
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

-- p_inter.c caps an enemy chain at 1000 points. SRB2 pays 10000 from
-- the fifteenth enemy, so hold its counter at the last 1000 step.
addHook("MobjDeath",function(mo,inflictor,source)
    if campaign() and mo.flags & MF_ENEMY and source and source.valid and source.player then
        source.player.scoreadd = min($,14-mo.info.spawnhealth)
    end
end)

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
        -- and throws a ring of explosions around the impact.
        for i=0,7 do
            local a = i*ANGLE_45
            P_SpawnMobjFromMobj(mo,112*cos(a),112*sin(a),0,MT_EXPLODE)
        end
        P_SetMobjStateNF(mo,S_XPLD1)
    end
end
addHook("PostThinkFrame",function()
    for i,mo in ipairs(pending) do
        if mo.valid then contactFrame(mo) end
        pending[i] = nil
    end
end)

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
        if mo.health <= 0 then
            -- All six BOM1 frames last two 32X tics.
            if mo.sprite == SPR_BOM1 then mo.tics = min($,2) end
            -- p_base.c:611 flees at 12 units of momentum, moved twice per
            -- tick. SRB2 moves its own 12 after this hook.
            if boss and mo.flags2 & MF2_BOSSFLEE and not mo.extravalue1
            and mo.target and mo.target.valid then
                P_TryMove(mo,mo.x+12*cos(mo.angle),mo.y+12*sin(mo.angle),true)
            end
            return
        end
        if not mo.x32 then
            mo.x32 = {age=0, frame=0, step=0, hp=mo.health, cooldown=delay,
                wait=delay and P_RandomRange(1,delay) or 0,
                frames=frames, speed=speed, period=period}
            if kind == MT_DETON then mo.flags = $ & ~MF_SHOOTABLE end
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
enemy(MT_TURRET, "XRET", turret,0)
enemy(MT_ROBOHOOD, "XRCH", hood,30)
enemy(MT_FACESTABBER, "XBFS", stabber,1)
enemy(MT_EGGGUARD, "XPSH", guard,3)
enemy(MT_EGGSHIELD, "XSHI", function(mo) A_EggShield(mo) end,0)
enemy(MT_EGGMOBILE, "XGGM", mobile,45)
enemy(MT_EGGMOBILE2, "XGGN", nil,8)

addHook("MobjThinker",function(mo)
    if not campaign() or mo.state < S_XPLD1 or mo.state > S_XPLD6 then return end
    mo.tics = min($,2)
    if pause() then return true end
end,MT_EXPLODE)

-- Related projectiles also move at the cartridge rate.
for _,kind in ipairs({MT_ARROW,MT_TURRETLASER,MT_GOOP,MT_EGGMOBILE_FIRE}) do
    addHook("MobjThinker",function(mo)
        if not campaign() then return end
        if mo.type == MT_ARROW or mo.type == MT_TURRETLASER then pending[#pending+1] = mo end
        if pause() then return true end
    end,kind)
end
