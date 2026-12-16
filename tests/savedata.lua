-- Two sessions in one home directory, driven through SRB2's own menus.
-- The runner prepends `local phase`, starts SRB2 without cheats or +map
-- and loads tools/preload.c, which types the keys this script writes to
-- luafiles/keys.txt.
-- new:  1 Player -> Start Game -> slot 3 -> 32X Sonic. Pick up the
--       Greenflower 1 token and exit, clear the special stage, quit in Act 2.
-- load: The same menus load slot 3. Check the restored state, clear
--       Greenflower 2 and quit in Act 3.
-- The runner reads srb32x3.ssg after each session.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL savedata "..phase.." "..G_BuildMapName(gamemap).." "..label)
    end
end

local SLOT3 = "right right enter"
local menus = {new="enter enter enter "..SLOT3.." up enter", load="enter enter enter "..SLOT3}
local finish = {new="MAPX2", load="MAPX3"}
local title,ticks,map,tallied,quitting,resumed = 0
local done = false

local function state(p)
    return "lives "..p.lives.." score "..p.score.." emeralds "..emeralds
end

local function quit()
    if quitting then return end
    quitting = true
    print("32X savedata failures = "..failures)
    COM_BufInsertText(nil,"quit")
end

addHook("MapLoad",function()
    map,tallied = G_BuildMapName(gamemap),false
    if done or gamestate != GS_LEVEL or map == "MAPXT" then return end
    local p = consoleplayer
    check(p and p.mo and p.mo.skin == "sonic32x","skin "..(p and p.mo and p.mo.skin or "none"))
    check(not multiplayer and not modeattacking,"not a single-player game")
    if phase == "new" and map == "MAPX1" then
        print("32X savedata new "..map.." "..p.mo.skin.." "..state(p))
    elseif phase == "load" and map == "MAPX2" and not resumed then
        resumed = true
        print("32X savedata loaded "..map.." "..p.mo.skin.." "..state(p))
    elseif map == finish[phase] then
        print("32X savedata reached "..map.." "..state(p))
        done = true
    elseif not (phase == "new" and map == "MAPY0") then
        check(false,"unexpected map")
    end
    ticks = 0
end)

-- G_DoCompleted saves after Y_StartIntermission has added the tally and
-- before the first intermission tic.
addHook("IntermissionThinker",function()
    if tallied or not consoleplayer then return end
    tallied = true
    print("32X savedata saved "..map.." "..state(consoleplayer))
end)

addHook("ThinkFrame",function()
    if gamestate == GS_TITLESCREEN or titlemapinaction then
        title = $+1
        if title == 70 then
            local file = io.openlocal("keys.txt","w")
            file:write(menus[phase].." end\n")
            file:close()
        elseif title > 1400 then
            check(false,"the menus never started a game")
            quit()
        end
        return
    end
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL or ticks == nil then return end
    ticks = $+1
    local mo = p.mo
    if done then
        if ticks == 10 then quit() end
    elseif map == "MAPX1" then
        if ticks == 7 then
            -- Collect the real token.
            P_SetOrigin(mo,2752*F,5984*F,444*F)
            mo.momx,mo.momy,mo.momz = 0,0,0
        elseif ticks == 10 then
            check(token == 1,"token pickup")
            -- Distinctive values that a reset slot would not have.
            p.lives = 6
            P_AddPlayerScore(p,4560)
            P_DoPlayerExit(p)
        end
    elseif map == "MAPY0" and ticks == 5 then
        p.spheres = 99
        for sphere in mobjs.iterate() do
            if sphere.type == MT_BLUESPHERE and sphere.health then
                P_SetOrigin(mo,sphere.x,sphere.y,sphere.z)
                break
            end
        end
    elseif phase == "load" and map == "MAPX2" and ticks == 10 then
        p.lives = $+1
        P_DoPlayerExit(p)
    end
    check(ticks < 1200,"the act never ended")
    if ticks >= 1200 then quit() end
end)
