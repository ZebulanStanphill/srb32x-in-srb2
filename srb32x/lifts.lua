-- The cartridge moves these planes once per 30 Hz tick. Stepping them on
-- cartridge ticks inside SRB2's 35 Hz loop would leave every seventh SRB2
-- tic without motion. Each plane instead runs the cartridge thinker one
-- tick ahead and stands on the straight line between the cartridge heights
-- of the ticks around the current time, 30*leveltime/35 ticks. Every SRB2
-- tic moves it a little, and every seventh tic (six cartridge ticks) it
-- is exactly at the cartridge height. The converter gives each of these
-- sectors an idle native thinker (geometry.py) so that SRB2 also
-- interpolates the heights between tics when the frame rate is uncapped.
local F = FRACUNIT
local function clock()
    local t = leveltime*30
    return t/TICRATE, t%TICRATE
end
local function between(a,b,r) return a+(b-a)*r/TICRATE end
-- Run step on the state until it is one tick past cartridge tick n, then
-- give the height for r/35 of the way from tick n to tick n+1.
local function advance(s, step, n, r)
    while s.n < n do
        s.base = s.h
        step(s)
        s.n = $+1
    end
    return between(s.base,s.h,r)
end
local function start(s, h, step)
    s.h, s.base, s.n = h, h, 0
    step(s)
    return s
end
local function place(sec, key, h)
    if sec[key] != h then sec[key] = h end
end

-- Returns the new height and whether it reached the destination.
local function movePlane(here, speed, dest, direction)
    if direction < 0 and here-speed < dest or direction > 0 and here+speed > dest then
        return dest, true
    end
    return here+direction*speed, false
end

-- Type 60 takes its endpoints from neighbors of a separate control
-- sector, moving either the floor alone (floorContinuous) or both
-- planes together at fixed separation (bothContinuous).
local function stepLift(lift)
    if lift.delay then lift.delay = $-1 return end
    local here = lift.h
    local dest = lift.low
    if lift.up then dest = lift.high end
    local edge = min(abs(here-lift.start),abs(dest-here))
    local speed = max(1,FixedMul(lift.speed,min(F,edge/25+F/4)))
    local arrived
    lift.h, arrived = movePlane(here,speed,dest,lift.up and 1 or -1)
    if arrived then
        lift.start, lift.up = dest,not lift.up
    end
end
local lifts, mover, covered = {}, {}, {}
-- The last tic that moved the planes, or -1 once a level has loaded them.
local last = -1
addHook("MapLoad",function()
    lifts, last = {}, -1
    for _,spec in ipairs(platforms[x32level.slot()] or {}) do
        local id,low,high,speed,delay,up,both = unpack(spec)
        local sec = sectors[id]
        local diff
        if both != 0 then diff = sec.ceilingheight-sec.floorheight end
        lifts[#lifts+1] = start({sector=sec, low=low*F, high=high*F, speed=speed*F/8,
            delay=delay, up=up, diff=diff, start=sec.floorheight}, sec.floorheight, stepLift)
    end
end)
-- Clients joining from a net save skip MapLoad.
addHook("NetVars",function(net) lifts, covered, last = net(lifts), net(covered), net(last) end)
-- P_SetupLevel runs two tics of thinkers before MapLoad, so forget the
-- old level's sectors. Title demos load levels without MapChange, but
-- every level restarts leveltime.
addHook("MapChange",function() lifts, mover, covered, last = {}, {}, {}, -1 end)

addHook("ThinkFrame",function()
    if leveltime <= last then lifts, mover = {}, {} end
    last = leveltime
    if not lifts[1] then return end
    local n, r = clock()
    for _,lift in ipairs(lifts) do
        local h = advance(lift,stepLift,n,r)
        if lift.diff != nil then
            if h > lift.sector.floorheight then
                place(lift.sector,"ceilingheight",h+lift.diff)
                place(lift.sector,"floorheight",h)
            else
                place(lift.sector,"floorheight",h)
                place(lift.sector,"ceilingheight",h+lift.diff)
            end
        else
            place(lift.sector,"floorheight",h)
        end
    end
end)

-- SRB2's stationary rings ignore moving floors. In Software a ring
-- behind the lift top can still be drawn over it when seen from above.
-- Hide only buried pickups, and undo our own flags before simulation.
addHook("PreThinkFrame",function()
    for i,ring in ipairs(covered) do
        if ring.valid then ring.flags2 = $ & ~MF2_DONTDRAW end
        covered[i] = nil
    end
end)
addHook("PostThinkFrame",function()
    if not x32level.act(2) then return end
    for _,lift in ipairs(lifts) do
        local sec = lift.sector
        for ring in sec.thinglist() do
            if ring.type == MT_RING and ring.health and not (ring.flags2 & MF2_DONTDRAW)
            and ring.z+ring.height <= sec.floorheight then
                ring.flags2 = $|MF2_DONTDRAW
                covered[#covered+1] = ring
            end
        end
    end
end)

-- Techno Hill 2's continuous movers (53-55) and crushers (61, 62). SRB2
-- would run the same arithmetic at 35 Hz. These follow p_floor.c
-- T_MoveFloor and p_ceilng.c T_MoveCeiling once per cartridge tick.
local plane = {[0]="floorheight","ceilingheight"}
local function stepMover(m)
    if m.up then
        local done
        if m.direction > 0 then
            m.h, done = movePlane(m.h,m.up,m.top,1)
            if done then m.direction = -1 end
        else
            m.h, done = movePlane(m.h,m.down,m.bottom,-1)
            if done then m.direction = 1 end
        end
        return
    end
    if m.timer then m.timer = $-1 return end
    local key = m.key
    local here, arrived = movePlane(m.h,m.speed,m.dest,m.direction)
    m.h = here
    -- Slow toward either end, at half the line's speed in the middle.
    local edge = min(abs(here-m.front[key]),abs(here-m.back[key]))
    m.speed = FixedMul(FixedDiv(edge,25*F)+F/4,FixedMul(m.full,F/2))
    if arrived then
        if m.dest == m.front[key] then m.dest = m.back[key]
        else m.dest = m.front[key] end
        m.direction = m.dest < here and -1 or 1
        m.timer = m.delay
    end
end
addHook("MapLoad",function()
    mover = {}
    for _,spec in ipairs(movers[x32level.slot()] or {}) do
        local m
        if spec[2] >= 61 then
            local id,kind,up,down,bottom,top = unpack(spec)
            m = {sector=sectors[id], key="ceilingheight", up=up, down=down,
                bottom=bottom*F, top=top*F, direction=kind == 62 and 1 or -1}
        else
            local id,key,front,back,speed,delay,timer = unpack(spec)
            key = plane[key]
            local sec = sectors[id]
            local dest = sectors[front][key]
            m = {sector=sec, key=key, front=sectors[front], back=sectors[back], full=speed,
                speed=speed, delay=delay, timer=timer, dest=dest,
                direction=dest >= sec[key] and 1 or -1}
        end
        mover[#mover+1] = start(m, m.sector[m.key], stepMover)
    end
end)
addHook("NetVars",function(net) mover = net(mover) end)

-- Nothing stops these planes on the cartridge. P_ChangeSector only flags
-- the players (p_change.c:155-213), whose next think reclips them
-- (p_user.c:1796-1797) and kills any that no longer fit, rings or not
-- (p_change.c:83-101, p_inter.c:706-707). SRB2 also keeps moving these
-- planes and crushes a player who does not fit, but player.lua's
-- ShouldDamage hook turns that crush into a roll for 32X Sonic whenever
-- a roll would fit. The cartridge only rolls a player in a gap that no
-- plane has just closed (p_user.c:1489-1505).
-- Only a step that closes the gap kills. The cartridge never clears the
-- reclip flag in Techno Hill 2, so landing standing in any low gap there
-- kills before the roll check; that bug is deliberately not ported.
-- Other characters are left to SRB2's own crush (p_map.c PIT_ChangeSector),
-- which the Lua height changes also run.
local function clearances()
    local list = {}
    for p in players.iterate do
        local mo = p.mo
        if mo and mo.valid and mo.health > 0 and mo.skin == "sonic32x" then
            list[#list+1] = {mo, mo.height, mo.ceilingz-mo.floorz}
        end
    end
    return list
end

addHook("ThinkFrame",function()
    if not mover[1] then return end
    local n, r = clock()
    local before = clearances()
    for _,m in ipairs(mover) do
        place(m.sector,m.key,advance(m,stepMover,n,r))
    end
    for _,c in ipairs(before) do
        local mo, height, gap = unpack(c)
        if mo.valid and mo.health > 0 then
            local now = mo.ceilingz-mo.floorz
            if now < height and now < gap then P_DamageMobj(mo,nil,nil,1,DMG_CRUSHED) end
        end
    end
end)

-- Techno Hill Act 2 drops the block over its turret with a cartridge-only
-- executor (special 215, p_spec.c:481-483). Its front row offset is an
-- absolute destination. EV_DoFloorTag starts each tagged sector at a
-- speed of 1/65536 unit (p_floor.c:421-430), and T_MoveFloor adds
-- GRAVITY/2 each tick, then moves the ceiling and the floor by the same
-- amount so the block falls whole (p_floor.c:192-200). The turret blows
-- up on the tick the floor passes its destination (p_floor.c:336-357).
-- Like the lifts, the planes run one cartridge tick ahead and move part
-- of the next step on every SRB2 tic.
-- Step from tick d.n to tick d.n+1.
local function stepDrop(d)
    if d.arrived then return end
    d.speed = $+F/2
    local dest = d.dest+d.c-d.h
    d.c = max(dest,d.c-d.speed)
    if d.h-d.speed < d.dest then
        -- T_MovePlane reports pastdest for the floor, the second move.
        d.h, d.arrived = d.dest, d.n+1
    else
        d.h = $-d.speed
    end
end
local drops, dropped = nil, {}
addHook("MapLoad",function() drops, dropped = nil, {} end)
addHook("MapChange",function() drops, dropped = nil, {} end)
addHook("NetVars",function(net) drops, dropped = net(drops), net(dropped) end)
addHook("LinedefExecute",function(line)
    if not x32level.act(5) then return end
    local n = clock()
    for sec in sectors.iterate do
        if sec.tag != line.tag or dropped[#sec] then continue end
        dropped[#sec] = true
        local d = {sector=sec, dest=line.frontside.rowoffset, speed=1, c=sec.ceilingheight}
        d.h, d.n = sec.floorheight, n
        d.base, d.cbase = d.h, d.c
        stepDrop(d)
        drops = $ or {}
        drops[#drops+1] = d
    end
end,"X32DROP")

addHook("ThinkFrame",function()
    if not drops then return end
    local n, r = clock()
    for i = #drops,1,-1 do
        local d = drops[i]
        while d.n < n do
            d.base, d.cbase = d.h, d.c
            d.n = $+1
            stepDrop(d)
        end
        place(d.sector,"ceilingheight",between(d.cbase,d.c,r))
        place(d.sector,"floorheight",between(d.base,d.h,r))
        if d.arrived and n >= d.arrived then
            table.remove(drops,i)
            for mo in mobjs.iterate() do
                if mo.type == MT_TURRET and mo.health > 0 then
                    P_KillMobj(mo)
                    break
                end
            end
        end
    end
    if not drops[1] then drops = nil end
end)
