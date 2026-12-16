-- MAPX2 then MAPX4, +wait 475 each. The Techno Hill lifts start
-- outside their repeating range and pass through it on the first trip.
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
        r.low,r.high = min(r.low or z,z),max(r.high or z,z)
        if leveltime == 450 then
            local range = expected[tag]
            print("32X lift "..tag.." "..r.low/F.." "..r.high/F)
            if r.low != range[1]*F or r.high != range[2]*F then print("32X FAIL lift "..tag) end
        end
    end
end)
