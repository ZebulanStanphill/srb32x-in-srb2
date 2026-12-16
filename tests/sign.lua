-- Step into each real exit sector. Signposts can stand outside the
-- trigger area, and P_SetupSignExit can run after the sign's thinker.
local exits = {
    MAPX1={11392,1056,1376}, MAPX2={-8448,-9216,2800},
    MAPX4={21200,-8576,2240}, MAPX5={-320,-8768,1792}, MAPX7={7168,15400,5392}
}
local frames = {1,2,1|FF_HORIZONTALFLIP,3,1,2,1|FF_HORIZONTALFLIP}
local map,sign,start,highest
addHook("MapLoad",function()
    map,sign,start,highest = G_BuildMapName(gamemap),nil,nil,0
    if not exits[map] then return end
    for mo in mobjs.iterate() do
        if mo.type == MT_SIGN then sign = mo break end
    end
    if not sign then print("32X FAIL no sign "..map) end
end)
addHook("PostThinkFrame",function()
    if not sign or not sign.valid or not consoleplayer then return end
    local p,mo = consoleplayer,sign
    if leveltime == 7 then
        local x,y,z = unpack(exits[map])
        P_SetOrigin(p.mo,x*FRACUNIT,y*FRACUNIT,z*FRACUNIT)
    end
    if leveltime < 3 or leveltime > 80 then return end
    if mo.sprite != SPR_XIGN then print("32X FAIL sign sprite "..leveltime) end
    if mo.tracer and not (mo.tracer.flags2 & MF2_DONTDRAW) then print("32X FAIL sign overlay") end
    if mo.state != S_SIGN and start == nil then start = leveltime end
    if start != nil then
        local step = (leveltime-start)*30/TICRATE
        local height = max(0,step*(49-step)*FRACUNIT/4)
        local frame = step >= 49 and 3 or frames[step%7+1]
        if mo.frame != frame or mo.z-mo.floorz != height then
            print("32X FAIL sign step "..step.." "..map)
        end
        highest = max($,mo.z-mo.floorz)
    end
    if leveltime == 80 then
        if not p.exiting or highest != 150*FRACUNIT or mo.state != S_SIGNSTOP then
            print("32X FAIL sign exit "..map)
        end
        print("32X sign "..map.." peak "..highest/FRACUNIT.." final "..mo.frame)
    end
end)
