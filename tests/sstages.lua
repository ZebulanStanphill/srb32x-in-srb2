-- Load after the packs. With the level pack loaded, SRB2's own levels keep
-- SRB2's special stages and the 32X campaign keeps its own:
--   MAP01 (token) -> MAP50, SRB2's first special stage, awards emerald 1
--   -> MAP02, map MAPX1 (token) -> MAPY0 (cleared) -> MAPX2 -> the
--   MAPXT title, map MAP01 (one emerald, a token) -> MAP51.
-- g_game.c G_IsSpecialStage and G_GetNextMap read SStage_Start and
-- SMPStage_Start, which the converted maps' headers set as they load.
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL sstages "..G_BuildMapName(gamemap).." "..leveltime.." "..label)
    end
end

local Y0 = M_MapNumber("Y0")
local expected = {"MAP01","MAP50","MAP02","MAPX1","MAPY0","MAPX2","MAPXT","MAP01","MAP51"}
local route,title = {},0
local done = false

-- The level pack's sphere-stage art and rules belong to MAPY0-Y5 only.
local function spheres(art,label)
    local seen = 0
    for mo in mobjs.iterate() do
        if mo.type == MT_BLUESPHERE and mo.health then
            seen = $+1
            check((mo.sprite == SPR_XPHR) == art,label.." sphere sprite "..mo.sprite)
        end
    end
    check(seen > 0,label.." no spheres")
end

local function ranges(sp,mp,label)
    check(sstage_start == sp and sstage_end == sp+7,label.." sstage_start "..sstage_start)
    check(smpstage_start == mp and smpstage_end == mp+6,label.." smpstage_start "..smpstage_start)
end

addHook("MapLoad",function()
    if done then return end
    local map = G_BuildMapName(gamemap)
    -- SRB2 shows the title before the runner's +map.
    if map == "MAPXT" and not #route then return end
    route[#route+1] = map
    check(map == expected[#route],"visit "..#route.." expected "..tostring(expected[#route]))
    title = 0
    if map == "MAP50" or map == "MAP51" then
        -- SRB2's NiGHTS special stages, entered by the token and spent.
        ranges(50,60,"SRB2 stage")
        check(G_IsSpecialStage(gamemap) and (maptol & TOL_NIGHTS) != 0,"not a special stage")
        check(not token,"token not spent")
        -- p_user.c P_GetNextEmerald: the emerald P_GiveEmerald awards here.
        check(gamemap-sstage_start == (map == "MAP51" and 1 or 0),"emerald number")
    elseif map == "MAPY0" then
        ranges(Y0,Y0,"32X stage")
        check(G_IsSpecialStage(gamemap) and (maptol & TOL_NIGHTS) == 0,"not a special stage")
        check(not token,"token not spent")
    elseif map == "MAPXT" then
        ranges(50,60,"title")
    elseif map == "MAP02" then
        check(emeralds == 1,"SRB2 emerald "..emeralds)
    elseif map == "MAPX2" then
        check(emeralds == 1,"32X emerald "..emeralds)
    end
    if #route == #expected then
        done = true
        print("32X sstages "..table.concat(route," "))
        print("32X sstages failures = "..failures)
        COM_BufInsertText(nil,"quit")
    end
end)

addHook("ThinkFrame",function()
    if done then return end
    local map = G_BuildMapName(gamemap)
    if map == "MAPXT" then
        if not #route then return end
        -- The title map runs its thinkers under the menu.
        title = $+1
        if title == 5 then COM_BufInsertText(nil,"map MAP01") end
        return
    end
    local p,t = consoleplayer,leveltime
    if not p or not p.mo or gamestate != GS_LEVEL then return end
    if map == "MAP01" or map == "MAPX1" then
        if t == 3 then
            if map == "MAP01" then
                ranges(50,60,"SRB2 act")
                check(G_IsSpecialStage(50) and G_IsSpecialStage(60) and not G_IsSpecialStage(Y0),
                      "SRB2 special stages")
            else
                ranges(Y0,Y0,"32X act")
                check(G_IsSpecialStage(Y0) and not G_IsSpecialStage(50) and not G_IsSpecialStage(60),
                      "32X special stages")
            end
            -- The second visit to MAP01 holds the first emerald.
            emeralds = (map == "MAP01" and #route > 1) and 1 or 0
            token = 1
        elseif t == 10 then
            G_ExitLevel()
        end
    elseif map == "MAP50" then
        if t == 4 then
            spheres(false,"SRB2 stage")
        elseif t == 5 then
            -- The emerald reward after the last mare (p_inter.c:951-1069):
            -- with every capsule gone, the drone in bonus time ends the
            -- stage through P_NightserizePlayer and P_GiveEmerald.
            for mo in mobjs.iterate() do
                if mo.type == MT_EGGCAPSULE then P_RemoveMobj(mo) end
            end
            p.bonustime = true
            for mo in mobjs.iterate() do
                if mo.type == MT_NIGHTSDRONE then
                    P_TouchSpecialThing(mo,p.mo,false)
                    break
                end
            end
        elseif t == 6 then
            check(emeralds == 1 and p.exiting,"SRB2 award "..emeralds)
        end
    elseif map == "MAPY0" then
        if t == 4 then
            spheres(true,"32X stage")
        elseif t == 5 then
            p.spheres = mapheaderinfo[gamemap].ssspheres-1
        elseif t == 8 then
            for mo in mobjs.iterate() do
                if mo.type == MT_BLUESPHERE and mo.health then
                    P_TouchSpecialThing(mo,p.mo,false)
                    break
                end
            end
        elseif t == 10 then
            check(emeralds == 1 and p.exiting,"32X award "..emeralds)
        end
    elseif map == "MAP02" and t == 3 then
        COM_BufInsertText(nil,"map MAPX1")
    elseif map == "MAPX2" and t == 3 then
        -- Return to the title as a NextLevel of Title does. The exitgame
        -- command from a ThinkFrame hook stops SRB2 (P_MapStart: tmthing set).
        G_ExitLevel(1100,1)
    end
end)
