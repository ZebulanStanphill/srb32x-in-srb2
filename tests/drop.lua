-- Run MAPX5. Load after the pack. Step into the sector that runs Techno
-- Hill 2's drop executor and follow the block over the turret. The
-- cartridge (p_floor.c:192-200, 336-357, 421-430) starts it at 1/65536
-- unit per tick, adds GRAVITY/2 each tick, moves the ceiling and floor by
-- the same amount and blows up the turret when the floor arrives. On SRB2
-- tics, the planes stand between the heights of the cartridge ticks
-- around 30*leveltime/35 (lifts.lua).
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL drop "..leveltime.." "..label)
    end
end

local function clock()
    local t = leveltime*30
    return t/TICRATE, t%TICRATE
end

-- The block's floor after k cartridge ticks, and whether it has arrived.
local function height(d,k)
    if k <= 0 then return d.floor end
    local fell = k+(F/2)*(k*(k+1)/2)
    if d.floor-fell < d.dest then return d.dest end
    return d.floor-fell
end

local drop, done, last, arrived
addHook("LinedefExecute",function(line)
    local n = clock()
    for sec in sectors.iterate do
        if sec.tag == line.tag then
            check(drop == nil,"more than one sector or trigger")
            -- This hook runs after the pack's, which has not moved them yet.
            drop = {sector=sec, floor=sec.floorheight, gap=sec.ceilingheight-sec.floorheight,
                dest=line.frontside.rowoffset, n=n, tic=leveltime}
        end
    end
end,"X32DROP")

local function turret()
    for mo in mobjs.iterate() do
        if mo.type == MT_TURRET then return mo end
    end
end

addHook("ThinkFrame",function()
    local p = consoleplayer
    if done or gamemap != spstage_start+4 or not p or not p.mo then return end
    if leveltime == 3 then
        local x,y = -2336*F,5640*F
        check(R_PointInSubsector(x,y).sector.tag == 30,"trigger sector")
        P_SetOrigin(p.mo,x,y,R_PointInSubsector(x,y).sector.floorheight)
        -- Out of the turret's way.
        p.mo.flags = $|MF_NOCLIPTHING
        p.powers[pw_flashing] = 10*TICRATE
    end
    if not drop then
        check(leveltime < 60,"the executor never ran")
        if leveltime >= 60 then done = true end
        return
    end
    local sec, n, r = drop.sector, clock()
    local k = n-drop.n
    local a, b = height(drop,k), height(drop,k+1)
    local floor = a+(b-a)*r/TICRATE
    check(drop.floor == 1472*F and drop.dest == 1248*F and drop.gap == 128*F,
        "start "..drop.floor/F.." "..drop.dest/F.." "..drop.gap/F)
    check(sec.floorheight == floor,"floor "..sec.floorheight.." expected "..floor)
    check(sec.ceilingheight-sec.floorheight == drop.gap,"gap "..(sec.ceilingheight-sec.floorheight)/F)
    local hit = turret()
    -- The floor arrives on the 30th cartridge tick after the trigger.
    if k < 30 then
        check(hit and hit.health > 0,"the turret blew up early, tick "..k)
        check(last == nil or sec.floorheight < last,"no motion")
        check(height(drop,k+1) > drop.dest or k == 29,"arrival before tick 30")
    elseif not arrived then
        arrived, drop.ticks = leveltime, k
        check(sec.floorheight == 1248*F and sec.ceilingheight == 1376*F,"arrival height")
        check(not hit or hit.health <= 0,"the turret survived")
    elseif leveltime == arrived+1 then
        check(not S_IdPlaying(sfx_fizzle),"turret fizzle sound")
        check(S_IdPlaying(sfx_x323d),"turret pop sound")
    elseif leveltime == arrived+10 then
        check(sec.floorheight == 1248*F and sec.ceilingheight == 1376*F,"rest height")
        print("32X drop ticks "..drop.ticks.." tics "..(arrived-drop.tic).." failures = "..failures)
        done = true
    end
    last = sec.floorheight
end)
