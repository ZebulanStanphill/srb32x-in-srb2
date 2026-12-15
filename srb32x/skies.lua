-- The converter supplies the normal sky, first composite, vertical step
-- in map units and inclusive band limits. SRB2 shares one sky between views.
addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL or isdedicatedserver or not displayplayer then return end
    local plan = skies[G_BuildMapName(gamemap)]
    if not plan then return end
    local base,first,step,low,high = unpack(plan)
    if levelskynum != base and (levelskynum < first or levelskynum > first+high-low) then return end

    -- Match R_SetupFrame, after the chase camera and demo update.
    local p = displayplayer
    local z
    if p.awayviewtics and p.awayviewmobj and p.awayviewmobj.valid then
        z = p.awayviewmobj.z + 20*FRACUNIT
    elseif camera.chase and not p.spectator then
        z = camera.z + camera.height/2
    else
        z = p.viewz
    end
    -- Lua division truncates toward zero. The scroll counters round down.
    step = $*FRACUNIT
    local band = z < 0 and -1-((-1-z)/step) or z/step
    local id = first+max(low,min(high,band))-low
    if levelskynum != id then P_SetupLevelSky(id,consoleplayer) end
end)
