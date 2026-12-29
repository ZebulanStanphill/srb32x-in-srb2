-- Verify that entering the Continue screen from a converted 32X map plays
-- 32CONT (and advances playback), while entering it from vanilla MAP01 keeps
-- SRB2's native _CONTI untouched.
local failures = 0
local function check(ok, label)
    if not ok then
        failures = $+1
        print("32X FAIL contimusic "..label)
    end
end

local step, ticks, x1_pos = 0, 0, 0

COM_AddCommand("x32checkconti", function()
    step = $+1
    local name = S_MusicName():upper()
    if step == 1 then
        check(gamestate == GS_CONTINUING, "MAPX1 gamestate "..tostring(gamestate))
        check(name == "32CONT", "MAPX1 continue played "..name)
        x1_pos = S_GetMusicPosition()
        check(x1_pos > 0, "32CONT playback position "..tostring(x1_pos))
    elseif step == 2 then
        check(gamestate == GS_CONTINUING, "MAP01 gamestate "..tostring(gamestate))
        check(name == "_CONTI", "MAP01 continue played "..name)
        print("32X contimusic x1_pos "..tostring(x1_pos))
        print("32X contimusic failures = "..failures)
    end
end)

addHook("MapLoad", function()
    ticks = 0
end)

addHook("ThinkFrame", function()
    if gamestate != GS_LEVEL then return end
    ticks = $+1
    local p = consoleplayer
    if not p or not p.mo then return end
    if ticks == 5 then
        p.lives = 1
        p.continues = 1
        P_KillMobj(p.mo)
    elseif p.playerstate == PST_DEAD and p.deadtimer < 3*TICRATE then
        p.deadtimer = 3*TICRATE
    end
end)
