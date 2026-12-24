-- The runner loads a second add-on with ordinary rooms in 32X slots.
-- No room should inherit a cutscene, sector indices or other map data.
addHook("PreThinkFrame",function()
    if leveltime == 5 then emeralds,token = 63,1 end
end)
addHook("PlayerThink",function(p)
    if leveltime == 5 and p.pflags & PF_FULLSTASIS then
        print("32X FAIL replacement froze "..G_BuildMapName(gamemap))
    end
end)
addHook("PostThinkFrame",function()
    if leveltime != 6 or x32level.act(1) then return end
    local map = G_BuildMapName(gamemap)
    if x32level.which() != nil then
        print("32X FAIL original header "..map)
    end
    if token != 1 then print("32X FAIL replacement token "..map) end
    print("32X replacement "..map)
end)

-- Visiting the replacement XC must not count as completing the campaign.
local hit = false
addHook("MobjLineCollide",function(mo,line)
    if #line == 1110 then hit = true end
end,MT_PLAYER)
addHook("MobjSpawn",function()
    print("32X FAIL replacement unlocked visitor")
end,MT_XMBROWN)
addHook("ThinkFrame",function()
    if not x32level.act(1) then return end
    if leveltime == 7 then
        local mo = consoleplayer.mo
        P_SetOrigin(mo,1700*FRACUNIT,4352*FRACUNIT,768*FRACUNIT)
        mo.momx,mo.momy,mo.momz = -10*FRACUNIT,0,0
    elseif leveltime == 20 and hit then
        print("32X replacement secret checked")
    end
end)
