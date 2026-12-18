-- Run MAPX1, MAPX5 and MAPX7 +wait 20 each. Load after the packs. Line
-- flag 512 makes a front middle texture solid in the cartridge's
-- P_TryMove (p_move.c:244-291), which moves players and enemy steps.
-- P_XYMovement, which moves every other object by its momentum, ignores
-- it (p_base.c:201-241). SRB2 reads the bit as ML_MIDSOLID on lines
-- without a special, for every move, and as an option of most specials.
-- On every map: ML_MIDSOLID only on two-sided lines without a special,
-- and no water FOF that keeps the light above it. Across every such line
-- with a texture and room to pass, a turret laser and a Buzz Bomber cross
-- at every height between the floors and ceilings, and a Crawla, which
-- steps as P_TryMove does, stops at some height on the named fences and
-- glass. Techno Hill 2: lasers fired at its glass fly through it, and a
-- Crawla on line 2033 stands on the 16 units of undrawn texture 0.
local F = FRACUNIT
local failures, st = 0, nil
local function check(ok,msg)
    if ok then return end
    failures = $+1
    print("32X FAIL "..G_BuildMapName(gamemap).." "..leveltime.." "..msg)
end

local NAMED = {MAPX1={19,28,64,92}, MAPX5={86,91,413,452}, MAPX7={324,1878,1912}}
local function middle(l) return l.v1.x+l.dx/2, l.v1.y+l.dy/2 end
-- The unit normal on the front side.
local function normal(l)
    local len = R_PointToDist2(0,0,l.dx,l.dy)
    return FixedDiv(l.dy,len), FixedDiv(-l.dx,len)
end

-- A new object of the type at (x,y,z), if it fits there, clear of walls
-- and below or above any 3D floor.
local function place(kind, x, y, z)
    local mo = P_SpawnMobj(x,y,z,kind)
    if not (mo and mo.valid) then return end
    mo.flags = $|MF_NOGRAVITY|MF_NOCLIPTHING
    P_SetOrigin(mo,x,y,z)
    if mo.valid and P_CheckPosition(mo,x,y) and mo.valid
    and mo.floorz <= z and z+mo.height <= mo.ceilingz then return mo end
    if mo.valid then P_RemoveMobj(mo) end
end

-- Move a new object of the type from in front of the line to behind it at
-- each height that fits between both floors and ceilings and at both
-- ends. Returns the heights that it could not cross, or nil where the
-- points around the line lie in other sectors or the line is too short.
local function crossings(l, kind)
    local r, h = mobjinfo[kind].radius, mobjinfo[kind].height
    local f,b = l.frontsector,l.backsector
    local bottom = max(f.floorheight,b.floorheight)
    local top = min(f.ceilingheight,b.ceilingheight)
    local d = 3*r/2+2*F
    if R_PointToDist2(0,0,l.dx,l.dy) < 4*r+16*F or top-bottom < h then return end
    local mx,my = middle(l)
    local nx,ny = normal(l)
    local x1,y1,x2,y2 = mx+FixedMul(d,nx),my+FixedMul(d,ny),mx-FixedMul(d,nx),my-FixedMul(d,ny)
    if R_PointInSubsector(x1,y1).sector != f or R_PointInSubsector(x2,y2).sector != b then return end
    local stopped = {}
    local z = bottom
    while true do
        local far = place(kind,x2,y2,z)
        local mo = far and place(kind,x1,y1,z)
        if far and far.valid then P_RemoveMobj(far) end
        if mo then
            if not P_TryMove(mo,x2,y2,true) and mo.valid then stopped[#stopped+1] = z/F end
            if mo.valid then P_RemoveMobj(mo) end
        end
        if z == top-h then break end
        z = min(z+8*F,top-h)
    end
    return stopped
end

-- Lasers flying at the named lines: each must reach the far side.
local function launch(l)
    local f,b = l.frontsector,l.backsector
    local bottom = max(f.floorheight,b.floorheight)
    local top = min(f.ceilingheight,b.ceilingheight)
    local mx,my = middle(l)
    local nx,ny = normal(l)
    local h = mobjinfo[MT_TURRETLASER].height
    local mo = P_SpawnMobj(mx+48*nx,my+48*ny,bottom+(top-bottom-h)/2,MT_TURRETLASER)
    if not (mo and mo.valid) then return end
    mo.flags = $|MF_NOGRAVITY
    mo.angle = R_PointToAngle2(0,0,-nx,-ny)
    mo.momx,mo.momy = -20*nx,-20*ny
    st.shots[#st.shots+1] = {mo=mo, line=l}
end

addHook("MapChange",function() st = nil end)
addHook("MapLoad",function() st = {map=G_BuildMapName(gamemap), shots={}} end)

addHook("ThinkFrame",function()
    if not st or gamestate != GS_LEVEL then return end
    local t = leveltime
    for _,s in ipairs(st.shots) do
        if s.mo.valid and P_PointOnLineSide(s.mo.x,s.mo.y,s.line) == 1 then s.crossed = true end
    end
    if t == 3 then
        local solid, lines512, water = 0, 0, 0
        for l in lines.iterate do
            if l.flags & ML_MIDSOLID then
                lines512 = $+1
                check(l.backsector and l.special == 0,"line "..#l.." has ML_MIDSOLID with special "..l.special)
            end
        end
        for sec in sectors.iterate do
            for rover in sec.ffloors() do
                if rover.fofflags & FOF_SWIMMABLE then
                    water = $+1
                    check(not (rover.fofflags & FOF_COLORMAPONLY),"water in sector "..#sec.." is colormap-only")
                end
            end
        end
        local named = {}
        for _,i in ipairs(NAMED[st.map] or {}) do named[i] = true end
        local tested = 0
        for l in lines.iterate do
            if not (l.flags & ML_MIDSOLID) or l.frontside.midtexture == 0
            or l.flags & ML_IMPASSIBLE then continue end
            local any = false
            for _,kind in ipairs({MT_TURRETLASER,MT_REDBUZZ}) do
                local stopped = crossings(l,kind)
                if not stopped then continue end
                any = true
                check(#stopped == 0,"line "..#l.." stopped type "..kind.." at "..table.concat(stopped," "))
            end
            if any then tested = $+1 end
            if named[#l] then
                named[#l] = nil
                local stopped = crossings(l,MT_BLUECRAWLA)
                check(stopped and #stopped > 0,"a Crawla crossed line "..#l.." at every height")
                if st.map == "MAPX5" then launch(l) end
            end
        end
        for i in pairs(named) do check(false,"line "..i.." has no solid middle") end
        if st.map == "MAPX5" then
            check(water > 0,"no water")
            -- Texture 0 rises 16 units above the back floor at 1024, the
            -- top of a ledge. A Crawla walking onto the edge steps up.
            local l = lines[2033]
            check(R_TextureNameForNum(l.frontside.midtexture) == "XWCLEAR","line 2033 middle")
            local mx,my = middle(l)
            local nx,ny = normal(l)
            local d = 3*mobjinfo[MT_BLUECRAWLA].radius/2+2*F
            local x,y,z = mx-FixedMul(d,nx),my-FixedMul(d,ny),l.backsector.floorheight
            check(z == 1024*F,"line 2033 back floor "..z/F)
            local mo = P_SpawnMobj(x,y,z,MT_BLUECRAWLA)
            P_SetOrigin(mo,x,y,z)
            check(P_TryMove(mo,mx,my,true),"a Crawla could not reach line 2033")
            check(mo.floorz == 1040*F,"a Crawla on line 2033 has floor "..mo.floorz/F)
            P_RemoveMobj(mo)
        end
        st.counts = lines512.." lines tested "..tested.." water "..water
    elseif t == 15 then
        for _,s in ipairs(st.shots) do
            check(s.crossed,"laser at line "..#s.line.." stopped short")
        end
        print("32X fences "..st.map.." "..st.counts.." shots "..#st.shots.." failures = "..failures)
        failures = 0
    end
end)
