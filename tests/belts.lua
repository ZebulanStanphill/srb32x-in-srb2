-- Run MAPX4 then MAPX5, +wait 200 each. Derive each belt from its control
-- line, as P_InnerCheckConveyor does: twice the line's dx/dy per 30 Hz
-- tick, players only, only with no vertical momentum, nothing left over.
-- A 30 Hz object that rides with Sonic, stepped through smooth.lua, must
-- be back at its game position whenever the belt moves him: the belt hook
-- runs before smooth.lua's own PreThinkFrame hook.
local F = FRACUNIT
local cases = {MAPX4=414, MAPX5=20}
local failed, case = 0
local function fail(msg)
    failed = $+1
    print("32X FAIL "..G_BuildMapName(gamemap).." "..msg)
end

local function inside(sec)
    local x0,y0,x1,y1 = INT32_MAX,INT32_MAX,INT32_MIN,INT32_MIN
    for i = 0,#sec.lines-1 do
        local l = sec.lines[i]
        for _,v in ipairs({l.v1,l.v2}) do
            x0,y0,x1,y1 = min(x0,v.x),min(y0,v.y),max(x1,v.x),max(y1,v.y)
        end
    end
    for fy = 1,7 do for fx = 1,7 do
        local x,y = x0+(x1-x0)/8*fx, y0+(y1-y0)/8*fy
        local ok = true
        for dx = -48,48,24 do for dy = -48,48,24 do
            if R_PointInSubsector(x+dx*F,y+dy*F).sector != sec then ok = false end
        end end
        if ok then return x,y end
    end end
end

addHook("MapChange",function() case = nil end)
addHook("MapLoad",function()
    failed = 0
    local id = cases[G_BuildMapName(gamemap)]
    if not id then return end
    local sec = sectors[id]
    -- The converter keeps the control line as a texture scroller.
    local control
    for line in lines.iterate do
        if line.special == 510 and line.args[0] == sec.tag then control = line end
    end
    if not control then fail("no scroll line for sector "..id) return end
    local x,y = inside(sec)
    if not x then fail("no open spot in sector "..id) return end
    case = {sec=sec, x=x, y=y, dx=2*(control.v2.x-control.v1.x), dy=2*(control.v2.y-control.v1.y)}
end)

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not case or not p or not p.mo then return end
    p.cmd.forwardmove, p.cmd.sidemove, p.cmd.buttons = 0,0,0
    -- Jump once from the belt. In the air, no belt motion remains.
    if leveltime >= 90 and leveltime < 92 then p.cmd.buttons = BT_JUMP end
end)

addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not case or not p or not p.mo then return end
    local mo, c = p.mo, case
    if leveltime == 3 then
        P_SetOrigin(mo,c.x,c.y,c.sec.floorheight)
        mo.momx,mo.momy,mo.momz = 0,0,0
        -- A free-standing object on the same belt must stay put.
        c.box = P_SpawnMobj(c.x+48*F,c.y+48*F,c.sec.floorheight,MT_GARGOYLE)
        c.rider = P_SpawnMobj(c.x,c.y,c.sec.floorheight,MT_GARGOYLE)
        c.rider.flags = $|MF_NOTHINK|MF_NOGRAVITY
        c.checked = 0
    end
    if leveltime == 10 then c.sx,c.sy,c.bx,c.by = mo.x,mo.y,c.box.x,c.box.y end
    if leveltime == 45 then
        -- 35 tics = 30 cartridge ticks.
        local ex,ey = 30*c.dx,30*c.dy
        if abs(mo.x-c.sx-ex) > F or abs(mo.y-c.sy-ey) > F then
            fail(string.format("carried %d,%d, expected %d,%d",(mo.x-c.sx)/F,(mo.y-c.sy)/F,ex/F,ey/F))
        end
        if p.rmomx or p.rmomy or p.cmomx or p.cmomy then fail("belt left in momentum") end
        if not c.box.valid or c.box.x != c.bx or c.box.y != c.by then fail("carried a non-player") end
        print(string.format("32X belt %s %d %d",G_BuildMapName(gamemap),(mo.x-c.sx)/F,(mo.y-c.sy)/F))
    end
    if leveltime == 91 then c.jx,c.jy = mo.x,mo.y end
    if leveltime > 91 and not c.landed then
        if P_IsObjectOnGround(mo) then
            c.landed = true
        elseif mo.x != c.jx or mo.y != c.jy then
            fail("carried in the air")
            c.landed = true
        end
    end
    if leveltime == 150 and not c.landed then fail("never landed") end
    if leveltime == 80 and c.checked < 30 then fail("rider checked on "..c.checked.." moves") end
    if leveltime == 199 then
        print("32X belts "..G_BuildMapName(gamemap).." failures = "..failed)
    end
end)

-- The rider steps with Sonic, so smooth.lua draws it behind him.
addHook("ThinkFrame",function()
    local p = consoleplayer
    local c = case
    if not c or not c.rider or not c.rider.valid or leveltime > 80 or not p or not p.mo then return end
    x32step(c.rider)
    P_MoveOrigin(c.rider,p.mo.x,p.mo.y,p.mo.z)
end)
addHook("MobjMoveCollide",function(mo,thing)
    local c = case
    if not c or not c.rider or thing != c.rider then return end
    c.checked = $+1
    if thing.x32shown then fail("moved Sonic against a drawn position") end
    return false
end,MT_PLAYER)
