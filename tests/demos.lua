-- The runner prepends the three recorded 35 Hz routes, the recorded
-- pickups and kills, and the robot paths from the add-on.
-- Check the actual display player after all gameplay and replay hooks.
local order = {"MAPX1","MAPX4","MAPY1"}
local poses = {
    {3,SPR2_STND}, {4,SPR2_WAIT}, {6,SPR2_WALK}, {14,SPR2_RUN},
    {21,SPR2_ROLL}, {31,SPR2_SPNG}, {32,SPR2_FALL}
}
-- What the cartridge destroys and collects in each recording (captured
-- with tools/capture.c): six Crawlas in Greenflower 1 for 800 points, two
-- of them in a 100-200 chain, the Spring Shell rolled into in Techno
-- Hill 1 and Special Stage 2's 20 rings and 35 spheres.
local expected = {
    MAPX1={kills=6,rings=24,spheres=0,score=800},
    MAPX4={kills=1,rings=15,spheres=0,score=100},
    MAPY1={kills=0,rings=20,spheres=35,score=0},
}
local index,last,track,skin = 0,-1,nil,nil
local list,matched,stats,robotsAlive = nil,{},nil,{}
local function fail(why) print("32X FAIL "..order[index].." "..why) end

addHook("MapLoad",function()
    local name = G_BuildMapName(gamemap)
    if name == "MAPXT" and track then
        assert(last == 1049 and #track == 1050,"incomplete demo")
        local want = expected[order[index]]
        for i,e in ipairs(list) do
            if not matched[i] then fail("missed event at "..e[1]) end
        end
        for _,k in ipairs({"kills","rings","spheres","score"}) do
            if stats[k] != want[k] then fail(k.." "..stats[k].." expected "..want[k]) end
        end
        print("32X demo "..order[index].." 1050 "..skin.." kills "..stats.kills.." rings "..stats.rings
            .." spheres "..stats.spheres.." score "..stats.score)
        track = nil
    end
end)

-- Every destroyed robot and collected item must be a recorded one, at its
-- tic and position, and nothing the recording leaves alone may go.
local pickups = {[MT_RING]="rings",[MT_FLINGRING]="rings",[MT_BLUESPHERE]="spheres",[MT_TOKEN]="tokens"}
addHook("MobjDeath",function(mo)
    if not track or gamestate != GS_LEVEL then return end
    local kind = pickups[mo.type]
    if not kind and mo.flags & (MF_ENEMY|MF_BOSS|MF_MONITOR) then kind = "kills" end
    if not kind then return end
    local F = FRACUNIT
    for i,e in ipairs(list) do
        if not matched[i] and e[1] == leveltime and e[2] == mo.type
        and abs(mo.x-e[3]*F) <= 2*F and abs(mo.y-e[4]*F) <= 2*F then
            matched[i] = true
            if kind == "kills" then
                stats.kills = $+1
                -- The robot was already on its recorded path, at most one
                -- cartridge step from where the recording destroys it.
                local prev = robotsAlive[mo]
                if not prev or P_AproxDistance(prev[1]-mo.x,prev[2]-mo.y) > 8*F then
                    fail("robot jumped to its recorded death at "..leveltime)
                end
            end
            return
        end
    end
    fail("unrecorded "..kind.." "..mo.type.." at "..leveltime)
end)

-- The recordings never skid, charge a spindash or run through water, so
-- the host's own motion must not raise dust or splashes. A stock
-- character standing in for 32X Sonic keeps SRB2's own effects.
for _,kind in ipairs({MT_SPINDUST,MT_SPLISH}) do
    addHook("MobjSpawn",function(mo)
        if track and gamestate == GS_LEVEL and skin == "sonic32x" then
            fail("host effect "..mo.type.." at "..leveltime)
        end
    end,kind)
end
-- The character pack marks its own dust puffs; robots raise unmarked ones.
addHook("MobjThinker",function(mo)
    if mo.valid and mo.x32puff and track and gamestate == GS_LEVEL and skin == "sonic32x" then
        fail("host dust at "..leveltime)
        mo.x32puff = nil
    end
end,MT_DUST)

addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL or not displayplayer or not displayplayer.mo then return end
    local name = G_BuildMapName(gamemap)
    if not routes[name] then return end
    -- SRB2 presents tick zero twice, both times before MapLoad.
    if not track then
        index = $+1
        print("32X starting "..name)
        assert(name == order[index],"wrong demo order "..name)
        track,last = routes[name],-1
        list,matched = events[name],{}
        stats = {kills=0,rings=0,spheres=0,score=0}
    end
    local t = leveltime
    assert(t == last+1 or t == last,"skipped replay tick")
    last = t
    local r,p = track[t+1],displayplayer
    local m,F = p.mo,FRACUNIT
    skin = m.skin
    local frame = poses[1]
    for _,v in ipairs(poses) do if r[10] >= v[1] then frame = v end end
    -- Without the character pack, SRB2's default character plays the
    -- recordings in its own frames (demo.lua).
    local number = r[10]-frame[1]
    if m.skin != "sonic32x" and frame[2] != SPR2_STND then
        number = $%skins[m.skin].sprites[frame[2]].numframes
    end
    if m.x != r[1]*F or m.y != r[2]*F or m.z != r[3]*F
    or p.drawangle != r[4]<<16 or camera.angle != r[8]<<16
    or m.sprite != SPR_PLAY or m.sprite2 != frame[2]
    or m.frame & FF_FRAMEMASK != number or m.flags2 & MF2_DONTDRAW then
        print("32X FAIL "..order[index].." demo pose "..t)
    end
    stats.rings,stats.score = p.rings,p.score
    local spheres = 0
    for i,e in ipairs(list) do
        if matched[i] and e[2] == MT_BLUESPHERE then spheres = $+1 end
    end
    stats.spheres = spheres
    -- Every live robot follows a recorded path: each path's position for
    -- this tic holds a robot of its type, facing the recorded way.
    local at = {}
    robotsAlive = {}
    for mo in mobjs.iterate() do
        if mo.flags & MF_ENEMY and mo.health > 0 then
            at[mo.type.." "..mo.x.." "..mo.y.." "..mo.z.." "..mo.angle] = true
            robotsAlive[mo] = {mo.x,mo.y}
        end
    end
    for _,robot in ipairs(robots[name]) do
        local path,row = robot[2],1
        while path[row+5] and path[row+5] <= t do row = $+5 end
        local key = robot[1].." "..path[row+1]*F.." "..path[row+2]*F.." "..path[row+3]*F
            .." "..(path[row+4]<<16)
        local destroyed = false
        for i,e in ipairs(list) do
            if matched[i] and e[2] == robot[1] and abs(e[3]-path[row+1]) <= 16
            and abs(e[4]-path[row+2]) <= 16 then destroyed = true end
        end
        if not destroyed and not at[key] then
            fail("robot off its path at "..t)
            break
        end
    end
end)
