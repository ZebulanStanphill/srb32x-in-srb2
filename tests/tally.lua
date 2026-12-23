-- Appended to the packaged HUD in a disposable copy. Finish Greenflower
-- with only 100 points left before the cap and a full time bonus due.
addHook("ThinkFrame",function()
    if leveltime != 6 then return end
    local p = consoleplayer
    p.score,p.rings = 99999890,5
    P_SetOrigin(p.mo,11392*F,1056*F,1376*F)
end)

addHook("IntermissionThinker",function()
    if not inter then return end
    if inter.tic == 1 then
        assert(inter.score == 99999890 and inter.total == 0,"wrong starting tally")
        assert(inter.bonuses[2][2] == 50000 and inter.bonuses[3][2] == 500,"wrong bonuses")
        assert(not inter.bonuses[4][3],"unexpected perfect")
        print("32X tally start checked")
    elseif inter.tic == 42 then
        assert(inter.score == 99999990 and inter.score == consoleplayer.score,"wrong score cap")
        print("32X tally cap checked")
        COM_BufInsertText(nil,"quit")
    end
end)
