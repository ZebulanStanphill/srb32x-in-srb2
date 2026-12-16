-- Load before the pack with stock Sonic in chase view. Set the camera
-- before the sky hook, then check the resulting sky on the following tic.
local F = FRACUNIT
local rates = {MAPX4=32, MAPX5=128, MAPX7=128, MAPY1=32, MAPY3=128, MAPY4=32, MAPY5=32}
local initial,origin,failed
addHook("MapLoad",function()
    initial,origin,failed = globallevelskynum,nil,0
end)

addHook("PostThinkFrame",function()
    -- Castle Eggman can strike at any time. tests/lightning.lua checks the
    -- flash skies, so keep this test on the height bands.
    rawset(_G,"x32skyflash",nil)
    if gamestate != GS_LEVEL or leveltime < 4 then return end
    local map,t = G_BuildMapName(gamemap),leveltime-4
    local step = (rates[map] or 32)*F
    local heights = {0,step-1,step,4*step,0,-1,-step,-step-1,step}
    if t > #heights then return end
    if t == 1 then origin = levelskynum end
    if t then
        local delta = ({0,0,1,4,0,-1,-1,-2,1})[t]
        if map == "MAPY5" then delta = max(0,delta) end
        local wanted = rates[map] and origin+delta or initial
        if levelskynum != wanted or globallevelskynum != initial then
            failed = $+1
            print("32X FAIL "..map.." sky "..levelskynum.." expected "..wanted.." global "..globallevelskynum.." initial "..initial)
        end
    end
    if t == #heights then
        print("32X sky "..map.." failures = "..failed)
    else
        camera.z = heights[t+1]-camera.height/2
    end
end)
