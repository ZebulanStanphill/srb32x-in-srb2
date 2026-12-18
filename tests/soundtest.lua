-- Four sessions in one home directory, driven through SRB2's own menus
-- without cheats. The runner prepends `local phase` and `local count`, the
-- number of Sound Test entries to play, and loads tools/preload.c, which
-- types the keys this script writes to luafiles/keys.txt.
-- unlock: A new game in slot 3. Leave Greenflower 1 for Techno Hill 3 and
--         clear it, which unlocks the pack's Sound Test, then quit as the
--         credits cards load.
-- locked: Extras -> Sound Test. Up from the first entry wraps to the last,
--         so each Up and Enter plays the entry above, from the last one.
--         Castle Eggman 1 is not beaten yet.
-- castle: A new game in slot 4. Leave Greenflower 1 for Castle Eggman 1,
--         clear it and quit as the next map loads.
-- open:   The Sound Test again.
-- Lua cannot read the Sound Test, so the script prints each song that
-- starts, and the runner checks them against the pack's MUSICDEF. Opening
-- the Sound Test stops the title song (m_menu.c menupres musstop), and a
-- locked entry stops the music (M_HandleSoundTest). Both print as -.
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL soundtest "..phase.." "..G_BuildMapName(gamemap).." "..label)
    end
end

local LISTEN = "enter down down enter down enter "..string.rep("up enter ",count)
local menus = {
    unlock = "enter enter enter right right enter up enter",
    locked = LISTEN,
    castle = "enter enter enter right right right enter up enter",
    open = LISTEN,
}
-- The act each new game skips to from Greenflower 1, and clears.
local target = {unlock = 6, castle = 7}
local title, ticks, map, quitting = 0, nil, nil, false
local song, played = nil, {}

local function quit()
    if quitting then return end
    quitting = true
    if not target[phase] then
        print("32X soundtest "..phase.." played "..table.concat(played," "))
    end
    print("32X soundtest "..phase.." failures = "..failures)
    COM_BufInsertText(nil,"quit")
end

local function act(n) return rawget(_G,"x32level").map("act",n) end

addHook("MapLoad",function()
    if quitting or gamestate != GS_LEVEL then return end
    map = G_BuildMapName(gamemap)
    if map == "MAPXT" then return end
    local p = consoleplayer
    print("32X soundtest "..phase.." map "..map)
    ticks = 0
    check(target[phase] and not modeattacking,"not a new game")
    if not target[phase] or gamemap != act(1) and gamemap != act(target[phase]) then
        -- The clear went on as usual, so the game data has it.
        check(map == "MAPXC" or not target[phase],"unexpected map")
        quit()
    end
end)

addHook("ThinkFrame",function()
    if gamestate == GS_TITLESCREEN or titlemapinaction then
        title = $+1
        if title == 70 then
            local file = io.openlocal("keys.txt","w")
            file:write(menus[phase].." end\n")
            file:close()
            song = S_MusicName():lower()
        elseif title > 70 and not target[phase] then
            local name = S_MusicName():lower()
            if name != song then
                song = name
                played[#played+1] = name != "" and name or "-"
                if #played == count+1 then quit() end
            end
        end
        if title > 2100 then
            check(false,"the menus never finished")
            quit()
        end
        return
    end
    local p = consoleplayer
    if quitting or not p or not p.mo or gamestate != GS_LEVEL or ticks == nil then return end
    ticks = $+1
    if ticks == 10 then
        if gamemap == act(1) then
            G_SetCustomExitVars(act(target[phase]),1)
            G_ExitLevel()
        else
            -- A finished player marks the act beaten in the client's game
            -- data (g_game.c G_UpdateVisited).
            P_DoPlayerExit(p,true)
        end
    end
    check(ticks < 1200,"the act never ended")
    if ticks >= 1200 then quit() end
end)
