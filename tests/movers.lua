-- Run MAPX5 with +wait 700. Simulate Techno Hill 2's crusher (61), floor
-- mover (54) and 3D floor mover (53) from their control lines, following
-- p_ceilng.c EV_DoCeiling/T_MoveCeiling and p_floor.c EV_DoFloorTag and
-- T_MoveFloor, then compare every height on every SRB2 tick.
local F = FRACUNIT
local failed, sims, steps = 0, nil, 0

local function plane(sec, key, speed, dest, dir)
    -- Returns the new height and whether the move reached its destination.
    if dir < 0 and sec-speed < dest or dir > 0 and sec+speed > dest then return dest, true end
    return sec+dir*speed, false
end

local function crusher(id, line)
    local sec = sectors[id]
    local up = R_PointToDist2(0,0,line.dx,line.dy) >> (FRACBITS+1)
    return {sec=sec, key="ceilingheight", h=sec.ceilingheight, top=sec.ceilingheight,
        bottom=sec.floorheight+F, up=up << (FRACBITS-2), down=(up >> 2) << (FRACBITS-2), dir=-1,
        step=function(s)
            if s.dir > 0 then
                local done
                s.h, done = plane(s.h,nil,s.up,s.top,1)
                if done then s.dir = -1 end
            else
                local done
                s.h, done = plane(s.h,nil,s.down,s.bottom,-1)
                if done then s.dir = 1 end
            end
        end}
end

local function mover(id, line, key)
    local sec = sectors[id]
    local full = P_AproxDistance(line.dx,line.dy) >> 2
    local front, back = line.frontsector, line.backsector
    local dest = front[key]
    return {sec=sec, key=key, h=sec[key], speed=full, full=full, dest=dest,
        dir=dest >= sec[key] and 1 or -1,
        step=function(s)
            local done
            s.h, done = plane(s.h,nil,s.speed,s.dest,s.dir)
            local edge = min(abs(s.h-front[key]),abs(s.h-back[key]))
            s.speed = FixedMul(FixedDiv(edge,25*F)+F/4,FixedMul(s.full,F/2))
            if done then
                s.dest = s.dest == front[key] and back[key] or front[key]
                s.dir = s.dest < s.h and -1 or 1
            end
        end}
end

addHook("MapChange",function() sims = nil end)
addHook("MapLoad",function()
    if G_BuildMapName(gamemap) != "MAPX5" then return end
    sims = {
        crusher(36, lines[701]),
        mover(424, lines[142], "floorheight"),
        mover(648, lines[2176], "floorheight"),
        mover(648, lines[2176], "ceilingheight"),
    }
    for _,s in ipairs(sims) do
        if s.sec[s.key] != s.h then failed = $+1 print("32X FAIL start height "..#s.sec) end
    end
end)

local extremes = {}
-- Load after the pack. ThinkFrame sees leveltime before its increment.
addHook("ThinkFrame",function()
    if not sims or leveltime*30/TICRATE == (leveltime-1)*30/TICRATE then return end
    steps = $+1
    for _,s in ipairs(sims) do s:step() end
end)
addHook("PostThinkFrame",function()
    if not sims then return end
    for i,s in ipairs(sims) do
        local h = s.sec[s.key]
        if h != s.h then
            failed = $+1
            if failed < 8 then
                print(string.format("32X FAIL sector %d %s at tic %d: %d, cartridge %d",
                    #s.sec, s.key, leveltime, h, s.h))
            end
        end
        local e = extremes[i] or {lo=h, hi=h}
        e.lo, e.hi, extremes[i] = min(e.lo,h), max(e.hi,h), e
    end
    if leveltime == 690 then
        -- The crusher reaches the floor after 224 ticks and the top 56 later.
        for i,s in ipairs(sims) do
            print(string.format("32X mover %d %s %d..%d", #s.sec, s.key, extremes[i].lo/F, extremes[i].hi/F))
        end
        if extremes[1].lo != sims[1].bottom then failed = $+1 print("32X FAIL crusher never closed") end
        print("32X movers steps "..steps.." failures = "..failed)
    end
end)
