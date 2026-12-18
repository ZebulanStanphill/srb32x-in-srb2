-- Run X1, X5 and X7 with +wait 170, 265 and 540. Track one placed instance
-- of each actor from target acquisition through its last frame, and
-- measure its frames and steps per cartridge tick. SRB2 runs the 30 Hz
-- cartridge on six of every seven tics, so the tick is leveltime*30/TICRATE
-- and no game position or frame may change on the skipped tic. Expected
-- values come from SRB32X v0.2a info.c (state tics), p_enemy.c and
-- p_base.c. smooth.lua draws each actor on the line between its game
-- positions before and after its latest step, where the cartridge path
-- was one SRB2 tic earlier, and exactly at its game position on the
-- skipped tic, so a moving actor is drawn moving on every tic.
local F = FRACUNIT
-- p_enemy.c:95 P_Move steps diagonals by 47000/65536 of a unit per axis.
local DIAG = 47000
local function cart(t) return t*30/TICRATE end
-- The first cartridge tick that runs after leveltime t.
local function nextTick(t)
    repeat t = $+1 until cart(t) != cart(t-1)
    return cart(t)
end
local plans = {
    -- S_POSS_RUN1-3: 4 tics each, speed 2. S_SPOS_RUN1-3: 1 tic, speed 4.
    MAPX1 = {finish=145,
        [MT_BLUECRAWLA]={sprite=SPR_XOSS,frames=3,period=4,walk=2,near=MT_REDCRAWLA},
        [MT_REDCRAWLA]={sprite=SPR_XPOS,frames=3,period=1,walk=4},
        [MT_GFZFISH]={sprite=SPR_XISH,frames=2,fish=true}},
    -- S_BUZZFLY1-2 and S_RBUZZFLY1-2: 2 tics, speed 4 and 8.
    -- S_SSHELL_RUN1-2: 4 tics, speed 7.
    MAPX5 = {finish=250,
        [MT_GOLDBUZZ]={sprite=SPR_XUZZ,frames=2,period=2,fly=4,near=MT_TURRET},
        [MT_REDBUZZ]={sprite=SPR_XBUZ,frames=2,period=2,fly=8,near=MT_TURRET},
        [MT_SPRINGSHELL]={sprite=SPR_XSHL,frames=2,period=4,walk=7,near=MT_TURRET},
        [MT_TURRET]={sprite=SPR_XRET,frames=1}},
    MAPX7 = {finish=520,
        [MT_EGGGUARD]={sprite=SPR_XPSH,frames=10,guard=true},
        [MT_FACESTABBER]={sprite=SPR_XBFS,frames=3,stab=true},
        [MT_ROBOHOOD]={sprite=SPR_XRCH,frames=3,hood=true}}
}
local plan,actors,shield,shots,bursts,arrow
local function check(ok,msg)
    if not ok then print("32X FAIL "..G_BuildMapName(gamemap).." "..leveltime.." "..msg) end
end
addHook("MapChange",function() plan = nil end)
local spark
addHook("MobjThinker",function(mo)
    if mo.sprite == SPR_XFRT then spark = true end
end,MT_THOK)
addHook("MapLoad",function()
    spark = false
    plan = plans[G_BuildMapName(gamemap)]
    actors,shield,shots,bursts,arrow = {},nil,{},0,nil
    if not plan then return end
    for mo in mobjs.iterate() do
        if plan[mo.type] and not actors[mo.type] then
            actors[mo.type] = {mo=mo,seen={},blast={},moves=0,
                home={x=mo.x,y=mo.y,z=mo.z,angle=mo.angle}}
        end
    end
    -- Chasers drop targets beyond 4096 units. Pick the instances nearest
    -- the actor the player will stand by.
    for kind,def in pairs(plan) do
        local base = kind != "finish" and def.near and actors[def.near]
        if not base then continue end
        local best
        for mo in mobjs.iterate() do
            if mo.type == kind and (not best or R_PointToDist2(mo.x,mo.y,base.mo.x,base.mo.y)
            < R_PointToDist2(best.x,best.y,base.mo.x,base.mo.y)) then best = mo end
        end
        actors[kind].mo = best
    end
    for kind in pairs(plan) do
        if kind != "finish" then check(actors[kind],"missing actor "..kind) end
    end
end)
-- Include delayed releases such as the Facestabber explosion.
for _,kind in ipairs({MT_FLICKY_01,MT_FLICKY_02,MT_FLICKY_03,MT_FLICKY_12}) do
    addHook("MobjSpawn",function(mo)
        if not plan then return end
        for _,r in pairs(actors) do
            local bot = r.mo
            if bot.valid and bot.x == mo.x and bot.y == mo.y and not bot.health then
                check(not r.animal and mo.z == bot.z+bot.height/2,"Flicky origin")
                r.animal = mo
                break
            end
        end
    end,kind)
end
-- The shooter sets target after spawning the arrow. Other archers can
-- still be firing when the selected one's arrow has already landed.
addHook("MobjSpawn",function(mo)
    local r = plan == plans.MAPX7 and actors[MT_ROBOHOOD]
    if r and r.mo.valid and not r.shot and mo.x == r.mo.x and mo.y == r.mo.y then
        r.shot = cart(leveltime)
    end
end,MT_ARROW)
addHook("MobjThinker",function(mo)
    if plan == plans.MAPX7 and not arrow and mo.target == actors[MT_ROBOHOOD].mo then
        arrow = mo
    end
end,MT_ARROW)
addHook("MobjSpawn",function()
    if plan == plans.MAPX5 then shots[#shots+1] = cart(leveltime) end
end,MT_TURRETLASER)
addHook("MobjSpawn",function()
    if plan == plans.MAPX5 and leveltime >= 230 then bursts = $+1 end
end,MT_EXPLODE)

addHook("ThinkFrame",function()
    if not plan or not consoleplayer or not consoleplayer.mo then return end
    local p,t = consoleplayer.mo,leveltime
    if t == 4 then p.flags = $|MF_NOCLIPTHING end
    for kind,r in pairs(actors) do
        local mo = r.mo
        if not mo.valid or mo.health <= 0 or t < 5 then continue end
        -- Keep the target assigned while the player is out of sight.
        if kind != MT_FACESTABBER or not (mo.flags & MF_NOTHINK) then mo.target = r.lure or p end
        if t == 6 and kind == MT_BLUECRAWLA then
            P_SetOrigin(p,mo.x,mo.y,mo.z)
        end
        if kind == MT_TURRET then
            if t == 6 then
                P_SetOrigin(p,mo.x+128*F,mo.y,mo.z)
                P_SetOrigin(p,p.x,p.y,p.floorz)
            end
            if t == 230 then P_KillMobj(mo) end
        elseif kind == MT_EGGGUARD and t == 55 then
            shield = mo.tracer
            P_KillMobj(shield,p,p)
            r.broke = nextTick(t)
            -- The player is with the archer, beyond the 4096 units at which
            -- a chaser gives up. Give the angry guard a target ahead.
            r.lure = P_SpawnMobjFromMobj(mo,300*cos(mo.angle),300*sin(mo.angle),0,MT_THOK)
            r.lure.flags = $|MF_NOTHINK
        elseif kind == MT_EGGGUARD and t == 115 then
            P_KillMobj(mo,p,p)
        elseif kind == MT_FACESTABBER then
            -- Hold it until the archer is done. Let it chase from 256 units
            -- in front, then stand within 64 units: p_enemy.c A_Chase revs
            -- at the next movecount of zero, as min(200, distance-64) < 0.
            -- Hit the second rev after 5 back steps, on a skipped tic, and
            -- let it resume. Then bring it home, where the way east is
            -- clear, and lure the third charge 1500 units ahead to its
            -- top speed of 26.
            local hood = actors[MT_ROBOHOOD]
            local function front(dist)
                P_SetOrigin(p,mo.x+FixedMul(dist*F,cos(mo.angle)),mo.y+FixedMul(dist*F,sin(mo.angle)),mo.z)
            end
            if t == 5 then mo.flags = $|MF_NOTHINK end
            if mo.flags & MF_NOTHINK and hood and hood.died and t == hood.died+5 then
                mo.flags = $ & ~MF_NOTHINK
                front(256)
            elseif r.seen[1] and not r.close then
                r.close = true
                front(48)
            end
            if r.revs == 1 and r.phase == "rev" and r.back >= 5 and not r.hurt
            and cart(t) == cart(t-1) then
                P_DamageMobj(mo,p,p,1)
                r.hurt,r.poked,r.cut = nextTick(t),true,r.back
            elseif r.homed and t == r.homed+2 then
                mo.flags = $ & ~MF_NOTHINK
            elseif r.revs == 3 and not r.lure then
                r.lure = P_SpawnMobjFromMobj(mo,1500*cos(mo.angle),1500*sin(mo.angle),0,MT_THOK)
                r.lure.flags = $|MF_NOTHINK
            elseif r.revs == 3 and r.phase == "done" then
                P_KillMobj(mo,p,p)
            end
        elseif kind == MT_ROBOHOOD then
            -- Stand on it until it hops away, then wait out its randomized
            -- wake-up, cooldown and windup from 512 units. Its mirrored
            -- retreat heading hops it 12 units a tick toward a player due
            -- east, so move only once it has landed.
            if t == 10 then
                P_SetOrigin(p,mo.x,mo.y,mo.z)
            elseif r.landed and not r.away then
                r.away = true
                P_SetOrigin(p,mo.x+512*F,mo.y,mo.z)
            elseif r.rest or t == 250 then
                check(arrow,"archer never fired")
                P_KillMobj(mo,p,p)
                r.died = t
            end
        elseif t == 115 then
            P_KillMobj(mo,p,p)
        end
    end
end)

-- Bring the Facestabber home once its second charge is over, before it
-- thinks again, and hold it for two tics.
addHook("PreThinkFrame",function()
    local r = plan == plans.MAPX7 and actors[MT_FACESTABBER]
    local mo,p = r and r.mo,consoleplayer and consoleplayer.mo
    if not (mo and mo.valid and mo.health > 0 and p) then return end
    if r.revs == 2 and r.phase == "done" and not r.homed then
        r.homed,r.poked = leveltime,true
        mo.flags = $|MF_NOTHINK
        P_SetOrigin(mo,r.home.x,r.home.y,r.home.z)
        mo.angle = r.home.angle
        P_SetOrigin(p,mo.x+48*cos(mo.angle),mo.y+48*sin(mo.angle),mo.z)
    end
end)

-- The game position. smooth.lua keeps it in x32shown while it draws the
-- actor elsewhere.
local function snap(mo)
    local g = mo.x32shown or {mo.x,mo.y,mo.z}
    return {x=g[1],y=g[2],z=g[3],frame=mo.frame & FF_FRAMEMASK,angle=mo.angle,
        sprite=mo.sprite,fret=mo.flags2 & MF2_FRET,drawn={mo.x,mo.y,mo.z}}
end

-- Where smooth.lua must draw an actor that moved from old to now in the
-- tic whose thinkers saw leveltime t: 35-q 35ths of the step back, with
-- q = 30*(t-1)%35, or at its game position on a skipped tic.
local function drawnAt(mo,now,old,ran,t)
    local dx,dy,dz = now.x-old.x,now.y-old.y,now.z-old.z
    local back = ran and TICRATE-30*(t-1)%TICRATE or 0
    if max(abs(dx),abs(dy),abs(dz)) > 256*F then back = 0 end
    local d = now.drawn
    return d[1] == now.x-dx*back/TICRATE and d[2] == now.y-dy*back/TICRATE
        and (d[3] == now.z-dz*back/TICRATE or d[3] == mo.floorz)
end

-- One P_Move step: nothing, or speed units along an axis or a diagonal.
local function walkStep(dx,dy,speed)
    dx,dy = abs(dx),abs(dy)
    local s,d,e = speed*F,speed*DIAG,2
    if dx <= e and dy <= e then return true,false end
    return (abs(dx-s) <= e and dy <= e) or (dx <= e and abs(dy-s) <= e)
        or (abs(dx-d) <= e and abs(dy-d) <= e), true
end

local function units(d) return (d+F/2)/F end

local measure,player = {}
function measure.walk(kind,r,def,now,old,tick,dx,dy)
    if now.frame == old.frame then
        check(not dx and not dy,"moved between steps "..kind)
        return
    end
    if r.step then check(tick-r.step == def.period,"frame period "..kind.." "..(tick-r.step)) end
    r.step = tick
    check(now.frame == (old.frame+1)%def.frames,"frame order "..kind)
    local ok,moved = walkStep(dx,dy,def.walk)
    check(ok,"walk step "..kind.." "..dx.." "..dy)
    if moved then r.moves = $+1 end
end

-- A_BuzzFly aims straight at the target at the actor's speed, using the
-- cartridge's two-step approximate distance. P_XYMovement then moves
-- non-players twice their horizontal momentum every tick.
function measure.fly(kind,r,def,now,old,tick,dx,dy)
    if now.frame != old.frame then
        if r.step then check(tick-r.step == def.period,"frame period "..kind.." "..(tick-r.step)) end
        r.step = tick
        -- The target moves later in the tic. Only aim at a standing player.
        local t = consoleplayer.mo
        r.mom = nil
        if not player or player.x != t.x or player.y != t.y or player.z != t.z then return end
        local tx,ty,tz = t.x-old.x,t.y-old.y,t.z-old.z
        local d = max(F,P_AproxDistance(P_AproxDistance(tx,ty),tz))
        local speed = def.fly*F
        r.mom = {FixedMul(FixedDiv(tx,d),speed),FixedMul(FixedDiv(ty,d),speed)}
    end
    if r.mom then
        -- Walls can only shorten a step. Require plenty of free ones.
        local ex,ey = 2*r.mom[1],2*r.mom[2]
        if abs(dx-ex) <= F/64 and abs(dy-ey) <= F/64 then
            r.moves,r.flew = $+1,leveltime
        else
            check(R_PointToDist2(0,0,dx,dy) < R_PointToDist2(0,0,ex,ey),
                "flight step "..kind.." "..dx.." "..dy.." expected "..ex.." "..ey)
        end
    end
end

-- A_FishJump launches at angle/4 units (16 for angle 0), scaled by 30/35.
function measure.fish(kind,r,def,now,old,tick,dx,dy,dz)
    if r.dz != nil and dz > r.dz+F then
        local degrees = AngleFixed(r.mo.angle)/F
        local launch = FixedMul(degrees and degrees*F/4 or 16*F,56173)
        check(dz <= launch and dz >= launch-F,"fish launch "..dz.." expected "..launch)
        check(now.frame == 1,"fish launch frame")
        r.moves = $+1
    end
    r.dz = dz
end

-- S_EGGGUARD_WALK1-4 (frames 1-4, 3 tics, A_GuardChase steps up to speed 7),
-- S_EGGGUARD_MAD1 (frame 5, TICRATE tics) and S_EGGGUARD_RUN1-4 (frames 6-9,
-- 1 tic, P_Move at speed 7). An ambush guard doubles both speeds.
function measure.guard(kind,r,def,now,old,tick,dx,dy)
    local mo = r.mo
    local mul = mo.spawnpoint and mo.spawnpoint.options & MTF_AMBUSH and 2 or 1
    r.mul = mul
    local f,pf = now.frame,old.frame
    if f == pf then
        check(not dx and not dy,"guard moved between steps")
        return
    end
    if f >= 1 and f <= 4 then
        if pf >= 1 and pf <= 4 and r.step then
            check(f == pf%4+1,"guard walk order")
            check(tick-r.step == 3,"guard walk period "..(tick-r.step))
        end
        local d = R_PointToDist2(0,0,dx,dy)
        local u = units(d)
        check(abs(d-u*F) <= F/64 and u <= 7*mul and u%mul == 0,"guard walk speed "..d)
        r.top = max(r.top or 0,u)
        if u then r.moves = $+1 end
    elseif f == 5 then
        check(r.broke and tick == r.broke,"guard anger delay")
        r.mad = tick
    else
        if pf == 5 then
            check(r.mad and tick-r.mad == 30,"guard anger time "..(tick-(r.mad or 0)))
        elseif r.step then
            check(f == (pf-5)%4+6,"guard run order")
            check(tick-r.step == 1,"guard run period")
        end
        local ok,moved = walkStep(dx,dy,7*mul)
        check(ok,"guard run step "..dx.." "..dy)
        if moved then r.moves,r.runs = $+1,(r.runs or 0)+1 end
    end
    r.step = tick
end

-- A_FaceStabRev (p_enemy.c:1901-1932) finds reactiontime 0, which every
-- mobj spawns with (p_mobj.c:331) and A_FaceStabMiss leaves (2023): it
-- sets 20 and plays the rev sound without moving. It then counts down,
-- stepping back 2 units per tick, 19 steps. Pain keeps the count, so a
-- rev resumes silently, stepping back at once. One A_FaceTarget tick
-- follows, then A_FaceStabHurl steps 4, 5, 6... up to 26 units (1969-1972).
-- Once the target leaves the cone, A_FaceStabMiss keeps the speed for 3
-- ticks counting the last hurl, then loses 2 every 3 ticks until it stops.
function measure.stab(kind,r,def,now,old,tick,dx,dy)
    local d = R_PointToDist2(0,0,dx,dy)
    local fwd = FixedMul(dx,cos(now.angle))+FixedMul(dy,sin(now.angle))
    local u = units(d)
    local back = abs(d-2*F) <= F/64 and fwd < 0
    local phase = r.phase
    if r.hurt and tick >= r.hurt and not r.healed then
        -- S_FACESTABBER_PAIN holds frame A for TICRATE. Its countdown
        -- starts the tick of the hit, so A_FaceStabUnPain clears the flash
        -- as S_FACESTABBER_PAIN2 begins on the 29th tick after it.
        if tick == r.hurt then check(now.fret,"Facestabber pain flash") end
        if now.fret then
            check(not dx and not dy and now.frame == 0,"Facestabber moved in pain")
            return
        end
        check(tick-r.hurt == 29,"Facestabber pain time "..(tick-r.hurt))
        check(r.mo.health == 1,"Facestabber health")
        r.healed,r.phase,phase = leveltime,nil,nil
    end
    local rang = S_SoundPlaying(r.mo,sfx_x32c5)
    if not phase or phase == "done" then
        if back then
            r.phase,r.back = "rev",1
            check(now.frame == 0,"rev frame")
            if r.cut and r.healed then
                r.resumed,r.cut = r.cut,nil
                check(not rang,"resumed rev sound")
            else
                check(r.still == tick-1 and r.rang,"rev start "..((r.still or 0)-tick)
                    .." ticks ago, sound "..tostring(r.rang))
            end
        elseif now.frame != old.frame then
            check(walkStep(dx,dy,3),"Facestabber chase step "..dx.." "..dy)
        else
            check(not dx and not dy,"Facestabber moved between steps")
        end
        if not dx and not dy and now.frame == 0 then r.still,r.rang = tick,rang end
    elseif phase == "rev" then
        check(now.frame == 0,"rev frame")
        if back then
            r.back = $+1
        else
            check(not dx and not dy,"rev interrupted "..d)
            local want = 19-(r.resumed or 0)
            check(r.back == want,"rev back steps "..r.back.." expected "..want)
            r.phase,r.revs,r.resumed = "aim",($ or 0)+1,nil
        end
    elseif phase == "aim" then
        check(abs(d-4*F) <= F/64 and fwd > 0,"first charge step "..d)
        check(now.frame == 2,"charge frame")
        r.phase,r.speed,r.run = "charge",4,1
    elseif phase == "charge" or phase == "brake" then
        if d then
            check(abs(d-u*F) <= F/64 and fwd > 0,"charge heading")
            check(now.frame == 2,"charge frame")
        end
        r.top = max(r.top or 0,u)
        if not d then
            r.phase = "done"
            r.moves = $+1
        elseif phase == "charge" and u == r.speed+1 and u <= 26 then
            r.speed,r.run = u,1
        elseif phase == "charge" and u == 26 and r.speed == 26 then
            -- Hurl caps at 26, so the last hurl and the first misses merge.
            r.run = $+1
        elseif phase == "charge" and u == 24 and r.speed == 26 and r.run >= 3 then
            r.phase,r.speed,r.run = "brake",24,1
        elseif phase == "charge" and u == r.speed then
            r.phase,r.run = "brake",2
        elseif phase == "brake" and u == r.speed and r.run < 3 then
            r.run = $+1
        elseif phase == "brake" and u == r.speed-2 and r.run == 3 then
            r.speed,r.run = u,1
        else
            check(false,"charge step "..u.." after "..r.speed.." "..phase)
        end
    end
    -- p_base.c:790-806: the jet follows 36 units behind, 72 up during the
    -- hurl and 36 otherwise. It shows from the rev to the hurl only.
    local jet = r.mo.x32 and r.mo.x32.jet
    phase = r.phase
    if phase == "rev" or phase == "aim" or phase == "charge" then
        local a,h = r.mo.angle,phase == "charge" and 72 or 36
        check(jet and jet.valid and not (jet.flags2 & MF2_DONTDRAW),"Facestabber jet hidden in "..phase)
        check(jet and jet.valid and jet.x == r.mo.x-36*cos(a) and jet.y == r.mo.y-36*sin(a)
            and jet.z == r.mo.z+h*F,"Facestabber jet away from its owner in "..phase)
        r.jets = ($ or 0)+1
    elseif phase == "brake" or (dx or dy) then
        check(not (jet and jet.valid) or jet.flags2 & MF2_DONTDRAW,"Facestabber jet shown in "..tostring(phase))
    end
end

-- A_HoodThink retreats with P_SetObjectMomZ 6 and P_InstaThrust 6, so
-- P_XYMovement moves it 12 units per tick. S_ROBOHOOD_FIRE1 holds frame C
-- for TICRATE before A_HoodFire, then S_ROBOHOOD_FIRE2 for 20 more.
function measure.hood(kind,r,def,now,old,tick,dx,dy,dz)
    if now.frame == 1 and old.frame != 1 and not r.jumped then
        r.jumped = true
        check(abs(R_PointToDist2(0,0,dx,dy)-12*F) <= F/64,"archer retreat speed "..R_PointToDist2(0,0,dx,dy))
        check(dz <= 6*F and dz >= 11*F/2,"archer retreat hop "..dz)
        r.moves = $+1
    elseif now.frame == 0 and old.frame == 1 then
        r.landed = true
    elseif now.frame == 2 and old.frame != 2 and not r.windup then
        r.windup = tick
    elseif now.frame == 0 and old.frame == 2 and r.windup and not r.rest then
        r.rest = tick
        check(r.shot and r.shot-r.windup == 30,"archer windup "..((r.shot or 0)-r.windup))
        check(r.shot and tick-r.shot == 20,"archer recovery "..(tick-(r.shot or 0)))
    end
end

addHook("PostThinkFrame",function()
    if not plan or leveltime < 3 then return end
    -- The thinkers that just ran saw leveltime-1.
    local ran = cart(leveltime-1) != cart(leveltime-2)
    local tick = cart(leveltime-1)
    if arrow and arrow.valid then
        check(arrow.state == S_ARROW and arrow.frame & FF_FRAMEMASK == 0,"arrow frames")
    end
    if shield and shield.valid then
        check(shield.sprite == SPR_XSHI and not (shield.flags2 & MF2_DONTDRAW),"broken shield art")
    end
    for kind,r in pairs(actors) do
        local mo,def = r.mo,plan[kind]
        if mo.valid then
            local f = mo.frame & FF_FRAMEMASK
            if mo.health > 0 then
                check(mo.sprite == def.sprite and f < def.frames,"live art "..kind)
                r.seen[f] = true
                local now,old = snap(mo),r.last
                local poked = r.poked
                if old and not poked and not drawnAt(mo,now,old,ran,leveltime-1) then
                    check(false,"drawn off the line between its cartridge positions "..kind)
                end
                -- The tic after a full flight step, the skipped one included,
                -- must draw the flier further along.
                if old and not poked and r.flew == leveltime-1 then
                    local d = R_PointToDist2(old.drawn[1],old.drawn[2],now.drawn[1],now.drawn[2])
                    check(d >= F,"drawn flight stopped "..kind.." "..d)
                end
                if poked then
                    -- The test changed it after this tic's thinkers.
                    r.poked = nil
                elseif old and not ran then
                    check(now.x == old.x and now.y == old.y and now.z == old.z
                        and now.frame == old.frame and now.angle == old.angle,
                        "changed on a skipped tic "..kind)
                elseif old and leveltime >= (def.walk and 30 or 8) then
                    local dx,dy,dz = now.x-old.x,now.y-old.y,now.z-old.z
                    local how = def.walk and "walk" or def.fly and "fly" or def.fish and "fish"
                        or def.guard and "guard" or def.stab and "stab" or def.hood and "hood"
                    if how then measure[how](kind,r,def,now,old,tick,dx,dy,dz) end
                end
                r.last = now
            elseif x32level.sprite(mo) == SPR_BOM1 then
                r.blast[f] = true
            else
                check(kind == MT_FACESTABBER and (mo.sprite == SPR_XBFS or mo.sprite == SPR_NULL),
                    "death art "..kind)
            end
        end
        if leveltime == plan.finish then
            if kind != MT_TURRET then
                local animal = r.animal
                check(animal and animal.valid and animal.target == consoleplayer.mo
                    and not (animal.flags2 & MF2_DONTDRAW),"missing Flicky "..kind)
                check(r.moves >= (def.fly and 8 or 1),"too few measured steps "..kind.." "..r.moves)
            end
            for f=0,def.frames-1 do check(r.seen[f],"missing pose "..kind.."/"..f) end
            for f=0,5 do check(r.blast[f],"missing explosion "..kind.."/"..f) end
            if def.guard then
                check(r.top == 7*(r.mul or 1),"guard walking speed "..(r.top or 0))
                check((r.runs or 0) >= 8,"guard run steps "..(r.runs or 0))
            end
            if def.stab then
                check(r.revs == 3 and r.healed and r.homed,"Facestabber cycle incomplete")
                check(r.top == 26,"Facestabber top speed "..(r.top or 0)..", expected 26")
                check((r.jets or 0) >= 60,"Facestabber jet seen on "..(r.jets or 0).." ticks")
            end
            if def.hood then check(r.jumped and r.rest,"archer cycle incomplete") end
        end
    end
    local mo = consoleplayer and consoleplayer.mo
    player = mo and {x=mo.x,y=mo.y,z=mo.z}
    if leveltime != plan.finish then return end
    if plan == plans.MAPX5 then
        -- A map turret's first A_TurretFire finds reactiontime 0 and sets
        -- 15 itself, so its first burst fires 15 shots, 8 ticks apart,
        -- before the 90-tic S_TURRET (p_enemy.c:2237-2249). foes.lua checks
        -- the later bursts. S_TURRET's first countdown is random
        -- (p_mobj.c:728): a burst can start before Sonic arrives at tic 6
        -- or end after the turret is destroyed at tic 230.
        local cut = shots[1] and (shots[1] <= cart(6)+8 or shots[1]+14*8 > cart(230))
        check(#shots == 15 or cut and #shots > 0 and #shots < 15,"turret shot count "..#shots)
        for i=2,#shots do check(shots[i]-shots[i-1] == 8,"turret shot spacing") end
        check(bursts == 8,"turret burst count "..bursts)
    elseif plan == plans.MAPX7 then
        check(arrow and not arrow.valid,"arrow impact")
        check(spark,"Facestabber death sparks")
    end
    print("32X cycles "..G_BuildMapName(gamemap))
end)
