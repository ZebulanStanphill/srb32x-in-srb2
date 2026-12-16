-- Run through MAPX1..MAPX7 with +wait 100 between maps.
local expected = {
    MAPX1 = {[100]=66,[101]=1,[102]=2},
    MAPX2 = {[100]=58,[101]=21,[102]=13},
    MAPX3 = {[200]=1},
    MAPX4 = {[101]=1,[103]=21,[104]=3,[122]=34},
    MAPX5 = {[103]=16,[104]=11,[108]=4,[110]=1,[122]=32},
    MAPX6 = {[201]=1},
    MAPX7 = {[117]=36,[118]=4,[119]=18,[1107]=8}
}
local art = {
    [100]=SPR_XOSS, [101]=SPR_XPOS, [102]=SPR_XISH, [103]=SPR_XUZZ,
    [104]=SPR_XBUZ, [108]=SPR_XETN, [110]=SPR_XRET, [117]=SPR_XRCH,
    [118]=SPR_XBFS, [119]=SPR_XPSH, [122]=SPR_XSHL,
    [200]=SPR_XGGM, [201]=SPR_XGGN
}
local function check(ok, what)
    if not ok then print("32X FAIL "..G_BuildMapName(gamemap).." "..what) end
end
addHook("PostThinkFrame",function()
    if leveltime != 8 and leveltime != 90 then return end
    local name = G_BuildMapName(gamemap)
    if not expected[name] then return end
    local counts, total = {},0
    for mo in mobjs.iterate() do
        local id = mo.info.doomednum
        if mo.type == MT_SMALLGRABCHAIN or mo.type == MT_BIGGRABCHAIN then
            counts[1107] = ($ or 0)+1
        elseif art[id] then
            counts[id] = ($ or 0)+1
            total = $+1
            check(mo.x32 and mo.x32.age == (leveltime-1)*30/TICRATE, "30 Hz thinker "..id)
            check(mo.sprite == art[id], "sprite "..id)
            if id == 119 then
                check(mo.tracer and mo.tracer.sprite == SPR_XSHI, "guard shield")
            elseif id == 201 then
                local r = R_PointToDist2(mo.x,mo.y,0,-448*FRACUNIT)
                check(abs(r-256*FRACUNIT) < FRACUNIT, "Egg Slimer orbit")
            end
        end
    end
    for id,n in pairs(expected[name]) do check(counts[id] == n,"placement count "..id) end
    print("32X census "..name.." "..leveltime.." "..total)
end)
