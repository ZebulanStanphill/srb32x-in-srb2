-- The converter supplies the normal sky, first composite, vertical step
-- in map units, inclusive band limits and, with lightning, the first of
-- four flash sets (see world.lua). SRB2 shares one sky between views.
addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL or isdedicatedserver or not displayplayer then return end
    local plan = skies[G_BuildMapName(gamemap)]
    if not plan then return end
    local base,first,step,low,high,flash = unpack(plan)
    local last = first+high-low
    if flash then last = flash+4*(high-low+1)-1 end
    if levelskynum != base and (levelskynum < first or levelskynum > last) then return end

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
    local lit = flash and rawget(_G,"x32skyflash")
    if lit then id = $-first+flash+(lit-1)*(high-low+1) end
    if levelskynum != id then P_SetupLevelSky(id,consoleplayer) end
end)
