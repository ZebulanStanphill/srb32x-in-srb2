-- Six sessions in one home directory, driven through SRB2's own menus
-- without cheats. The runner prepends `local phase` and loads
-- tools/preload.c, which types the keys this script writes to
-- luafiles/keys.txt.
-- locked:   1 Player -> the item below Start Game. Record Attack is still
--           hidden, so that is the Tutorial.
-- unlock:   A new game in slot 3. Leave Greenflower 1 for Greenflower 3,
--           clear it and quit in Techno Hill 1. The pack's Record Attack
--           unlock asks for a Greenflower 3 clear.
-- music:    1 Player -> Record Attack, then Escape back to the title menus,
--           checking that _recat redirects to 32RECA with its expected loop
--           point and returns cleanly to 32NTRO.
-- marathon: 1 Player -> Marathon Run, then Escape back to the title menus,
--           checking that spec8 redirects to 32SPC8 with its expected loop
--           point and returns cleanly to 32NTRO.
-- sonic32x: 1 Player -> Record Attack. Choose 32X Sonic and the first
--           listed act after SRB2's Greenflower 1, which this game data
--           has not visited. Clear it and quit in the intermission.
-- sonic:    The same with stock Sonic.
-- The runner checks the replays SRB2 records.
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL records "..phase.." "..G_BuildMapName(gamemap).." "..label)
    end
end

local ATTACK = "enter enter down enter "
local MARATHON = "enter enter down down enter "
local menus = {
    locked = "enter enter down enter n",
    unlock = "enter enter enter right right enter up enter",
    music = ATTACK.."1200 escape 800 escape",
    marathon = MARATHON.."1200 escape 800 escape",
    -- Start is selected. Up to Character, left wraps to the last skin,
    -- up to Level Select, right to the next listed map, down to Start.
    sonic32x = ATTACK.."up left up right down down enter",
    sonic = ATTACK.."up up right down down enter",
}
local title, ticks, map, quitting = 0, nil, nil, false
local music_target = phase == "marathon" and "32SPC8" or "32RECA"
local music_expected_loop = phase == "marathon" and 17200 or 16633
local is_music_phase = phase == "music" or phase == "marathon"
local saw_track, track_pos, track_loop, saw_return = false, 0, -1, false

if is_music_phase then
    -- Record Attack and Marathon Run enter GS_TIMEATTACK where ThinkFrame
    -- does not run; SRB2 keeps requesting _recat/spec8 while the screen is
    -- open, so sample the redirected track here and check 32NTRO after Escape.
    addHook("MusicChange", function()
        if S_MusicName():upper() == music_target then
            saw_track = true
            track_loop = S_GetMusicLoopPoint()
            track_pos = max(track_pos, S_GetMusicPosition())
        end
    end)
end

local function quit()
    if quitting then return end
    quitting = true
    if is_music_phase then
        check(saw_track, "never entered "..music_target.." on "..phase)
        check(abs(track_loop - music_expected_loop) <= 5, music_target.." loop point "..tostring(track_loop))
        check(track_pos > 0, music_target.." did not advance")
        check(saw_return, "never returned to 32NTRO on Escape")
        print("32X records "..phase.." loop "..tostring(track_loop).." pos "..tostring(track_pos))
    end
    print("32X records "..phase.." failures = "..failures)
    COM_BufInsertText(nil,"quit")
end

addHook("MapLoad",function()
    if quitting or gamestate != GS_LEVEL then return end
    map = G_BuildMapName(gamemap)
    if map == "MAPXT" then return end
    local p = consoleplayer
    local skin = p and p.mo and p.mo.skin or "none"
    print("32X records "..phase.." map "..map.." "..skin.." attacking "..tostring(modeattacking))
    ticks = 0
    if phase == "locked" then
        check(map == G_BuildMapName(tutorialmap) and not modeattacking,"not the Tutorial")
        quit()
    elseif phase == "unlock" then
        check(not modeattacking and skin == "sonic32x","a new game")
        if map == "MAPX4" then quit()
        elseif map != "MAPX1" and map != "MAPX3" then
            check(false,"unexpected map")
            quit()
        end
    else
        check(map == "MAPX1" and modeattacking and skin == phase,"Record Attack")
        if map != "MAPX1" then quit() end
    end
end)

addHook("IntermissionThinker",function()
    if phase == "sonic32x" or phase == "sonic" then
        check(modeattacking,"intermission")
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
        elseif is_music_phase and title > 70 then
            local name = S_MusicName():upper()
            if name == music_target then
                saw_track = true
                track_loop = S_GetMusicLoopPoint()
                track_pos = max(track_pos, S_GetMusicPosition())
            elseif saw_track and name == "32NTRO" then
                saw_return = true
                quit()
            end
            if title > 900 then quit() end
        elseif title > 1400 then
            check(false,"the menus never started a game")
            quit()
        end
        return
    end
    local p = consoleplayer
    if quitting or not p or not p.mo or gamestate != GS_LEVEL or ticks == nil then return end
    ticks = $+1
    if ticks == 10 then
        if phase == "unlock" and map == "MAPX1" then
            G_SetCustomExitVars(spstage_start+2,1)
            G_ExitLevel()
        elseif map == "MAPX1" or map == "MAPX3" then
            P_DoPlayerExit(p,true)
        end
    end
    check(ticks < 1200,"the act never ended")
    if ticks >= 1200 then quit() end
end)
