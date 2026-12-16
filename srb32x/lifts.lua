-- Type 60 takes its endpoints from neighbors of a separate control
-- sector. The cartridge can move the floor without moving the ceiling.
local F = FRACUNIT
local lifts = {}
addHook("MapLoad",function()
    lifts = {}
    for _,spec in ipairs(platforms[G_BuildMapName(gamemap)] or {}) do
        local id,low,high,speed,delay,up = unpack(spec)
        local sec = sectors[id]
        lifts[#lifts+1] = {sector=sec, low=low*F, high=high*F, speed=speed*F/8,
            delay=delay, up=up, start=sec.floorheight}
    end
end)
-- Clients joining from a net save skip MapLoad.
addHook("NetVars",function(net) lifts = net(lifts) end)

addHook("ThinkFrame",function()
    if leveltime*30/TICRATE == (leveltime-1)*30/TICRATE then return end
    for _,lift in ipairs(lifts) do
        if lift.delay then lift.delay = $-1 continue end
        local sec = lift.sector
        local here = sec.floorheight
        local dest = lift.up and lift.high or lift.low
        local left = abs(dest-here)
        local edge = min(abs(here-lift.start),left)
        local speed = FixedMul(lift.speed,min(F,edge/25+F/4))
        local height = here + (lift.up and 1 or -1)*min(left,speed)
        sec.floorheight = height
        if left < speed then
            lift.start, lift.up = dest,not lift.up
        end
    end
end)

-- Techno Hill 2's continuous movers (53-55) and crushers (61, 62). SRB2
-- would run the same arithmetic at 35 Hz. These follow p_floor.c
-- T_MoveFloor and p_ceilng.c T_MoveCeiling once per cartridge tick.
local plane = {[0]="floorheight","ceilingheight"}
local function movePlane(sec, key, speed, dest, direction)
    local here = sec[key]
    if direction < 0 and here-speed < dest or direction > 0 and here+speed > dest then
        sec[key] = dest
        return true
    end
    sec[key] = here+direction*speed
end
local mover = {}
addHook("MapLoad",function()
    mover = {}
    for _,spec in ipairs(movers[G_BuildMapName(gamemap)] or {}) do
        local m
        if spec[2] >= 61 then
            local id,kind,up,down,bottom,top = unpack(spec)
            m = {sector=sectors[id], up=up, down=down, bottom=bottom*F, top=top*F,
                direction=kind == 62 and 1 or -1}
        else
            local id,key,front,back,speed,delay,timer = unpack(spec)
            key = plane[key]
            local sec = sectors[id]
            local dest = sectors[front][key]
            m = {sector=sec, key=key, front=sectors[front], back=sectors[back], full=speed,
                speed=speed, delay=delay, timer=timer, dest=dest,
                direction=dest >= sec[key] and 1 or -1}
        end
        mover[#mover+1] = m
    end
end)
addHook("NetVars",function(net) mover = net(mover) end)

addHook("ThinkFrame",function()
    if leveltime*30/TICRATE == (leveltime-1)*30/TICRATE then return end
    for _,m in ipairs(mover) do
        local sec = m.sector
        if m.up then
            if m.direction > 0 then
                if movePlane(sec,"ceilingheight",m.up,m.top,1) then m.direction = -1 end
            elseif movePlane(sec,"ceilingheight",m.down,m.bottom,-1) then
                m.direction = 1
            end
            continue
        end
        if m.timer then m.timer = $-1 continue end
        local key = m.key
        local arrived = movePlane(sec,key,m.speed,m.dest,m.direction)
        -- Slow toward either end, at half the line's speed in the middle.
        local here = sec[key]
        local edge = min(abs(here-m.front[key]),abs(here-m.back[key]))
        m.speed = FixedMul(FixedDiv(edge,25*F)+F/4,FixedMul(m.full,F/2))
        if arrived then
            m.dest = m.dest == m.front[key] and m.back[key] or m.front[key]
            m.direction = m.dest < here and -1 or 1
            m.timer = m.delay
        end
    end
end)
