-- MAPX6 then MAPX7. p_spec.c T_ScrollTex adds the first tagged sector's
-- floor and ceiling heights to each special 249 line's front offsets on
-- every 30 Hz tick, wrapping at 12 bits. Between cartridge ticks a wall
-- shows the part of the next step that 30*leveltime/35 has reached, so
-- it moves on every SRB2 tic and matches the cartridge every seventh.
local F = FRACUNIT
local chosen = {MAPX6 = {18, 19, 221}, MAPX7 = {0, 40, 621}}
local walls, failed, moved
local function wrap(n) return ((n & 4095) ^^ 2048) - 2048 end
local function fail(text)
    failed = $+1
    if failed < 8 then print("32X FAIL scroller "..text) end
end
addHook("MapChange",function() walls = nil end)
addHook("MapLoad",function()
    walls, failed, moved = nil, 0, 0
    local list = chosen[G_BuildMapName(gamemap)]
    if not list then return end
    walls = {}
    for _,i in ipairs(list) do
        local line = lines[i]
        local control
        for sec in sectors.iterate do
            if sec.tag == line.tag then control = sec break end
        end
        if not control then fail("line "..i.." has no control sector") continue end
        local side = line.frontside
        walls[#walls+1] = {i=i, side=side, control=control,
            x=side.textureoffset/F, y=side.rowoffset/F}
    end
end)
-- Loaded after the pack: its ThinkFrame scrolls first.
addHook("ThinkFrame",function()
    if not walls or leveltime*30/TICRATE == (leveltime-1)*30/TICRATE then return end
    for _,w in ipairs(walls) do
        local dx,dy = w.control.floorheight/F,w.control.ceilingheight/F
        w.x,w.y = wrap(w.x+dx),wrap(w.y+dy)
    end
end)
addHook("PostThinkFrame",function()
    if not walls then return end
    local r = (leveltime-1)*30%TICRATE
    for _,w in ipairs(walls) do
        local dx,dy = w.control.floorheight/F,w.control.ceilingheight/F
        local x = w.x*F+dx*F/TICRATE*r
        local y = w.y*F+dy*F/TICRATE*r
        local side = w.side
        if side.textureoffset != x or side.rowoffset != y then
            fail(string.format("line %d tic %d: %d,%d, cartridge %d,%d",
                w.i,leveltime,side.textureoffset,side.rowoffset,x,y))
        end
        if w.last and (dx or dy) then
            if side.textureoffset == w.last[1] and side.rowoffset == w.last[2] then
                fail(string.format("line %d rests at tic %d",w.i,leveltime))
            else
                moved = $+1
            end
        end
        w.last = {side.textureoffset,side.rowoffset}
    end
    if leveltime == 140 then
        if moved == 0 then fail("nothing scrolled") end
        print(string.format("32X scrollers %s moves %d failures = %d",
            G_BuildMapName(gamemap),moved,failed))
    end
end)
