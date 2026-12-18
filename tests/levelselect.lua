-- Three sessions in one home directory for each route to Castle Eggman,
-- driven through SRB2's own menus without cheats or +map. The runner
-- prepends `local phase` and `local route` and loads tools/preload.c,
-- which types the keys this script writes to luafiles/keys.txt.
-- locked: A new game in slot 3. Leave Greenflower 1 for Techno Hill 3 and
--         clear it without emeralds, which ends in the credits and unlocks
--         the Level Select. Back at the title, walk Extras -> Level Select.
-- route:  house: load the completed slot 3, whose level select must still
--         list Greenflower 1, and take the Act 1 shortcut to Castle Eggman.
--         emeralds: a new game in slot 1. Take a token from Greenflower 1
--         into the first special stage, then clear Techno Hill 3 with all
--         six emeralds, which leads to Castle Eggman.
-- after:  Walk the Level Select again.
-- The walk presses Enter twice on each row (m_menu.c M_HandleLevelPlatter).
-- An available map opens the character select and starts, the script
-- returns to the title with exitgame, and the reopened Level Select puts
-- the cursor back on that map's row (M_PrepareLevelPlatter). A locked map
-- ignores Enter. The walk must find exactly the pack's nine rows, open or
-- locked as the game data allows, and no SRB2 map, then wrap around to
-- the first.
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL levelselect "..phase.." "..route.." "..label)
    end
end

local ROWS = {{"MAPX1","MAPX2","MAPX3"},{"MAPX4","MAPX5","MAPX6"},{"MAPX7"},
    {"MAPY0"},{"MAPY1"},{"MAPY2"},{"MAPY3"},{"MAPY4"},{"MAPY5"}}
local open = {MAPX1=true,MAPX4=true}
if phase == "after" then
    open.MAPX7 = true
    if route == "emeralds" then open.MAPY0 = true end
end

local numbers = {}
local function number(name)
    if numbers[name] == nil then
        for i=1,1035 do
            if G_BuildMapName(i) == name then numbers[name] = i break end
        end
    end
    return numbers[name]
end

local quitting = false
local function quit()
    if quitting then return end
    quitting = true
    print("32X levelselect "..phase.." failures = "..failures)
    COM_BufInsertText(nil,"quit")
end

-- Type keys, then call `after` once they have all reached the menus.
-- preload.c removes the file and spends 330 ms of game time on each key.
local pending, wait, budget
local function send(keys,after)
    local file = io.openlocal("keys.txt","w")
    file:write(keys.." end\n")
    file:close()
    local tics = 0
    for word in keys:gmatch("%S+") do
        tics = $+(tonumber(word) and tonumber(word)*TICRATE/1000 or 14)
    end
    pending,wait,budget = after,nil,tics+20
end
local function typing()
    if not pending then return false end
    if wait == nil then
        local file = io.openlocal("keys.txt","r")
        if file then file:close() return true end
        wait = 0
    end
    wait = $+1
    if wait >= budget then
        local after = pending
        pending = nil
        after()
    end
    return true
end

-- The main menu opens on 1 Player (M_StartControlPanel), and the Extras
-- menu on its last choice (M_SetupNextMenu), Level Select once picked.
local EXTRAS = "enter down down enter down enter"
local REOPEN = "enter down down enter enter"
local seen, walking = {}, false

local function verify()
    print("32X levelselect "..phase.." walk "..table.concat(seen," "))
    local n = #ROWS
    check(seen[1] != "locked" and seen[n+1] == seen[1],"no wrap after "..n.." rows")
    -- The rotation that puts the walk's first row in place.
    local found
    for k=0,n-1 do
        local ok = true
        for i=1,n do
            local row = ROWS[(i+k-1)%n+1]
            local shown = seen[i]
            if open[row[1]] then
                local listed = false
                for _,name in ipairs(row) do listed = $ or name == shown end
                ok = $ and listed
            else
                ok = $ and shown == "locked"
            end
        end
        if ok then found = k break end
    end
    check(found != nil,"rows do not match the pack's nine")
    if found != nil then
        -- What the walk found on each single-map row.
        for r=3,n do
            local shown = seen[(r-1-found+n)%n+1]
            print("32X levelselect "..phase.." "..(shown == "locked" and "closed " or "open ")..ROWS[r][1])
        end
    end
    quit()
end

local probe
local function advance()
    if #seen > #ROWS then verify() else send("down",probe) end
end
probe = function()
    -- The pause covers the character select's entrance.
    send("enter 500 enter",function()
        seen[#seen+1] = "locked"
        advance()
    end)
end

local function menus()
    if phase == "locked" then
        send("enter enter enter right right enter up enter")
    elseif phase == "route" and route == "house" then
        -- The completed slot opens SRB2's 1+2 level select on its first
        -- row, SRB2's Greenflower. Up wraps past the six special stages
        -- and Castle Eggman to the pack's Greenflower, and Enter loads the
        -- slot there (M_LevelSelectWarp).
        send("enter enter enter right right enter up up up up up up up up up enter")
    elseif phase == "route" then
        send("enter enter enter enter up enter")
    else
        walking = true
        send(EXTRAS,probe)
    end
end

local titles, title, ticks, map, leading = 0, nil, nil, nil, false
addHook("MapLoad",function()
    if quitting or gamestate != GS_LEVEL or demoplayback then return end
    map = G_BuildMapName(gamemap)
    if map == "MAPXT" then return end
    ticks = 0
    check(not modeattacking and not multiplayer,"a single-player game")
    if walking then
        pending = nil
        if leading then
            -- credits.lua: a stage without an act before it leads to Act 1.
            print("32X levelselect "..phase.." stage led to "..map)
            check(map == "MAPX1","the stage led to "..map)
            leading = nil
            return
        end
        print("32X levelselect "..phase.." launched "..map)
        seen[#seen+1] = map
        -- Follow the first special stage started from the Level Select.
        if map == "MAPY0" and leading == false then leading = true end
        return
    end
    print("32X levelselect "..phase.." map "..map)
    if phase == "locked" then
        check(map == "MAPX1" or map == "MAPX6" or map == "MAPXC","unexpected map")
    elseif phase == "route" then
        local path = route == "house" and {MAPX1=true} or {MAPX1=true,MAPY0=true,MAPX6=true}
        if map == "MAPX7" then
            print("32X levelselect route reached MAPX7")
            quit()
        elseif not path[map] then
            check(false,"unexpected map")
            quit()
        end
    end
end)

addHook("ThinkFrame",function()
    if quitting then return end
    if gamestate == GS_TITLESCREEN or titlemapinaction then
        if title == nil then
            titles = $+1
            title = 0
        end
        title = $+1
        if typing() then return end
        if title == 70 then
            if walking and #seen > 0 then
                -- Back from a launch: the cursor returns to its row, or
                -- from Greenflower's down to the special stage's.
                send(REOPEN..(leading == nil and seen[#seen] == "MAPY0" and " down down down" or ""),advance)
            elseif phase == "locked" and titles == 2 then
                -- After the evaluation, which counted the clear.
                walking = true
                send(EXTRAS,probe)
            else
                menus()
            end
        elseif title > 2400 then
            check(false,"the menus never finished")
            quit()
        end
        return
    end
    title = nil
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL or ticks == nil or demoplayback then return end
    ticks = $+1
    if walking then
        if leading and ticks == 10 then
            G_ExitLevel()
        elseif not leading and ticks == 3 then
            -- Between tics: COM_BufInsertText would run it inside this one.
            COM_BufAddText(nil,"exitgame")
        end
    elseif phase == "locked" then
        if map == "MAPX1" and ticks == 10 then
            G_SetCustomExitVars(number("MAPX6"),1)
            G_ExitLevel()
        elseif map == "MAPX6" and ticks == 10 then
            check(emeralds == 0,"emeralds "..emeralds)
            P_DoPlayerExit(p)
        elseif map == "MAPXC" and ticks == 5 then
            -- Skip the cards. Enter skips SRB2's credits (credits.lua), and
            -- the evaluation counts the clear that unlocks the Level Select.
            local file = io.openlocal("keys.txt","w")
            file:write("1500 enter end\n")
            file:close()
            G_ExitLevel(nil,1)
        end
    elseif phase == "route" and route == "house" and map == "MAPX1" and ticks == 7 then
        -- Into the Act 1 gate (secrets.lua), open on a completed save.
        check(gamecomplete,"a completed save")
        P_SetOrigin(p.mo,1700*FRACUNIT,4352*FRACUNIT,768*FRACUNIT)
        p.mo.momx,p.mo.momy,p.mo.momz = -10*FRACUNIT,0,0
    elseif phase == "route" and route == "emeralds" then
        if map == "MAPX1" and ticks == 10 then
            token = 1
            P_DoPlayerExit(p)
        elseif map == "MAPY0" and ticks == 10 then
            G_SetCustomExitVars(number("MAPX6"),1)
            G_ExitLevel()
        elseif map == "MAPX6" and ticks == 5 then
            emeralds = 63
        elseif map == "MAPX6" and ticks == 10 then
            P_DoPlayerExit(p)
        end
    end
    check(ticks < 1200,"the act never ended")
    if ticks >= 1200 then quit() end
end)
