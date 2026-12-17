-- MAPX2 then MAPX4, +wait 475 each. The Techno Hill lifts start
-- outside their repeating range and pass through it on the first trip.
-- A lift must not rest for a single tic between two moves: it runs on
-- the cartridge's 30 Hz clock but moves on every SRB2 tic (lifts.lua).
local F = FRACUNIT
local ranges = {
    MAPX2 = {[86]={48,560}, [22]={1728,2048}, [10]={2464,2656}, [12]={2656,2848}},
    MAPX4 = {[214]={2688,2816}, [215]={2560,2688}}
}
local expected,found
addHook("MapChange",function() expected,found = nil,nil end)
addHook("MapLoad",function()
    expected,found = ranges[G_BuildMapName(gamemap)],{}
    if not expected then return end
    for sec in sectors.iterate do
        if expected[sec.tag] then
            found[sec.tag] = {sec=sec,roof=sec.ceilingheight}
        end
    end
    for tag in pairs(expected) do
        if not found[tag] then print("32X FAIL missing lift "..tag) end
    end
end)
addHook("PostThinkFrame",function()
    if not expected or not consoleplayer or not consoleplayer.mo then return end
    local mo = consoleplayer.mo
    if found[86] then
        local platform = found[86].sec
        if leveltime == 4 then P_SetOrigin(mo,5040*F,6144*F,platform.floorheight) end
        if leveltime == 270 and abs(mo.z-platform.floorheight) > 3*F then print("32X FAIL lift rider") end
    end
    for tag,r in pairs(found) do
        if r.roof != r.sec.ceilingheight then print("32X FAIL moving roof") end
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
