-- The converter supplies the special-200 lines from the two Greenflower maps.
local F = FRACUNIT
freeslot("SPR_XMWN","S_XMBROWN","MT_XMBROWN")
states[S_XMBROWN] = {sprite=SPR_XMWN,frame=A,tics=-1}
mobjinfo[MT_XMBROWN] = {
    spawnstate=S_XMBROWN, spawnhealth=1000,
    radius=16*F, height=56*F, flags=MF_NOBLOCKMAP
}

-- The cartridge sets clearedGame at the start of the credits and retains
-- it until power-off. Also recognize SRB2's completed save slots.
local cleared = false
local map, used, started
addHook("MapLoad",function()
    map = G_BuildMapName(gamemap)
    if map == "MAPXC" then cleared = true end
    used,started = {},nil
end)

addHook("NetVars",function(net)
    cleared,map,used,started = net(cleared),net(map),net(used),net(started)
end)

addHook("MobjLineCollide",function(mo,line)
    local walls = contacts[map]
    if not walls or not walls[#line] or used[#line] or gamestate != GS_LEVEL then return end
    if not mo.player or mo.player.spectator or not mo.health then return end
    used[#line] = true
    if map == "MAPX1" then
        if not (cleared or (not multiplayer and gamecomplete)) then return end
        local visitor = P_SpawnMobj(1680*F,4352*F,768*F,MT_XMBROWN)
        -- 32X Sonic's camera turns toward it as toward a boss (camera.lua).
        local sonic = rawget(_G,"x32sonic")
        if sonic then sonic.focus(visitor) end
    end
    started = leveltime
end,MT_PLAYER)

addHook("ThinkFrame",function()
    if started == nil or map != "MAPX1" or leveltime-started < 5*TICRATE then return end
    started = nil
    -- A queued special stage would take precedence over the direct warp.
    token = 0
    G_ExitLevel(x32level.map("act",7),1)
end)

hud.add(function(v)
    if started == nil then return end
    local seconds = (leveltime-started)/TICRATE
    if map == "MAPX1" and seconds < 5 then
        local patch = v.cachePatch("X32MSG"..(seconds+1))
        v.draw(160-patch.width/2,100,patch)
    elseif map == "MAPX2" and seconds < 4 then
        -- Keep the hint just above SRB2’s score counter.
        v.draw(8,1,v.cachePatch("X32MSG6"),V_SNAPTOTOP|V_SNAPTOLEFT)
    end
end,"game")
