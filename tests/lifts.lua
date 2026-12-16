-- MAPX2, +wait 475. Ride tag 86 while measuring all four type 60 lifts.
local F = FRACUNIT
local expected = {[86]={48,560}, [22]={1728,2048}, [10]={2464,2656}, [12]={2656,2848}}
local found = {}
addHook("MapLoad",function()
    found = {}
    for sec in sectors.iterate do
        if expected[sec.tag] then
            found[sec.tag] = {sec=sec,low=sec.floorheight,high=sec.floorheight,roof=sec.ceilingheight}
        end
    end
end)
addHook("PostThinkFrame",function()
    if gamemap != spstage_start+1 then return end
    if not found[86] then return end
    if not consoleplayer or not consoleplayer.mo then return end
    local mo,platform = consoleplayer.mo,found[86].sec
    if leveltime == 4 then P_SetOrigin(mo,5040*F,6144*F,platform.floorheight) end
    for _,r in pairs(found) do
        r.low = min($,r.sec.floorheight)
        r.high = max($,r.sec.floorheight)
        if r.roof != r.sec.ceilingheight then print("32X FAIL moving roof") end
    end
    if leveltime == 270 and abs(mo.z-platform.floorheight) > 3*F then print("32X FAIL lift rider") end
    if leveltime == 450 then
        for tag,range in pairs(expected) do
            local r = found[tag]
            print("32X lift "..tag.." "..r.low/F.." "..r.high/F)
            if r.low != range[1]*F or r.high != range[2]*F then print("32X FAIL lift "..tag) end
        end
    end
end)
