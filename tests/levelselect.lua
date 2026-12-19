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
-- The walk presses Enter twice in each column of a row, moving right along
-- it, then down and back left to the first column of the next row
-- (m_menu.c M_HandleLevelPlatter keeps the column on a new row). An
-- available map opens the character select and starts, the script returns
-- to the title with exitgame, and the reopened Level Select puts the
-- cursor back on that map (M_PrepareLevelPlatter). A locked map or an
-- empty column ignores Enter. A Greenflower or Techno Hill act that starts
-- ends its row's walk: the zone's other acts are open alike, and each
-- start takes a while. The walk must find exactly the pack's five rows,
-- each map open or locked as the game data allows, and no SRB2 map, then
-- wrap around to the first.
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL levelselect "..phase.." "..route.." "..label)
    end
end

-- The six special stages share one heading, three to a row.
local ROWS = {{"MAPX1","MAPX2","MAPX3"},{"MAPX4","MAPX5","MAPX6"},{"MAPX7"},
    {"MAPY0","MAPY1","MAPY2"},{"MAPY3","MAPY4","MAPY5"}}
-- Greenflower and Techno Hill, open from the start.
local ACTS = {MAPX1=true,MAPX2=true,MAPX3=true,MAPX4=true,MAPX5=true,MAPX6=true}
local open = {}
for name in pairs(ACTS) do open[name] = true end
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

-- What Enter shows in column c of row r: the map, or "locked" for a
-- locked map or an empty column.
local function expected(r,c)
    local name = ROWS[r][c]
    return name and open[name] and name or "locked"
end

-- The columns a walk from row k+1 visits, by the walk's own rule, and
-- the first column again after the last row.
local function plan(k)
    local n, cells = #ROWS, {}
    for j=0,n do
        local r = (k+j)%n+1
        for c=1,3 do
            cells[#cells+1] = {r,c,expected(r,c)}
            if j == n or ACTS[expected(r,c)] then break end
        end
    end
    return cells
end

local function verify()
    print("32X levelselect "..phase.." walk "..table.concat(seen," "))
    -- M_PrepareLevelPlatter prints ACT n only for a matching title
    -- and heading. The first three rows contain the seven campaign acts.
    for row,heading in ipairs({"32X GREENFLOWER","32X TECHNO HILL","32X CASTLE EGGMAN"}) do
        for act,name in ipairs(ROWS[row]) do
            local info = mapheaderinfo[number(name)]
            check(info.lvlttl == info.selectheading and info.lvlttl:upper() == heading
                and info.actnum == act and info.levelflags & LF_NOZONE,"act label "..name)
        end
    end
    local n = #ROWS
    check(seen[1] != "locked" and seen[#seen] == seen[1],"no wrap after "..n.." rows")
    -- The rotation that puts the walk's first row in place.
    local found
    for k=0,n-1 do
        local cells = plan(k)
        local ok = #seen == #cells
        for i,cell in ipairs(cells) do ok = $ and seen[i] == cell[3] end
        if ok then found = cells break end
    end
    check(found != nil,"rows do not match the pack's five")
    if found != nil then
        -- What the walk found for each map it reached.
        for i=1,#found-1 do
            local name = ROWS[found[i][1]][found[i][2]]
            if name then
                print("32X levelselect "..phase.." "..(found[i][3] == "locked" and "closed " or "open ")..name)
            end
        end
    end
    quit()
end

local probe
local column, rows = 1, 0
local function advance()
    if rows == #ROWS then
        verify()
    elseif column < 3 and not ACTS[seen[#seen]] then
        column = $+1
        send("right",probe)
    else
        -- The first column of the next row.
        rows = $+1
        send(column > 1 and "down left left" or "down",probe)
        column = 1
    end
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
        -- row, SRB2's Greenflower. Up wraps past the two rows of special
        -- stages, Castle Eggman and Techno Hill to the pack's Greenflower,
        -- and Enter loads the slot there (M_LevelSelectWarp).
        send("enter enter enter right right enter up up up up up enter")
    elseif phase == "route" then
        send("enter enter enter enter up enter")
    else
        walking = true
        send(EXTRAS.." left left",probe)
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
                -- Back from a launch: the cursor returns to that map, or
                -- from Greenflower 1 down to Special Stage 1.
                send(REOPEN..(leading == nil and seen[#seen] == "MAPY0" and " down down down" or ""),advance)
            elseif phase == "locked" and titles == 2 then
                -- After the evaluation, which counted the clear.
                walking = true
                send(EXTRAS.." left left",probe)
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
