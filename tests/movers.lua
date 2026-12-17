-- Load MAPX5 four times: 700 tics, then 300 for each crush. Simulate
-- Techno Hill 2's crusher (61), floor movers (54) and 3D floor mover (53)
-- from their control lines, following p_ceilng.c EV_DoCeiling/T_MoveCeiling
-- and p_floor.c EV_DoFloorTag and T_MoveFloor, then compare every height on
-- every SRB2 tick. Between cartridge ticks each plane must stand on the
-- line between the heights of the cartridge ticks around 30*leveltime/35,
-- so that it moves on every SRB2 tic instead of resting one tic in seven,
-- and its sector must carry the idle Thwomp line that lets SRB2
-- interpolate it. The first visit leaves the player alone. The others
-- stand Sonic in the crusher, on the 3D floor and on a moving floor under
-- a lowered ceiling. On the cartridge the plane keeps moving and the first
-- step that leaves less than his 48-unit height kills him, rings or not
-- (p_change.c:83-101 via p_user.c:1796-1797, p_inter.c:706-707).
local F = FRACUNIT
local failed, sims, steps, visit = 0, nil, 0, 0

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

-- Each crush starts after the cartridge's three seconds without damage
-- (p_inter.c:701-702). floor and roof give the gap Sonic stands in.
local scenes = {
    -- The crusher hall's conveyor carries him along sector 144.
    {kind=61, at=222, x=-2500, y=9470,
        floor=function() return sectors[144].floorheight end,
        roof=function() return sectors[144].ceilingheight end},
    -- Ride the 3D floor in sector 116 up toward a lowered ceiling.
    {kind=53, at=110, x=1504, y=-5888, ceiling={116,1500},
        floor=function() return sectors[648].ceilingheight end,
        roof=function() return sectors[116].ceilingheight end},
    -- Ride sector 315's floor up toward a lowered ceiling.
    {kind=54, at=110, x=-5900, y=8928, ceiling={315,1760},
        floor=function() return sectors[315].floorheight end,
        roof=function() return sectors[315].ceilingheight end},
}
local scene, died, gap

local function check(ok, label)
    if ok then return end
    failed = $+1
    print(string.format("32X FAIL movers %d tic %d: %s", scene and scene.kind or 0, leveltime, label))
end

addHook("MapChange",function() sims = nil end)
addHook("MapLoad",function()
    if G_BuildMapName(gamemap) != "MAPX5" then return end
    visit = $+1
    scene, died, gap = scenes[visit-1], nil, nil
    sims = {
        crusher(36, lines[701]),
        mover(424, lines[142], "floorheight"),
        mover(648, lines[2176], "floorheight"),
        mover(648, lines[2176], "ceilingheight"),
        mover(315, lines[970], "floorheight"),
    }
    for _,s in ipairs(sims) do
        if s.sec[s.key] != s.h then failed = $+1 print("32X FAIL start height "..#s.sec) end
        -- Run one cartridge tick ahead, as lifts.lua does.
        s.prev = s.h
        s:step()
        local idle = false
        for j = 0,#s.sec.lines-1 do
            local line = s.sec.lines[j]
            if line.special == 251 and line.frontsector == s.sec and line.backsector == s.sec then
                idle = true
            end
        end
        if not idle then failed = $+1 print("32X FAIL no interpolation thinker "..#s.sec) end
    end
end)

local extremes = {}
-- Load after the pack. ThinkFrame sees leveltime before its increment.
addHook("ThinkFrame",function()
    if not sims then return end
    local p = consoleplayer
    if scene and leveltime == scene.at and p and p.mo then
        if scene.ceiling then
            local id, height = unpack(scene.ceiling)
            sectors[id].ceilingheight = height*F
        end
        local mo = p.mo
        P_SetOrigin(mo,scene.x*F,scene.y*F,scene.floor())
        mo.momx,mo.momy,mo.momz = 0,0,0
        p.rings,p.lives = 10,9
    end
    if leveltime*30/TICRATE == (leveltime-1)*30/TICRATE then return end
    steps = $+1
    for _,s in ipairs(sims) do
        s.prev = s.h
        s:step()
    end
end)

local function crush(p)
    local mo = p.mo
    if leveltime <= scene.at or died or not mo then return end
    local now = scene.roof()-scene.floor()
    if p.playerstate == PST_DEAD then
        died = leveltime
        -- Dead on the first step under his height, not before it.
        check(now < 48*F and gap and gap >= 48*F,
            string.format("died in a %d-unit gap after %s", now/F, gap and gap/F or "none"))
        local spill = 0
        for ring in mobjs.iterate() do
            if ring.type == MT_FLINGRING then spill = $+1 end
        end
        check(spill == 0,"rings scattered")
        gap = now
        return
    end
    check(now >= 48*F,string.format("standing Sonic survived a %d-unit gap",now/F))
    check(mo.z == scene.floor(),"left the moving floor")
    gap = now
end

addHook("PostThinkFrame",function()
    if not sims then return end
    local r = (leveltime-1)*30%TICRATE
    for i,s in ipairs(sims) do
        local h = s.sec[s.key]
        local want = s.prev+(s.h-s.prev)*r/TICRATE
        if h != want then
            failed = $+1
            if failed < 8 then
                print(string.format("32X FAIL sector %d %s at tic %d: %d, cartridge %d..%d",
                    #s.sec, s.key, leveltime, h, s.prev, s.h))
            end
        end
        -- A plane travelling on both sides of this tic must move in it.
        local moving = s.h != s.prev
        if moving and s.moving and h == s.last then
            failed = $+1
            if failed < 8 then
                print(string.format("32X FAIL sector %d %s rests at tic %d", #s.sec, s.key, leveltime))
            end
        end
        s.last, s.moving = h, moving
        local e = extremes[i] or {lo=h, hi=h}
        e.lo, e.hi, extremes[i] = min(e.lo,h), max(e.hi,h), e
    end
    local p = consoleplayer
    if scene and p then
        crush(p)
        -- Stay dead so the level keeps running instead of restarting.
        if p.playerstate == PST_DEAD then p.deadtimer = 0 end
        if leveltime == 290 then
            check(died,"never crushed")
            print(string.format("32X movers crush %d tic %d gap %d failures = %d",
                scene.kind, died or 0, gap and gap/F or 0, failed))
        end
    elseif leveltime == 690 then
        -- The crusher reaches the floor after 224 ticks and the top 56 later.
        for i,s in ipairs(sims) do
            print(string.format("32X mover %d %s %d..%d", #s.sec, s.key, extremes[i].lo/F, extremes[i].hi/F))
        end
        if extremes[1].lo != sims[1].bottom then failed = $+1 print("32X FAIL crusher never closed") end
        print("32X movers steps "..steps.." failures = "..failed)
    end
end)
