-- The runner prepends the three recorded 35 Hz routes from the add-on.
-- Check the actual display player after all gameplay and replay hooks.
local order = {"MAPX1","MAPX4","MAPY1"}
local poses = {
    {3,SPR2_STND}, {4,SPR2_WAIT}, {6,SPR2_WALK}, {14,SPR2_RUN},
    {21,SPR2_ROLL}, {31,SPR2_SPNG}, {32,SPR2_FALL}
}
local index,last,track = 0,-1,nil
addHook("MapLoad",function()
    local name = G_BuildMapName(gamemap)
    if name == "MAPXT" and track then
        assert(last == 1049 and #track == 1050,"incomplete demo")
        print("32X demo "..order[index].." 1050")
        track = nil
    end
end)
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
    end
    local t = leveltime
    assert(t == last+1 or t == last,"skipped replay tick")
    last = t
    local r,p = track[t+1],displayplayer
    local m,F = p.mo,FRACUNIT
    local frame = poses[1]
    for _,v in ipairs(poses) do if r[10] >= v[1] then frame = v end end
    if m.x != r[1]*F or m.y != r[2]*F or m.z != r[3]*F
    or p.drawangle != r[4]<<16 or camera.angle != r[8]<<16
    or m.sprite != SPR_PLAY or m.sprite2 != frame[2]
    or m.frame & FF_FRAMEMASK != r[10]-frame[1] or m.flags2 & MF2_DONTDRAW then
        print("32X FAIL "..order[index].." demo pose "..t)
    end
end)
