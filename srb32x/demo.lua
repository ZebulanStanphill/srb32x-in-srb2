-- The converter prepends the recorded player and view positions at 35 Hz
-- with pose, homing flag and optional action sound in fields 10-12,
-- the objects each recording destroys or collects, with the 35 Hz tic
-- that first shows the result: {tic, type, x, y, z, points}, and each
-- robot's path: {type, {tic, x, y, z, angle, ...}} with a row per move.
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

-- The host player is snapped to the captured route, but its own contacts
-- and enemy positions differ slightly from the cartridge's. The recorded
-- results replace those contacts: each event destroys or collects the
-- nearest matching object, at the cartridge's tic and position.
local scripted = false
local function nearest(kind,x,y,z)
    local best,distance = nil,128*FRACUNIT
    for mo in mobjs.iterate() do
        if mo.type == kind and mo.health > 0 then
            local d = P_AproxDistance(mo.x-x,mo.y-y)+abs(mo.z-z)/4
            if d < distance then best,distance = mo,d end
        end
    end
    return best
end
-- p_inter.c P_KillMobj pays 100, 200, 500 and 1000 points along a chain.
local chain = {[100]=0,[200]=1,[500]=2,[1000]=3}
local function replayEvents(p,mo,list)
    for _,e in ipairs(list) do
        if e[1] > leveltime then break end
        if e[1] == leveltime then
            local F = FRACUNIT
            local x,y,z = e[3]*F,e[4]*F,e[5]*F
            local target = nearest(e[2],x,y,z)
            if not target then
            elseif target.flags & MF_ENEMY then
                -- Burst where the cartridge's robot was hit.
                P_SetOrigin(target,x,y,z)
                if e[6] > 0 then
                    p.scoreadd = chain[e[6]]
                    P_KillMobj(target,mo,mo)
                else
                    P_KillMobj(target)
                end
            else
                scripted = true
                P_TouchSpecialThing(target,mo,false)
                scripted = false
                -- The normal pickup pass has already run this tic.
                x32level.drawPickup(target)
            end
        end
    end
end

-- Robots move like the cartridge's, which chose its own random turns.
-- Pair each path with the host object placed at its start.
local driven = {}
addHook("MapChange",function() driven = {} end)
local function bind(list)
    local F,claimed = FRACUNIT,{}
    driven.bound = true
    for _,r in ipairs(list) do
        local path,best,distance = r[2],nil,64*FRACUNIT
        for mo in mobjs.iterate() do
            if mo.type == r[1] and mo.health > 0 and not claimed[mo] then
                local d = P_AproxDistance(mo.x-path[2]*F,mo.y-path[3]*F)
                if d < distance then best,distance = mo,d end
            end
        end
        if best then
            claimed[best] = true
            driven[#driven+1] = {mo=best,path=path,at=1}
        end
    end
end
local function drive()
    local F = FRACUNIT
    for _,d in ipairs(driven) do
        local mo,path = d.mo,d.path
        if mo.valid and mo.health > 0 then
            while path[d.at+5] and path[d.at+5] <= leveltime do d.at = $+5 end
            P_MoveOrigin(mo,path[d.at+1]*F,path[d.at+2]*F,path[d.at+3]*F)
            mo.angle = path[d.at+4]<<16
        end
    end
end

addHook("PostThinkFrame",function()
    local track = watching()
    if not track then return end
    local p = displayplayer
    local mo = p.mo
    local row = track[min(leveltime+1,#track)]
    if not mo or not mo.valid then return end
    -- Keep game objects and contacts live. Correct accumulated drift from
    -- different camera, collision and movement ticks only during playback.
    local F = FRACUNIT
    P_MoveOrigin(mo,row[1]*F,row[2]*F,row[3]*F)
    -- A live spring contact can snap the replay to the top of the spring
    -- during P_MoveOrigin. Keep the contact and restore the captured height.
    if mo.z != row[3]*F then mo.z = row[3]*F end
    p.drawangle = row[4]<<16
    -- Without the character pack, SRB2 plays the recordings with its
    -- default character. It follows the same route in its own frames.
    local own = mo.skin == "sonic32x" and rawget(_G,"x32sonic")
    for i=#animations,1,-1 do
        local anim = animations[i]
        if row[10] >= anim[1] then
            local frame = row[10]-anim[1]
            -- The standing pose has one frame. SRB2 2.2.15 cannot look up
            -- sprite2 0 through skin.sprites, which takes 0 for a field name.
            if not own and anim[2] != SPR2_STND then
                -- Skip a pose the character lacks.
                local frames = skins[mo.skin].sprites[anim[2]].numframes
                if frames > 0 then frame = frame%frames else frame = nil end
            end
            if frame != nil then
                mo.sprite2 = anim[2]
                mo.frame = frame
            end
            break
        end
    end
    if own then
        local sound = row[12]
        if sound then S_StartSound(mo,sound == sfx_ngskid and own.missSound or sound) end
        -- A spring can pass between two samples without a host contact.
        -- Keep a real contact's sound when it already fired.
        if row[10] == 31 and track[leveltime][10] != 31 then
            local spring = mobjinfo[MT_YELLOWSPRING].painsound
            if not S_IdPlaying(spring) then S_StartSound(mo,spring) end
        end
    else
        if row[12] == sfx_thok then S_StartSound(mo,sfx_thok) end
        if row[11] == 1 then P_SpawnGhostMobj(mo) end
    end
    if not driven.bound then bind(robots[G_BuildMapName(gamemap)]) end
    drive()
    replayEvents(p,mo,events[G_BuildMapName(gamemap)])
    P_TeleportCameraMove(camera,row[5]*F,row[6]*F,row[7]*F-camera.height/2)
    camera.angle,camera.aiming = row[8]<<16,row[9]<<16
    camera.momx,camera.momy,camera.momz = 0,0,0
end)

-- Replay the captured actions once, even where SRB2 would jump a tic
-- later, miss the floor or home toward a differently placed target.
addHook("PreThinkFrame",function()
    local track = watching()
    if not track then return end
    local p = displayplayer
    if not (p.mo and p.mo.valid) then return end
    -- The recordings never skid or splash (no MT_DUST or MT_SPLISH spawn in
    -- the capture), and the host's motion would trigger both: player.lua
    -- skips them for a replay.
    p.mo.x32replay = true
    local sonic = p.mo.skin == "sonic32x" and rawget(_G,"x32sonic")
    if sonic then
        p.cmd.buttons = $ & ~(BT_JUMP|BT_SPIN)
        local row = track[leveltime+1]
        if row and row[11] == 1 then sonic.afterimage(p) end
    elseif not P_IsObjectOnGround(p.mo) then
        p.cmd.buttons = $ & ~BT_JUMP
    end
end)

hud.add(function(v)
    local track = watching()
    if track and #track-leveltime < TICRATE then
        v.fadeScreen(31,10-(#track-leveltime)*10/TICRATE)
    end
end,"game")

-- None of the three recordings enters a pain state. A differently timed
-- enemy contact in the host engine must not interrupt a recorded run, or
-- destroy or collect anything the recording does not.
addHook("ShouldDamage",function(mo)
    if watching() and mo == displayplayer.mo then return false end
end,MT_PLAYER)
addHook("PlayerCanDamage",function(p)
    if watching() and p == displayplayer then return false end
end)
local recorded = {MT_RING,MT_FLINGRING,MT_TOKEN,MT_BLUESPHERE}
addHook("TouchSpecial",function(special,toucher)
    if scripted or not watching() or toucher != displayplayer.mo then return end
    if special.flags & (MF_ENEMY|MF_BOSS|MF_MONITOR) then return true end
    for _,kind in ipairs(recorded) do
        if special.type == kind then return true end
    end
end)
