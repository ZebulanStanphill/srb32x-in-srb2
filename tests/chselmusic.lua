-- Navigate from the title screen into Character Select and back through the
-- real SRB2 menus, verifying that _chsel redirects to 32CHSL with its expected
-- loop point and returns cleanly to 32NTRO on Escape.
local failures = 0
local function check(ok, label)
    if not ok then
        failures = $+1
        print("32X FAIL chselmusic "..label)
    end
end

local title, saw_chsel, chsel_pos, chsel_loop, saw_return, quitting = 0, false, 0, -1, false, false

local function quit()
    if quitting then return end
    quitting = true
    check(saw_chsel, "never entered 32CHSL on Character Select")
    check(abs(chsel_loop - 1453) <= 5, "32CHSL loop point "..tostring(chsel_loop))
    check(chsel_pos > 0, "32CHSL did not advance")
    check(saw_return, "never returned to 32NTRO on Escape")
    print("32X chselmusic loop "..tostring(chsel_loop).." pos "..tostring(chsel_pos))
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
    if name == "32CHSL" then
        saw_chsel = true
        chsel_loop = S_GetMusicLoopPoint()
        chsel_pos = max(chsel_pos, S_GetMusicPosition())
    elseif saw_chsel and name == "32NTRO" then
        saw_return = true
        quit()
    end
    if title > 900 then
        quit()
    end
end)
