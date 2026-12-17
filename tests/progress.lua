-- Load BEFORE the pack. One session from MAPX1 through two special stages:
-- X1 (token, exit) -> tally -> Y0 (time runs out) -> X2 (token, exit)
-- -> tally -> Y0 (all spheres) -> X3. Checks the exit coast, the tally
-- bonuses and the cartridge's routing in g_game.c G_RunGame (652-677).
local F = FRACUNIT
local HZ = 30
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL progress "..G_BuildMapName(gamemap).." "..leveltime.." "..label)
    end
end

local visits = {}
local score,rings,exited,coast,lastmap = 0,0
local done = false

addHook("MapLoad",function()
    if done then return end
    local map = G_BuildMapName(gamemap)
    visits[map] = (visits[map] or 0)+1
    local p = consoleplayer
    exited,coast = nil,nil
    if map == "MAPY0" then
        -- A token sends Sonic to the first missing emerald's stage, spent.
        check(lastmap == "MAPX1" or lastmap == "MAPX2","special stage after "..tostring(lastmap))
        check(not token,"token not spent")
        -- Tally: 100 per ring plus 50,000 for under 30 seconds (st_inter.c:44-71).
        check(p.score == score+rings*100+50000,"tally "..(p.score-score))
    elseif map == "MAPX2" then
        -- A failed stage returns to the act after the one with the token.
        check(lastmap == "MAPY0" and visits.MAPY0 == 1 and not emeralds,"return after failure")
    elseif map == "MAPX3" then
        check(lastmap == "MAPY0" and visits.MAPY0 == 2 and emeralds == 1,"return after success")
        -- The special-stage tally adds only 100 per ring held, short of
        -- the 50,000 for all of them (in_main.c:18-62), counted down into
        -- the score before the next act.
        check(p.score == score+rings*100,"special tally "..(p.score-score))
        -- SRB2 draws XTRA frame C for each continue in that tally. Without
        -- it, it falls back to its own star (v_video.c V_DrawContinueIcon).
        check(skins["sonic32x"].sprites[SPR2_XTRA].numframes > 2,"continue icon")
        check(visits.MAPX1 == 1 and visits.MAPX2 == 1,"route")
        print("32X progress failures = "..failures)
        done = true
    end
    if map != "MAPXT" then lastmap = map end
end)

local exits = {MAPX1={11192,1056,1376}, MAPX2={-8448,-9216,2800}}
local tokens = {MAPX1={2752,5984,444}, MAPX2={-2944,-9280,952}}

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL then return end
    -- Keep pushing forward, and press Jump once exiting; the exit must drop both.
    if exits[G_BuildMapName(gamemap)] and leveltime >= 20 then
        p.cmd.forwardmove,p.cmd.buttons = 50,p.exiting and BT_JUMP or 0
    end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL or done then return end
    local mo,t,map = p.mo,leveltime,G_BuildMapName(gamemap)
    if exits[map] then
        local x,y,z = unpack(tokens[map])
        if t == 7 then
            P_SetOrigin(mo,x*F,y*F,z*F)
            mo.momx,mo.momy,mo.momz = 0,0,0
        elseif t == 10 then
            check(token == 1,"token pickup")
            p.rings = 12
        elseif t == 19 then
            x,y,z = unpack(exits[map])
            P_ResetPlayer(p)
            P_SetOrigin(mo,x*F,y*F,z*F)
            mo.momx,mo.momy,mo.momz = 20*F,0,0
            mo.angle = 0
        elseif t > 19 and not exited then
            if p.exiting then
                exited = t
                coast = R_PointToDist2(0,0,mo.momx,mo.momy)
            end
            check(t < 200,"never exited")
        elseif exited then
            -- Controls release and the cartridge's ground drag of one unit
            -- per 30 Hz tick slows Sonic linearly (p_user.c:330-343).
            check(not p.cmd.forwardmove and not p.cmd.buttons,"input after the exit")
            if map == "MAPX1" and t == exited+7 then
                local speed = R_PointToDist2(0,0,mo.momx,mo.momy)
                check(abs(coast-6*F*HZ/TICRATE-speed) < F/64,"exit coast "..speed.." from "..coast)
            end
        end
        score,rings = p.score,p.rings
    elseif map == "MAPY0" then
        if visits.MAPY0 == 2 and t >= 5 then score,rings = p.score,p.rings end
        if t == 12 and visits.MAPY0 == 2 then
            check(p.spheres == 100 and emeralds == 1,"last sphere "..p.spheres)
        end
        if visits.MAPY0 == 1 and t == 5 then
            -- Let the clock run out instead of waiting 150 seconds.
            p.nightstime = TICRATE
        elseif visits.MAPY0 == 2 and t == 5 then
            p.spheres = 99
            p.rings = 9
            for sphere in mobjs.iterate() do
                if sphere.type == MT_BLUESPHERE and sphere.health then
                    -- Collect the last one by moving onto it.
                    P_SetOrigin(mo,sphere.x,sphere.y,sphere.z)
                    break
                end
            end
        end
    end
end)
