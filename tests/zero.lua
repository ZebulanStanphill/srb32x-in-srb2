-- MAPX1. East is both the bearing toward the player and the reverse
-- direction for a westbound Crawla. Only the eastbound one can choose it.
local west,east
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not (p and p.mo and gamestate == GS_LEVEL) then return end
    if leveltime == 4 then
        west = P_SpawnMobj(p.mo.x-96*FRACUNIT,p.mo.y,0,MT_BLUECRAWLA)
        east = P_SpawnMobj(p.mo.x+96*FRACUNIT,p.mo.y,0,MT_BLUECRAWLA)
    elseif leveltime == 9 then
        for _,mo in ipairs({west,east}) do
            mo.target,mo.movecount,mo.x32.wait = p.mo,0,0
        end
        west.movedir,east.movedir = 4,0
    elseif leveltime == 10 then
        assert(west.movedir == 4 and east.movedir == 0,"Crawla reversed")
        -- Put the player just behind one walker and exactly to the side
        -- of the other. Both are outside the close-range exception.
        for _,mo in ipairs({west,east}) do
            mo.target,mo.x32.wait = nil,0
            mo.angle = R_PointToAngle2(mo.x,mo.y,p.mo.x,p.mo.y)-ANGLE_90
            if mo == west then mo.angle = $-65536 end
        end
    elseif leveltime >= 11 and leveltime <= 16 then
        if leveltime == 11 then
            assert(not west.target and east.target == p.mo,"Crawla sight boundary")
            P_RemoveMobj(west)
            P_RemoveMobj(east)
        end
        -- One turn unit either side of the Egg Guard shield's edges.
        -- A back hit must launch the shield on its 15-tick flight.
        local mo,F = p.mo,FRACUNIT
        local shield = P_SpawnMobj(mo.x-100*F,mo.y,mo.z,MT_EGGSHIELD)
        local edge = leveltime < 14 and ANGLE_90 or ANGLE_270
        local turn = edge+((leveltime-11)%3-1)*65536
        shield.angle = -turn
        mo.momx,mo.momy,mo.momz = 4*F,0,-6*F
        P_TouchSpecialThing(shield,mo,false)
        if turn > ANGLE_90 or turn < -ANGLE_90 then
            assert(shield.state == S_EGGSHIELDBREAK and shield.tics == 15 and shield.momz == 4*F,
                "missing shield launch at "..turn)
        else
            assert(shield.state != S_EGGSHIELDBREAK,"front hit broke shield")
        end
        P_RemoveMobj(shield)
    elseif leveltime == 17 then
        print("32X zero checks complete")
        COM_BufInsertText(nil,"quit")
    end
end)
