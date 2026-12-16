-- The converter prepends the recorded player and view positions at 35 Hz.
-- A native attract replay has a display player but no local console player.
local function watching()
    return gamestate == GS_LEVEL and not multiplayer and not consoleplayer
        and displayplayer and displayplayer.name == "SRB32X Demo"
        and routes[G_BuildMapName(gamemap)]
end

-- Select the original animation without changing the player's physics state.
local animations = {
    {3,SPR2_STND}, {4,SPR2_WAIT}, {6,SPR2_WALK}, {14,SPR2_RUN},
    {21,SPR2_ROLL}, {31,SPR2_SPNG}, {32,SPR2_FALL}
}

addHook("PostThinkFrame",function()
    local track = watching()
    if not track then return end
    local p = displayplayer
    local mo = p.mo
    local row = track[min(leveltime+1,#track)]
    if not mo or not mo.valid or mo.skin != "sonic32x" then return end
    -- Keep game objects and contacts live. Correct accumulated drift from
    -- different camera, collision and movement ticks only during playback.
    local F = FRACUNIT
    P_MoveOrigin(mo,row[1]*F,row[2]*F,row[3]*F)
    -- A live spring contact can snap the replay to the top of the spring
    -- during P_MoveOrigin. Keep the contact and restore the captured height.
    if mo.z != row[3]*F then mo.z = row[3]*F end
    p.drawangle = row[4]<<16
    for i=#animations,1,-1 do
        local anim = animations[i]
        if row[10] >= anim[1] then
            mo.sprite2 = anim[2]
            mo.frame = row[10]-anim[1]
            break
        end
    end
    P_TeleportCameraMove(camera,row[5]*F,row[6]*F,row[7]*F-camera.height/2)
    camera.angle,camera.aiming = row[8]<<16,row[9]<<16
    camera.momx,camera.momy,camera.momz = 0,0,0
end)

hud.add(function(v)
    local track = watching()
    if track and #track-leveltime < TICRATE then
        v.fadeScreen(31,10-(#track-leveltime)*10/TICRATE)
    end
end,"game")

-- None of the three recordings enters a pain state. A differently timed
-- enemy contact in the host engine must not interrupt a recorded run.
addHook("ShouldDamage",function(mo)
    if watching() and mo == displayplayer.mo then return false end
end,MT_PLAYER)
