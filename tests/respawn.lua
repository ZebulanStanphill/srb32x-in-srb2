-- Load after the pack on MAPX1. leveltime restarts with each map load,
-- including the reload after a death, while fields on player_t carry over.
-- Get hurt, then change maps inside the pickup lockout, change maps in
-- the middle of the pain hop and die inside the lockout. After each load
-- a ring at the player must be taken on the first tics. 32X Sonic's own
-- lockout must still refuse it straight after the first landing; other
-- characters follow SRB2's P_CanPickupItem (p_inter.c:150-166) throughout,
-- and only 32X Sonic's lost rings take the cartridge's scatter (objects.lua).
local failures = 0
local skin
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL respawn "..G_BuildMapName(gamemap).." "..leveltime.." "..label)
    end
end

-- Touch a fresh ring as SRB2's collision would and report whether it counted.
local function touch(p)
    local mo = p.mo
    local allowed = P_CanPickupItem(p,false)
    local ring = P_SpawnMobj(mo.x,mo.y,mo.z,MT_RING)
    local before = p.rings
    P_TouchSpecialThing(ring,mo,false)
    local taken = p.rings > before
    if ring.valid and not taken then P_RemoveMobj(ring) end
    if skin != "sonic32x" then check(taken == allowed,"stock pickup differs from P_CanPickupItem") end
    return taken
end

local function hurt(p)
    p.rings = 5
    P_DamageMobj(p.mo,nil,nil,1)
    check(P_PlayerInPain(p),"no pain")
end

local stage,loads,mark,fresh = "start",{},nil,false
local lastMap,lastTic

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or not p.mo.valid or gamestate != GS_LEVEL then return end
    local mo,t,map = p.mo,leveltime,G_BuildMapName(gamemap)
    skin = mo.skin
    -- A new load, counted from its first thinker tic. P_SetupLevel runs
    -- two of those before MapLoad.
    if map != lastMap or t < lastTic then
        loads[map] = (loads[map] or 0)+1
        -- Count from 1: BLUA treats 0 as false.
        fresh = stage != "start" and 1
    end
    lastMap,lastTic = map,t
    if p.playerstate != PST_LIVE then return end
    -- Every live tic up to leveltime 3 of every load after the first.
    if fresh and t <= 3 then
        fresh = $+1
        check(touch(p),"ring refused at tic "..t.." of "..map.." after "..stage)
        return
    elseif fresh then
        check(fresh > 4,"only "..(fresh-1).." checks")
        print("32X respawn "..map.." after "..stage.." checked")
        fresh = false
    end
    if map == "MAPX1" and stage == "start" then
        -- Late in the map, so that the landing tic is far past the next
        -- map's opening tics.
        if t == 150 then hurt(p) mark = nil end
        if t <= 150 or P_PlayerInPain(p) then return end
        mark = (mark or 0)+1
        if mark < 3 then return end
        local taken = touch(p)
        if skin == "sonic32x" then check(not taken,"lockout missing after landing") end
        -- Only 32X Sonic's rings scatter in the cartridge's pattern.
        local spilled = 0
        for ring in mobjs.iterate() do
            if ring.type == MT_FLINGRING then
                spilled = $+1
                check(not ring.x32spill == (skin != "sonic32x"),"ring scatter for "..skin)
            end
        end
        check(spilled == 5,spilled.." rings scattered")
        stage,fresh = "a map change inside the lockout",false
        COM_BufInsertText(p,"map MAPX5")
    elseif map == "MAPX5" and stage == "a map change inside the lockout" then
        if t == 60 then hurt(p) mark = 0 end
        if mark == nil or t <= 60 then return end
        mark = $+1
        if mark == 3 then
            check(P_PlayerInPain(p),"pain ended early")
            stage,mark,fresh = "a map change in pain",nil,false
            COM_BufInsertText(p,"map MAPX4")
        end
    elseif map == "MAPX4" and stage == "a map change in pain" then
        if t == 60 then hurt(p) mark = nil end
        if t <= 60 or P_PlayerInPain(p) then return end
        mark = (mark or 0)+1
        if mark < 3 then return end
        stage,fresh = "a death inside the lockout",false
        P_DamageMobj(mo,nil,nil,1,DMG_INSTAKILL)
    elseif stage == "a death inside the lockout" then
        check(map == "MAPX4" and loads.MAPX4 == 2,"no reload after death")
        stage = "done"
        print("32X respawn "..skin.." failures = "..failures)
    end
end)
