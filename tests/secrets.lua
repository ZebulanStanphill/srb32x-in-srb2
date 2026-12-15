-- Run MAPX1, MAPX2, MAPXC, MAPX1 in a fresh session. The last exit
-- must go straight to MAPX7, even with a pending special-stage token.
local F = FRACUNIT
local cleared, failed, visits = false,0,0
local hits = {}
local function check(ok,what)
    if not ok then
        failed = $+1
        print("32X FAIL "..what)
    end
end

addHook("MapLoad",function()
    local map = G_BuildMapName(gamemap)
    if map == "MAPXC" then cleared = true end
    if map == "MAPX7" then
        check(cleared and visits == 1 and not token,"direct secret warp")
        print("32X secrets failures = "..failed)
    end
    hits = {}
end)

addHook("MobjLineCollide",function(mo,line)
    hits[#line] = true
end,MT_PLAYER)

addHook("MobjSpawn",function(mo)
    visits = $+1
    check(cleared and mo.x == 1680*F and mo.y == 4352*F and mo.z == 768*F,"visitor")
end,MT_XMBROWN)

addHook("ThinkFrame",function()
    local mo = consoleplayer and consoleplayer.mo
    if not mo or not mo.valid then return end
    local t = leveltime
    if gamemap == spstage_start then
        if t == 7 then
            P_SetOrigin(mo,1700*F,4352*F,768*F)
            mo.momx,mo.momy,mo.momz = -10*F,0,0
            if cleared then token = 1 end
        elseif t == 20 then
            check(hits[1110] and visits == (cleared and 1 or 0),"postgame gate")
        elseif cleared and t == 6*TICRATE then
            check(false,"missed warp")
        end
    elseif gamemap == spstage_start+1 then
        if t == 7 or t == 27 then
            local shift = t == 27 and 45 or 0
            P_SetOrigin(mo,(6934-shift)*F,(3077+shift)*F,2048*F)
            mo.momx,mo.momy,mo.momz = -7*F,-7*F,0
        elseif t == 40 then
            check(hits[858] and hits[1172] and not visits,"both Dave walls")
        end
    end
end)
