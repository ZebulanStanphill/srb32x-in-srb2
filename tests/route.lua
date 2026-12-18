-- Load after the pack. g_game.c G_RunGame (652-687): Techno Hill 3 and
-- Castle Eggman 1 have no next map. Clearing Techno Hill 3 goes to the
-- credits unless all six emeralds are held, then to Castle Eggman 1, also
-- when the sixth comes from a special stage entered from Techno Hill 3.
-- Castle Eggman 1 always ends in the credits.
--   X6 (no emeralds) -> XC, map X6 (five, a token) -> Y5 (cleared) -> X7,
--   map X6 (all six) -> X7 -> XC, with the seventh emerald
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL route "..G_BuildMapName(gamemap).." "..leveltime.." "..label)
    end
end

local route = {}
local expected = {"MAPX6","MAPXC","MAPX6","MAPY5","MAPX7","MAPX6","MAPX7","MAPXC"}
local setup = {[1]=0,[3]=31,[6]=63}
local done = false

addHook("MapLoad",function()
    if done then return end
    local map = G_BuildMapName(gamemap)
    if map == "MAPXT" then return end
    route[#route+1] = map
    check(map == expected[#route],"visit "..#route.." expected "..tostring(expected[#route]))
    -- A Castle Eggman 1 clear also awards the seventh emerald (credits.lua).
    if map == "MAPXC" then check(emeralds == (#route == #expected and 127 or 0),"emeralds "..emeralds) end
    if #route == #expected then
        done = true
        print("32X route "..table.concat(route," "))
        print("32X route failures = "..failures)
        COM_BufInsertText(consoleplayer,"quit")
    end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if done or not p or not p.mo or gamestate != GS_LEVEL then return end
    local step,t,map = #route,leveltime,G_BuildMapName(gamemap)
    if map == "MAPX6" or step == 7 then
        if t == 3 and setup[step] != nil then
            emeralds = setup[step]
            token = step == 3 and 1 or 0
        elseif t == 10 then
            -- Keep any override the pack set, as a sign or capsule would.
            G_ExitLevel()
        end
    elseif (map == "MAPXC" or map == "MAPX7") and t == 3 then
        COM_BufInsertText(p,"map MAPX6")
    elseif map == "MAPY5" then
        if t == 5 then
            check(emeralds == 31 and not token,"entry")
            p.spheres = mapheaderinfo[gamemap].ssspheres-1
        elseif t == 8 then
            for mo in mobjs.iterate() do
                if mo.type == MT_BLUESPHERE and mo.health then
                    P_TouchSpecialThing(mo,p.mo,false)
                    break
                end
            end
        elseif t == 14 then
            check(emeralds == 63 and p.exiting,"sixth emerald")
        end
    end
end)
