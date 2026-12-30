-- Use a hidden map for the cartridge sequence so the live emerald count
-- is available and SRB2 can still run its normal Credits destination.
local function active()
    return gamestate == GS_LEVEL and x32level.slot() == "MAPXC"
end

-- F_Ticker counts each card down from 240 through zero, the first from
-- 239, and runs once per pass of MiniLoop. I_Update waits at least two
-- vblanks for each pass, but F_Drawer redraws and decompresses the whole
-- card every frame, so the busier cards hold each count for longer. These
-- are the 60 Hz frames each card lasts in PicoDrive: 20 to 30 counts a
-- second. The added port, track-arrangement, and portrait credits each use
-- the opening card's duration and precede the final emerald card.
local frames = {482,723,567,723,604,603,731,482,482,482,482}
local starts, total = {}, 0
for page=1,#frames do
    starts[page] = total
    total = $+frames[page]
end

-- Return the card and its F_Ticker count. -1 is the black hold after the
-- last card.
local function position()
    local frame = leveltime*60/TICRATE
    for page=1,#frames do
        local elapsed = frame-starts[page]
        if elapsed < frames[page] then
            local counts = page == 1 and 240 or 241
            return page, counts-1-elapsed*counts/frames[page]
        end
    end
    return #frames, -1
end

addHook("PlayerThink",function(p)
    if active() then p.pflags = $|PF_FULLSTASIS end
end)

addHook("ThinkFrame",function()
    if active() and leveltime*60/TICRATE >= total then
        G_ExitLevel(nil,1)
    end
end)

hud.add(function(v)
    if not active() then return end
    -- Keep the last card black during the handoff to the native credits.
    local page, timer = position()
    v.drawFill(0,0,320,200,31)
    local gems = emeralds & 63
    local results = page == #frames
    local card = results and gems == 63 and page+1 or page
    v.draw(0,0,v.cachePatch("X32CR"..card))
    if results then
        for i=0,5 do
            local light = 0
            if gems & (1<<i) then light = 1+(timer&1) end
            v.draw(68+32*i,60,v.cachePatch("X32E"..(i+1)..light))
        end
    end
    -- F_Ticker uses palette rows 10 through 6 on entry, then 7 through
    -- 10 on exit, each row a fifth of the way to black. The lightest
    -- shade only occurs on the way in.
    if timer < 0 then v.fadeScreen(31,10)
    elseif timer >= 228 then v.fadeScreen(31,2+2*min(4,(timer-228)/3))
    elseif timer < 12 then v.fadeScreen(31,10-2*(timer/3)) end
end,"game")

-- g_game.c G_RunGame: an act without a next map ends in the credits,
-- except that a clear of any other map with all six emeralds goes to
-- Castle Eggman 1. Techno Hill 3 carries no tokens, but a special stage
-- entered from it returns to the same choice.
-- SRB2 returns from a special stage to the map after the act whose token
-- led there (g_game.c:4097-4122). A stage started from the level select,
-- the map command or anything else that resets the game has no such act,
-- and SRB2 would go on to MAP01 (g_game.c:5052). Only an intermission
-- shows that an act was cleared, so a stage without one starts the 32X
-- campaign instead. G_HandleSaveLevel still records MAP01 in a completed
-- save slot for that one exit (g_game.c:4003-4008); Lua cannot change it.
-- Nothing reads it: the slot keeps its completion mark, shows CLEAR! and
-- opens the level select when loaded (m_menu.c:8665-8668).
local function special() return x32level.which() == "stage" end
local origin, cleared
addHook("IntermissionThinker",function()
    -- Carry the cleared act forward across chained special stages when more
    -- than one token was collected in the same act.
    cleared = special() and origin or gamemap
end)
addHook("MapLoad",function()
    if special() then origin = cleared
    else origin = gamemap end
    cleared = nil
end)
addHook("NetVars",function(net) origin, cleared = net(origin), net(cleared) end)
addHook("GameQuit",function() origin, cleared = nil, nil end)

addHook("ThinkFrame",function()
    if gamestate != GS_LEVEL or modeattacking then return end
    -- Signs and the capsule exit through SRB2, which reads this override.
    if special() and origin == nil then
        G_SetCustomExitVars(x32level.map("act",1))
    elseif origin != nil and origin == x32level.map("act",6) and (emeralds & 63) == 63
    and (x32level.act(6) or x32level.stage()) then
        G_SetCustomExitVars(x32level.map("act",7))
    end
end)

-- The user's choice beyond the demo: clearing Castle Eggman 1 awards the
-- seventh emerald, so SRB2's evaluation after the credits can show its
-- good ending (f_finale.c:1476). The cards still show only the six.
addHook("IntermissionThinker",function()
    if x32level.castle() and not modeattacking then emeralds = $|64 end
end)

-- SRB2 only lets a player skip its own credits after its evaluation has
-- counted a clear in this pack's game data. The cartridge has no such
-- credits, so let the same keys and buttons skip them to the evaluation,
-- when they follow the cards. Other credits, such as those after SRB2's
-- own campaign or from Extras, follow another map's last tic.
local skip = {}
for _,name in ipairs({"escape","enter","space","backspace","mouse1","mouse2","joy1","joy2","joy3"}) do
    skip[input.keyNameToNum(name)] = true
end
local afterCards = false
addHook("ThinkFrame",function() afterCards = active() end)
addHook("KeyDown",function(key)
    if gamestate != GS_CREDITS or not afterCards or netgame or multiplayer or not skip[key.num] then return end
    G_ExitLevel()
    return true
end)
