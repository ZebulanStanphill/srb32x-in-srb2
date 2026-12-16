-- Run on MAPX1 with +wait 100. Inspect after all state changes.
local seen,highest = {},0
addHook("PostThinkFrame",function()
    if gamemap != spstage_start then return end
    for mo in mobjs.iterate() do
        if mo.type != MT_SIGN then continue end
        if leveltime == 8 then
            mo.target = consoleplayer.mo
            mo.momz = 12*FRACUNIT
            mo.state = S_SIGNSPIN1
        elseif leveltime > 8 then
            if mo.sprite != SPR_XIGN then print("32X FAIL sign sprite") end
            if mo.tracer and not (mo.tracer.flags2 & MF2_DONTDRAW) then print("32X FAIL sign overlay") end
            highest = max($,mo.z-mo.floorz)
            seen[mo.frame] = true
            if leveltime == 80 then
                if not (seen[1] and seen[2] and seen[1|FF_HORIZONTALFLIP] and seen[3])
                or highest != 150*FRACUNIT or mo.state != S_SIGNSTOP or mo.frame != 3
                or mo.z != mo.floorz then print("32X FAIL sign spin") end
                print("32X sign peak "..highest/FRACUNIT.." final "..mo.frame)
            end
        end
    end
end)
