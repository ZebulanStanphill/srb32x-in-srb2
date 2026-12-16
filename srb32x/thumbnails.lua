-- Photograph each special stage for its level-select thumbnail.
-- The converter prepends the camera list and runs this outside the pack:
-- shots = {{map, x, y, z, angle, aim}, ...}, in map units and degrees.
-- The view stands still for every tic, so a busy machine that runs
-- several tics per frame still captures the same picture.
local SETTLE, HOLD, GAP = 70, 4, 35
local shot, wait, view = 1, 0, nil
addHook("MapLoad",function()
    wait,view = 0,nil
end)
addHook("ThinkFrame",function()
    local p,s = consoleplayer,shots[shot]
    if not (p and p.mo and s) or G_BuildMapName(gamemap) != s[1] then return end
    p.mo.flags2 = $|MF2_DONTDRAW
    p.powers[pw_nocontrol] = 2
    wait = $+1
    if wait < SETTLE then return end
    if not (view and view.valid) then
        view = P_SpawnMobj(s[2]*FRACUNIT,s[3]*FRACUNIT,s[4]*FRACUNIT,MT_ALTVIEWMAN)
    end
    view.angle = FixedAngle(s[5]*FRACUNIT)
    p.awayviewmobj,p.awayviewtics = view,2
    p.awayviewaiming = FixedAngle(s[6]*FRACUNIT)
    if wait == SETTLE+HOLD then
        print("32X thumbnail "..s[1])
        COM_BufInsertText(p,"screenshot")
    elseif wait == SETTLE+HOLD+GAP then
        shot = $+1
        COM_BufInsertText(p,shots[shot] and "map "..shots[shot][1] or "quit")
    end
end)
