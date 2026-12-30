-- Navigate from the title screen into Character Select and back through the
-- real SRB2 menus, verifying that _chsel redirects to 32CHSL with its expected
-- loop point and returns cleanly to 32NTRO on Escape, then also verify that
-- _nitat redirects to 32NITA on the title screen with its expected loop point.
local failures = 0
local function check(ok, label)
    if not ok then
        failures = $+1
        print("32X FAIL chselmusic "..label)
    end
end

local title, saw_chsel, chsel_pos, chsel_loop, saw_return = 0, false, 0, -1, false
local asked_nitat, saw_nitat, nitat_pos, nitat_loop, nitat_ticks, quitting = false, false, 0, -1, 0, false

local function quit()
    if quitting then return end
    quitting = true
    check(saw_chsel, "never entered 32CHSL on Character Select")
    check(abs(chsel_loop - 1453) <= 5, "32CHSL loop point "..tostring(chsel_loop))
    check(chsel_pos > 0, "32CHSL did not advance")
    check(saw_return, "never returned to 32NTRO on Escape")
    check(saw_nitat, "never entered 32NITA on _nitat")
    check(abs(nitat_loop - 2667) <= 5, "32NITA loop point "..tostring(nitat_loop))
    check(nitat_pos > 0, "32NITA did not advance")
    print("32X chselmusic loop "..tostring(chsel_loop).." pos "..tostring(chsel_pos)
        .." nitat_loop "..tostring(nitat_loop).." nitat_pos "..tostring(nitat_pos))
    print("32X chselmusic failures = "..failures)
    COM_BufInsertText(nil, "quit")
end

addHook("ThinkFrame", function()
    if quitting or not (gamestate == GS_TITLESCREEN or titlemapinaction) then return end
    title = $+1
    if title == 70 then
        local file = io.openlocal("keys.txt", "w")
        file:write("enter enter enter right enter 1200 escape 800 escape end\n")
        file:close()
        return
    end
    local name = S_MusicName():upper()
    if not saw_return then
        if name == "32CHSL" then
            saw_chsel = true
            chsel_loop = S_GetMusicLoopPoint()
            chsel_pos = max(chsel_pos, S_GetMusicPosition())
        elseif saw_chsel and name == "32NTRO" then
            saw_return = true
            asked_nitat = true
            S_ChangeMusic("_nitat", true)
        end
    elseif asked_nitat then
        nitat_ticks = $+1
        if name == "32NITA" then
            saw_nitat = true
            nitat_loop = S_GetMusicLoopPoint()
            nitat_pos = max(nitat_pos, S_GetMusicPosition())
            if nitat_pos > 0 and nitat_ticks >= 10 then
                quit()
            end
        elseif nitat_ticks > 60 then
            quit()
        end
    end
    if title > 900 then
        quit()
    end
end)
