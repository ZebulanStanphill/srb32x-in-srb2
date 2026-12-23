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
        print("32X zero checks complete")
        COM_BufInsertText(nil,"quit")
    end
end)
