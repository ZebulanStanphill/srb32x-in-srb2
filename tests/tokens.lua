-- Load after the pack. The main configuration makes MAPY0-Y5 the special
-- stages on every map, so tokens and special-stage exits must also work
-- on SRB2's own maps (g_game.c:4101-4122). Starts on SRB2's MAP01:
--   MAP01 (two tokens)          -> MAPY0 -> MAPY1, cleared -> MAP02, the act after
--   MAP02 (six emeralds, token) -> MAP03, not the missing MAPY6
--   MAP03 (seven, token)        -> MAP04
--   MAP04: map MAPY1, a stage with no act before it, cleared -> MAPX1
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL tokens "..G_BuildMapName(gamemap).." "..leveltime.." "..label)
    end
end

local route = {}
local expected = {"MAP01","MAPY0","MAPY1","MAP02","MAP03","MAP04","MAPY1","MAPX1"}
local setup = {MAP01={0,2}, MAP02={63,1}, MAP03={127,1}}
local done = false

addHook("MapLoad",function()
    if done then return end
    local map = G_BuildMapName(gamemap)
    if map == "MAPXT" then return end
    route[#route+1] = map
    check(map == expected[#route],"visit "..#route.." expected "..tostring(expected[#route]))
    if #route == #expected or map != expected[#route] then
        done = true
        check(emeralds == 2,"emeralds "..emeralds)
        print("32X tokens "..table.concat(route," "))
        print("32X tokens failures = "..failures)
        COM_BufInsertText(consoleplayer,"quit")
    end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if done or not p or not p.mo or gamestate != GS_LEVEL then return end
    local t,map = leveltime,G_BuildMapName(gamemap)
    local s = setup[map]
    if s then
        if t == 3 then
            emeralds,token = unpack(s)
        elseif t == 6 then
            -- The pack clears surplus tokens once the six demo emeralds are held.
            local want = (emeralds & 63) != 63 and s[2] or 0
            check(token == want,"token "..token.." expected "..want.." emeralds "..emeralds)
        elseif t == 10 then
            G_ExitLevel()
        end
    elseif map == "MAP04" and t == 3 then
        COM_BufInsertText(p,"map MAPY1")
    elseif map == "MAPY0" or map == "MAPY1" then
        if t == 5 then
            p.spheres = mapheaderinfo[gamemap].ssspheres-1
        elseif t == 8 then
            for mo in mobjs.iterate() do
                if mo.type == MT_BLUESPHERE and mo.health then
                    P_TouchSpecialThing(mo,p.mo,false)
                    break
                end
            end
        elseif t == 14 then
            check(p.exiting > 0,"stage cleared")
        end
    end
end)
