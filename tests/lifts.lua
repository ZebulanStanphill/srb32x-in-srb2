-- MAPX2, MAPX4, then MAPY5, +wait 475 each. The Techno Hill lifts start
-- outside their repeating range and pass through it on the first trip.
-- Special Stage 6 moves both planes together from its control sector.
-- A lift must not rest for a single tic between two moves: it runs on
-- the cartridge's 30 Hz clock but moves on every SRB2 tic (lifts.lua).
local F = FRACUNIT
local ranges = {
    MAPX2 = {[86]={48,560}, [22]={1728,2048}, [10]={2464,2656}, [12]={2656,2848}},
    MAPX4 = {[214]={2688,2816}, [215]={2560,2688}},
    MAPY5 = {[2]={112,304,true}}
}
local expected,found,jump,lastz
addHook("MapChange",function() expected,found,jump,lastz = nil,nil,nil,nil end)
-- Then jump off the rising Greenflower 2 lift. The cartridge's jump is a
-- fixed 12 units a tick with no platform momentum (p_user.c:886-904), so
-- it rises 150 units above the takeoff as from still ground. SRB2 adds the
-- lift's speed (p_user.c:4652-4657).
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if jump and p and p.mo and leveltime >= jump.t and leveltime < jump.t+40 then
        p.cmd.buttons = $|BT_JUMP
    end
end)
addHook("MapLoad",function()
    expected,found = ranges[G_BuildMapName(gamemap)],{}
    if not expected then return end
    for sec in sectors.iterate do
        if expected[sec.tag] then
            found[sec.tag] = {sec=sec,roof=sec.ceilingheight,diff=sec.ceilingheight-sec.floorheight}
        end
    end
    for tag in pairs(expected) do
        if not found[tag] then print("32X FAIL missing lift "..tag) end
    end
end)
addHook("PostThinkFrame",function()
    if not expected or not consoleplayer or not consoleplayer.mo then return end
    local mo = consoleplayer.mo
    -- The picnic lift passes through a stationary stack. From above,
    -- Software can draw a buried ring over the floor unless it is hidden.
    if found[22] then
        local sec = found[22].sec
        local total,hidden = 0,0
        for ring in sec.thinglist() do
            if ring.type != MT_RING then continue end
            total = $+1
            local buried = ring.z+ring.height <= sec.floorheight
            if ring.flags2 & MF2_DONTDRAW then hidden = $+1 end
            if buried != ((ring.flags2 & MF2_DONTDRAW) != 0) then
                print("32X FAIL lift ring visibility "..leveltime.." "..ring.z/F)
            end
        end
        if total != 5 or (leveltime == 211 and hidden != 5) or (leveltime == 421 and hidden) then
            print("32X FAIL lift stack "..leveltime.." "..total.." rings, "..hidden.." hidden")
        end
    end
    if found[86] then
        local platform = found[86].sec
        if leveltime == 4 then P_SetOrigin(mo,5040*F,6144*F,platform.floorheight) end
        if leveltime == 270 and abs(mo.z-platform.floorheight) > 3*F then print("32X FAIL lift rider") end
        if leveltime == 270 and consoleplayer.rings != 5 then
            print("32X FAIL lift pickups "..consoleplayer.rings)
        end
        local z = platform.floorheight
        if leveltime > 100 and not jump and lastz and z > lastz and P_IsObjectOnGround(mo)
        and abs(mo.z-z) <= F and mo.skin == "sonic32x" then
            jump = {t=leveltime,z=mo.z,top=mo.z}
        elseif jump and not jump.done and leveltime > jump.t then
            jump.top = max($,mo.z)
            if leveltime > jump.t+2 and P_IsObjectOnGround(mo) or leveltime > jump.t+70 then
                jump.done = true
                local rise = (jump.top-jump.z)/F
                print("32X lift jump "..rise)
                if rise < 145 or rise > 155 then print("32X FAIL lift jump "..rise) end
            end
        end
        lastz = z
    end
    for tag,r in pairs(found) do
        if expected[tag][3] then
            if r.sec.ceilingheight-r.sec.floorheight != r.diff then print("32X FAIL lift gap "..tag) end
        elseif r.roof != r.sec.ceilingheight then
            print("32X FAIL moving roof")
        end
        if expected == ranges.MAPX4 and leveltime < 160 then continue end
        local z = r.sec.floorheight
        if r.z != nil then
            local moved = z != r.z
            if moved and r.rested then print("32X FAIL lift "..tag.." rests at tic "..leveltime-1) end
            r.rested = r.moved and not moved
            r.moved = moved
        end
        r.z = z
        r.low,r.high = min(r.low or z,z),max(r.high or z,z)
        if leveltime == 450 then
            local range = expected[tag]
            print("32X lift "..tag.." "..r.low/F.." "..(r.high+F-1)/F)
            -- Between cartridge ticks the floor stands on the line between
            -- their heights, so it shows an end only when the cartridge
            -- reaches it on an SRB2 tic. It never passes the cartridge's
            -- ends and comes within the last tick's quarter-speed step.
            local low, high = range[1]*F, range[2]*F
            if r.low < low or r.low >= low+F or r.high > high or r.high <= high-F then
                print("32X FAIL lift "..tag)
            end
        end
    end
end)
