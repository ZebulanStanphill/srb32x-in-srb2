-- Run MAPX1 +wait 200, MAPX5 +wait 500, MAPX5 +wait 60, MAPX7 +wait 400,
-- MAPX3 +wait 420 and MAPX6 +wait 720. Cartridge rules for enemies and
-- bosses that the cycle tests do not reach, counted in cartridge ticks
-- (leveltime*30/TICRATE). Sonic is out of reach of every contact.
local F = FRACUNIT
local function cart(t) return t*30/TICRATE end
local failures, visits, st = 0, {}, nil
local function check(ok,msg)
    if ok then return end
    failures = $+1
    print("32X FAIL "..G_BuildMapName(gamemap).." "..leveltime.." "..msg)
end
local function finish(label)
    print("32X foes "..label.." failures = "..failures)
    failures, st = 0, nil
end
-- The game position of an object smooth.lua may be drawing elsewhere.
local function at(mo)
    local g = mo.x32shown
    if g then return g[1],g[2],g[3] end
    return mo.x,mo.y,mo.z
end
local function hold(p)
    p.mo.flags = $|MF_NOCLIPTHING
    p.powers[pw_flashing] = 2
    p.mo.momx,p.mo.momy = 0,0
end

addHook("MapChange",function() st = nil end)
addHook("MapLoad",function()
    local map = G_BuildMapName(gamemap)
    visits[map] = (visits[map] or 0)+1
    st = {map=map, visit=visits[map], blasts={}, explodes={}, shots={}, powers={}, ghosts={}}
    local p = consoleplayer
    if map == "MAPX5" and st.visit == 1 then
        -- Stand by the turret from the start, before its first shot.
        for mo in mobjs.iterate() do
            if mo.type == MT_TURRET then st.turret = mo break end
        end
        local t = st.turret
        P_SetOrigin(p.mo,t.x+128*F,t.y,t.z)
        P_SetOrigin(p.mo,p.mo.x,p.mo.y,p.mo.floorz)
    elseif map == "MAPX6" then
        for point in mapthings.iterate do
            if point.type == 1700 then st.cx,st.cy = point.x*F,point.y*F end
        end
    end
end)

-- MAPX1: p_sight.c:392-398 only marks a target within 2048 units on each
-- axis. A walker in the air drops to the floor on its first step.
local function sight(p,t)
    if t == 5 then
        for mo in mobjs.iterate() do
            if mo.type != MT_BLUECRAWLA or st.mo then continue end
            for _,a in ipairs({0,ANGLE_90,ANGLE_180,ANGLE_270}) do
                local x,y = mo.x+2600*cos(a),mo.y+2600*sin(a)
                local sec = R_PointInSubsector(x,y).sector
                if sec.ceilingheight-sec.floorheight <= 64*F or abs(sec.floorheight-mo.floorz) >= 64*F then continue end
                local old = {p.mo.x,p.mo.y,p.mo.z}
                P_SetOrigin(p.mo,x,y,sec.floorheight)
                if P_CheckSight(mo,p.mo) and R_PointInSubsector(x,y).sector == sec then
                    st.mo,st.x,st.y,st.a = mo,mo.x,mo.y,a
                    mo.angle = a
                    break
                end
                P_SetOrigin(p.mo,old[1],old[2],old[3])
            end
        end
        check(st.mo,"no crawla with a clear view 2600 units away")
        -- Drop a second crawla from 256 units up, away from everything.
        local q = p.mo
        st.drop = P_SpawnMobj(q.x-160*cos(st.a or 0),q.y-160*sin(st.a or 0),q.floorz+256*F,MT_BLUECRAWLA)
        st.drop.target = q
    end
    local d = st.drop
    if d and d.valid and not st.dropped then
        local x,y,z = at(d)
        if st.dx != nil and (x != st.dx or y != st.dy) then
            st.dropped = true
            check(z == d.floorz,"walker stepped in the air "..(z-d.floorz)/F)
        end
        st.dx,st.dy = x,y
    end
    local mo = st.mo
    if not (mo and mo.valid) then return end
    if t == 150 then
        check(not mo.target and mo.x == st.x and mo.y == st.y,"crawla woke 2600 units away")
        P_SetOrigin(p.mo,mo.x+1024*cos(st.a),mo.y+1024*sin(st.a),p.mo.z)
        P_SetOrigin(p.mo,p.mo.x,p.mo.y,p.mo.floorz)
        check(P_CheckSight(mo,p.mo),"no view from 1024 units")
    elseif t == 195 then
        check(mo.target == p.mo,"crawla never woke 1024 units away")
        check(st.dropped,"dropped walker never stepped")
        finish("sight MAPX1")
    end
end

-- MAPX5: S_TURRET's countdown starts at 1 to 90 ticks (p_mobj.c:728)
-- and the turret's reactiontime at 0 (p_mobj.c:331), so its first burst
-- fires 15 shots with no power-up sound. Later bursts begin with the
-- sound and fire 14. p_enemy.c:2212-2277.
addHook("MobjSpawn",function(mo)
    if not st or not st.turret or not st.turret.valid then return end
    if mo.x == st.turret.x and mo.y == st.turret.y then st.shots[#st.shots+1] = cart(leveltime) end
end,MT_TURRETLASER)
local function turret(p,t)
    local mo = st.turret
    for b in mobjs.iterate() do
        if (b.type == MT_GOLDBUZZ or b.type == MT_REDBUZZ) and b.x32 and b.flags & MF_SLIDEME
        and not st.slid then
            st.slid = true
            check(false,"buzz slides along walls")
        end
    end
    local playing = S_SoundPlaying(mo,sfx_trpowr)
    if playing and not st.playing then st.powers[#st.powers+1] = cart(t) end
    st.playing = playing
    if t != 495 then return end
    local s, pw = st.shots, st.powers
    check(#s >= 29,"turret shots "..#s)
    if #s >= 29 then
        check(s[1] >= 0 and s[1] <= 91,"first turret shot at "..s[1])
        for i=2,15 do check(s[i]-s[i-1] == 8,"first burst spacing "..i) end
        check(s[16]-s[15] == 98,"first burst length or pause "..(s[16]-s[15]))
        for i=17,29 do check(s[i]-s[i-1] == 8,"second burst spacing "..i) end
        check(not s[30] or s[30]-s[29] == 98,"second burst length "..((s[30] or 0)-s[29]))
        check(pw[1] == s[15]+8,"power-up sound "..tostring(pw[1]).." after "..s[15])
    end
    finish("turret MAPX5")
end

-- MAPX5 again: a Deton is a missile that explodes once, by A_MineExplode,
-- when its own move is blocked (p_base.c:440-453, p_enemy.c A_DetonChase).
addHook("MobjSpawn",function(mo)
    if st and st.deton then st.blasts[#st.blasts+1] = leveltime end
end,MT_SONIC3KBOSSEXPLODE)
addHook("MobjSpawn",function(mo)
    if st and st.deton and st.last and R_PointToDist2(mo.x,mo.y,st.last[1],st.last[2]) < 128*F then
        st.explodes[#st.explodes+1] = leveltime
    end
end,MT_EXPLODE)
local function ledge()
    for l in lines.iterate do
        local f,b = l.frontsector,l.backsector
        if f and b and b.floorheight-f.floorheight >= 64*F and b.ceilingheight-b.floorheight >= 160*F
        and f.ceilingheight-f.floorheight >= 200*F and P_AproxDistance(l.dx,l.dy) >= 160*F then
            local len = P_AproxDistance(l.dx,l.dy)
            local nx,ny = FixedDiv(l.dy,len),FixedDiv(-l.dx,len)
            local mx,my = l.v1.x+l.dx/2,l.v1.y+l.dy/2
            local fx,fy = mx+FixedMul(nx,72*F),my+FixedMul(ny,72*F)
            local bx,by = mx-FixedMul(nx,72*F),my-FixedMul(ny,72*F)
            if R_PointInSubsector(fx,fy).sector == f and R_PointInSubsector(bx,by).sector == b then
                return fx,fy,f.floorheight,bx,by,b.floorheight
            end
        end
    end
end
local function deton(p,t)
    if t == 10 then
        local fx,fy,fz,bx,by,bz = ledge()
        check(fx,"no ledge")
        if not fx then return end
        P_SetOrigin(p.mo,bx,by,bz)
        for mo in mobjs.iterate() do
            if mo.type == MT_DETON then st.deton = mo break end
        end
        P_SetOrigin(st.deton,fx,fy,fz+8*F)
        st.deton.target = p.mo
    end
    local d = st.deton
    if d and d.valid then
        st.last = {d.x,d.y,R_PointToDist2(d.x,d.y,p.mo.x,p.mo.y)}
    elseif d and not st.gone then
        st.gone = t
        check(st.last[3] > 64*F,"Deton reached Sonic instead of the ledge")
    end
    if t != 55 then return end
    check(st.gone,"Deton never exploded")
    check(#st.blasts == 9 and st.blasts[1] == st.blasts[9],"Deton blasts "..#st.blasts)
    check(#st.explodes == 0,"Deton exploded as a missile as well")
    finish("deton MAPX5")
end

-- MAPX7: A_HoodThink's first decrement of reactiontime 0, an unsigned
-- char, gives 255, so the first arrow comes 255 + 30 ticks after the
-- archer sees Sonic (p_enemy.c:1798-1853). Only the hurl protects a
-- Facestabber against a jump (p_inter.c:316-327).
addHook("MobjSpawn",function(mo)
    local h = st and st.hood
    if h and h.valid and st.seen and not st.fired and mo.x == h.x and mo.y == h.y then
        st.fired = cart(leveltime)
    end
end,MT_ARROW)
local function hood(p,t)
    if t == 5 then
        for mo in mobjs.iterate() do
            if mo.type == MT_FACESTABBER and mo.x32 and not st.stab then
                st.stab = mo
                local old = {p.mo.x,p.mo.y,p.mo.z,p.pflags}
                P_SetOrigin(p.mo,mo.x+64*cos(mo.angle),mo.y+64*sin(mo.angle),mo.z)
                local s = mo.x32
                local phase, frame = s.phase, s.frame
                p.pflags = $|PF_JUMPED
                s.phase, s.frame = "charge",0
                check(P_PlayerCanDamage(p,mo),"Facestabber protected while aiming")
                s.frame = 2
                check(not P_PlayerCanDamage(p,mo),"Facestabber hurl unprotected")
                local angle = mo.angle
                local bearing = R_PointToAngle2(mo.x,mo.y,p.mo.x-p.mo.momx,p.mo.y-p.mo.momy)
                mo.angle = bearing+ANGLE_90
                check(P_PlayerCanDamage(p,mo),"Facestabber blocked a side hit")
                mo.angle = $-65536
                check(not P_PlayerCanDamage(p,mo),"Facestabber missed a glancing frontal hit")
                mo.angle = angle
                s.phase, s.frame = phase, frame
                p.pflags = old[4]
                P_SetOrigin(p.mo,old[1],old[2],old[3])
            end
        end
        check(st.stab,"no Facestabber")
        for mo in mobjs.iterate() do
            if mo.type == MT_ROBOHOOD and not st.hood and not (mo.flags2 & MF2_AMBUSH) and not mo.target then
                local x,y = mo.x+600*cos(mo.angle),mo.y+600*sin(mo.angle)
                local sec = R_PointInSubsector(x,y).sector
                if abs(sec.floorheight-mo.floorz) < 32*F then
                    P_SetOrigin(p.mo,x,y,sec.floorheight)
                    if P_CheckSight(mo,p.mo) then st.hood = mo end
                end
            end
        end
        check(st.hood,"no archer with a clear view")
    end
    local h = st.hood
    if h and h.valid and h.target and not st.seen then st.seen = cart(t) end

    if t != 395 then return end
    check(st.seen and st.fired and st.fired-st.seen == 285,
        "first arrow "..tostring(st.fired and st.seen and st.fired-st.seen).." ticks after sight")
    finish("hood MAPX7")
end

-- MAPX3 and MAPX6: bosses take a target at once. The Egg Mobile's pain
-- dash moves 16 times at SKULLSPEED 24, twice per tick, leaving an opaque
-- afterimage for 11 ticks on all but the last (p_base.c:625-646, 917-937,
-- p_enemy.c:681-761). The Egg Slimer's orbit first reverses on its 256th
-- tick and right after each hit (p_enemy.c:1452-1466, 1586-1590). Each
-- flees by rising half a unit a tick for 60 ticks, then flies at 24 units
-- a tick and stops for good within 32 units of the fly point
-- (p_base.c:592-617).
local function flee(boss,t)
    local x,y,z = at(boss)
    local f = st.flee
    if not f then
        if boss.flags2 & MF2_BOSSFLEE then
            st.flee = {start=cart(t), x=x, y=y, z=z, last={x,y,z}, flying=0}
        end
        return
    end
    if cart(t) == cart(t-1) or f.stopped then
        if f.stopped and (x != f.last[1] or y != f.last[2]) then check(false,"moved after stopping") end
        return
    end
    local n = cart(t)-f.start
    local l = f.last
    if n <= 60 then
        check(x == f.x and y == f.y and z == f.z+n*F/2,"flee climb "..n)
    elseif boss.flags2 & MF2_BOSSFLEE then
        local step = FixedHypot(x-l[1],y-l[2])
        if n > 61 then check(abs(step-24*F) < F/4,"flee speed "..step) end
        f.flying = $+1
    else
        local fly
        for mo in mobjs.iterate() do
            if mo.type == MT_BOSSFLYPOINT then fly = mo break end
        end
        check(fly and R_PointToDist2(x,y,fly.x,fly.y) < 32*F and boss.tics == -1,"flee stop")
        check(f.flying > 20,"flew "..f.flying.." ticks")
        f.stopped = cart(t)
    end
    f.last = {x,y,z}
end

local function mobile(p,t,boss)
    if t == 3 then check(boss.target == p.mo,"Egg Mobile without a target") end
    if t == 8 then
        P_SetOrigin(p.mo,boss.x-160*F,boss.y,boss.floorz)
    elseif t == 40 then
        P_DamageMobj(boss,p.mo,p.mo,1)
    elseif t == 150 then
        P_KillMobj(boss,p.mo,p.mo)
    end
    local x,y = at(boss)
    local ran = cart(t) != cart(t-1)
    -- A blocked dash stops dead for the rest of S_EGGMOBILE_PAIN2.
    if ran and st.dash and not st.dashed then
        local step = FixedHypot(x-st.dash[1],y-st.dash[2])
        if step == 0 then
            st.blocked = true
        elseif boss.state == S_EGGMOBILE_PAIN2 then
            st.moves = $+1
            check(abs(step-48*F) < F/4,"dash step "..step)
        elseif step > 24*F then
            -- The last move, then A_Boss1Chase as S_EGGMOBILE_STND begins.
            st.moves = $+1
        end
    end
    if boss.state == S_EGGMOBILE_PAIN2 and ran and not st.dashed then
        st.dash, st.moves = {x,y}, st.moves or 0
    elseif st.dash and not st.dashed and ran then
        st.dashed = true
        check(st.moves == 16 or st.blocked,"dash moves "..tostring(st.moves))
    end
    flee(boss,t)
    if t == 415 then
        check(st.dashed,"no pain dash")
        check(st.ghostCount == 15,"afterimages "..tostring(st.ghostCount))
        check(st.flee and st.flee.stopped,"Egg Mobile never stopped")
        finish("bosses MAPX3")
    end
end

local function slimer(p,t,boss)
    local ran = cart(t) != cart(t-1)
    if boss.state == S_EGGMOBILE2_STND and boss.health > 3 and ran and st.cx != nil then
        local x,y = at(boss)
        local a = R_PointToAngle2(st.cx,st.cy,x,y)
        st.orbits = (st.orbits or 0)+1
        if st.a and st.orbits > 2 then
            local dir = (a-st.a > 0) and 1 or -1
            if st.dir and dir != st.dir then
                if not st.flip then
                    st.flip = st.orbits
                    check(st.flip == 256,"first reversal on orbit tick "..st.flip)
                elseif st.hit and not st.rehit then
                    st.rehit = st.orbits
                end
            end
            if st.hit and not st.after then
                st.after = true
                check(dir == -st.dir,"orbit kept its way after a hit")
            end
            st.dir = dir
        end
        st.a = a
    elseif boss.state != S_EGGMOBILE2_STND then
        st.a = nil
    end
    if t == 330 then
        P_DamageMobj(boss,p.mo,p.mo,1)
        st.hit = true
    elseif t == 380 then
        check(st.flip and st.after,"orbit never reversed")
        P_KillMobj(boss,p.mo,p.mo)
    end
    flee(boss,t)
    if t == 715 then
        check(st.flee and st.flee.stopped,"Egg Slimer never stopped")
        finish("bosses MAPX6")
    end
end

-- Afterimages: count the Egg Mobile's own MT_THOK copies, their life in
-- cartridge ticks and SRB2's translucent ghosts.
addHook("PostThinkFrame",function()
    if not st or st.map != "MAPX3" then return end
    for mo in mobjs.iterate() do
        if mo.type == MT_GHOST and mo.target and mo.target.type == MT_EGGMOBILE then
            check(false,"SRB2 boss ghost")
        elseif mo.type == MT_THOK and mo.sprite == SPR_XGGM then
            if not st.ghosts[mo] then
                st.ghosts[mo] = cart(leveltime-1)
                st.ghostCount = (st.ghostCount or 0)+1
                check(mo.frame & FF_TRANSMASK == 0,"translucent afterimage")
            end
        end
    end
    for g,born in pairs(st.ghosts) do
        if not g.valid then
            check(cart(leveltime-1)-born == 11,"afterimage life "..(cart(leveltime-1)-born))
            st.ghosts[g] = nil
        end
    end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not st or not p or not p.mo then return end
    local t = leveltime
    hold(p)
    if st.map == "MAPX1" then
        sight(p,t)
    elseif st.map == "MAPX5" and st.turret then
        turret(p,t)
    elseif st.map == "MAPX5" then
        deton(p,t)
    elseif st.map == "MAPX7" then
        hood(p,t)
    elseif st.map == "MAPX3" or st.map == "MAPX6" then
        local boss
        for mo in mobjs.iterate() do
            if mo.type == MT_EGGMOBILE or mo.type == MT_EGGMOBILE2 then boss = mo break end
        end
        if not boss then return end
        if boss.type == MT_EGGMOBILE then mobile(p,t,boss) else slimer(p,t,boss) end
    end
end)
