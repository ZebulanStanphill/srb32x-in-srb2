-- Load before the pack, in a fresh home directory with no clear recorded.
-- Let the 32X cards run out on MAPXC, then press Enter in SRB2's credits
-- through tools/preload.c. f_finale.c F_CreditResponder ignores it until a
-- clear is counted, so the pack's KeyDown hook must skip to the evaluation,
-- which lasts ten seconds before SRB2 returns to the title.
local last, pressed, done
local function finish(ok,label)
    if done then return end
    done = true
    if not ok then print("32X FAIL creditskip "..label) end
    if ok then print("32X creditskip passed "..label) end
    COM_BufInsertText(nil,"quit")
end

addHook("ThinkFrame",function()
    if done then return end
    if gamestate == GS_TITLESCREEN or titlemapinaction then
        -- Unskipped, SRB2's credits alone scroll for minutes.
        if not pressed then return end
        local seconds = (getTimeMicros()-pressed)/1000000
        finish(seconds >= 9 and seconds < 20,"title after "..seconds.." seconds")
    elseif gamestate == GS_LEVEL and G_BuildMapName(gamemap) == "MAPXC" then
        last = leveltime
        if leveltime == 3693 then
            local file = io.openlocal("keys.txt","w")
            file:write("1500 enter end\n")
            file:close()
        end
    end
end)

addHook("KeyDown",function(key)
    if pressed or key.name != "enter" then return end
    -- The cards last 6,361 frames at 60 Hz (credits.lua), so the first
    -- tic at or past them is 3,711.
    if gamestate != GS_CREDITS or last != 3711 then
        finish(false,"enter in state "..gamestate.." after "..tostring(last).." tics of cards")
        return
    end
    pressed = getTimeMicros()
end)
