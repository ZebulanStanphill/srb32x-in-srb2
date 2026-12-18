-- Run MAPX5 +wait 300 and MAPX7 +wait 40. Load after the packs. A
-- blocking two-sided line stops a missile on the cartridge as it stops
-- anything else (p_base.c:211-212, p_move.c:208-209). SRB2 lets missiles
-- cross ML_IMPASSIBLE. Techno Hill 2: Sonic hovers behind the glass pane
-- nearest the turret, high enough that its shots clear the floor, and
-- every shot of the first burst must explode on the turret's side, at
-- the glass. Then a laser in Techno Hill 2 and an arrow in Castle Eggman
-- 1, fired from each side of every blocking line with room to pass, must
-- stop on its own side.
local F = FRACUNIT
local failures, st = 0, nil
local function check(ok,msg)
    if ok then return end
    failures = $+1
    print("32X FAIL "..G_BuildMapName(gamemap).." "..leveltime.." "..msg)
end
local function finish(label)
    print("32X glass "..label.." failures = "..failures)
    failures = 0
end

local function middle(l) return l.v1.x+l.dx/2, l.v1.y+l.dy/2 end
-- The distance from (x,y) to the line through l, in whole units.
local function gap(l,x,y)
    local lx,ly = l.dx/F,l.dy/F
    local cross = ((x-l.v1.x)/F)*ly-((y-l.v1.y)/F)*lx
    return abs(cross)/max(1,R_PointToDist2(0,0,l.dx,l.dy)/F)
end
-- The unit normal on the front side.
local function normal(l)
    local len = R_PointToDist2(0,0,l.dx,l.dy)
    return FixedDiv(l.dy,len), FixedDiv(-l.dx,len)
end
local function blocking(l) return l.backsector and l.flags & ML_IMPASSIBLE end

-- Follow a shot: it must never stand across its line and must stop.
local function follow(s)
    local mo = s.mo
    if not mo.valid or not (mo.flags & MF_MISSILE) then
        if not s.stopped then s.stopped = leveltime end
        return
    end
    if not s.speed then s.speed = P_AproxDistance(mo.momx,mo.momy) end
    s.x,s.y = mo.x,mo.y
    if P_PointOnLineSide(mo.x,mo.y,s.line) != s.side and not s.crossed then
        s.crossed = true
        check(false,s.label.." crossed line "..#s.line)
    end
end

addHook("MapChange",function() st = nil end)
addHook("MapLoad",function()
    local map = G_BuildMapName(gamemap)
    st = {map=map, shots={}, lines={}}
    if map != "MAPX5" then return end
    for mo in mobjs.iterate() do
        if mo.type == MT_TURRET then st.turret = mo break end
    end
    local t = st.turret
    -- The glass: the nearest blocking line with a middle texture and the
    -- same open sector on both sides.
    local best
    for l in lines.iterate do
        if not blocking(l) or l.frontsector != l.backsector or not l.frontside.midtexture then continue end
        local mx,my = middle(l)
        local d = R_PointToDist2(t.x,t.y,mx,my)
        if not best or d < best[2] then best = {l,d} end
    end
    local glass = best[1]
    st.glass, st.side = glass, P_PointOnLineSide(t.x,t.y,glass)
    -- Sonic hovers 128 units beyond its middle and 96 up, out of every
    -- contact.
    local mx,my = middle(glass)
    local nx,ny = normal(glass)
    local sign = st.side == 0 and -1 or 1
    local p = consoleplayer.mo
    P_SetOrigin(p,mx+sign*128*nx,my+sign*128*ny,p.z)
    P_SetOrigin(p,p.x,p.y,p.floorz+96*F)
    p.flags = $|MF_NOGRAVITY
    check(P_PointOnLineSide(p.x,p.y,glass) != st.side,"Sonic is on the turret's side")
    print("32X glass line "..#glass.." "..R_TextureNameForNum(glass.frontside.midtexture)
        .." "..best[2]/F.." units from the turret")
end)

addHook("MobjSpawn",function(mo)
    local t = st and st.turret
    if not (t and t.valid and st.glass) or mo.x != t.x or mo.y != t.y then return end
    st.shots[#st.shots+1] = {mo=mo, line=st.glass, side=st.side, label="turret laser", tic=leveltime}
end,MT_TURRETLASER)

-- Fire a shot at every blocking line with room for it from each side.
local function volley(kind)
    local height = mobjinfo[kind].height
    local count = 0
    for l in lines.iterate do
        if not blocking(l) or R_PointToDist2(0,0,l.dx,l.dy) < 64*F then continue end
        local f,b = l.frontsector,l.backsector
        local bottom = max(f.floorheight,b.floorheight)
        local top = min(f.ceilingheight,b.ceilingheight)
        if top-bottom < height+16*F then continue end
        local mx,my = middle(l)
        local nx,ny = normal(l)
        for side=0,1 do
            local sign = side == 0 and 1 or -1
            local x,y = mx+sign*48*nx,my+sign*48*ny
            local near = side == 0 and f or b
            local far = side == 0 and b or f
            if R_PointInSubsector(x,y).sector != near
            or R_PointInSubsector(mx-sign*48*nx,my-sign*48*ny).sector != far then continue end
            local mo = P_SpawnMobj(x,y,bottom+(top-bottom-height)/2,kind)
            if not (mo and mo.valid) then continue end
            mo.flags = $|MF_NOGRAVITY
            mo.angle = R_PointToAngle2(0,0,-sign*nx,-sign*ny)
            mo.momx,mo.momy = -sign*20*nx,-sign*20*ny
            count = $+1
            st.lines[#st.lines+1] = {mo=mo, line=l, side=side, label=(kind == MT_ARROW and "arrow" or "laser")}
        end
    end
    return count
end

addHook("ThinkFrame",function()
    if not st or gamestate != GS_LEVEL then return end
    local p = consoleplayer
    if st.map == "MAPX5" then
        -- Out of every contact, like the foes check.
        p.mo.flags = $|MF_NOCLIPTHING
        p.powers[pw_flashing] = 2
        p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
    end
    local t = leveltime
    for _,s in ipairs(st.shots) do follow(s) end
    for _,s in ipairs(st.lines) do follow(s) end
    if st.map == "MAPX5" and t == 200 then
        st.fired = volley(MT_TURRETLASER)
    elseif st.map == "MAPX7" and t == 5 then
        st.fired = volley(MT_ARROW)
    end
    if st.map == "MAPX5" and t == 295 then
        -- Shots from the last 10 tics may still be on their way.
        local n = 0
        for i,s in ipairs(st.shots) do
            if s.tic > t-10 then continue end
            n = $+1
            check(s.stopped,"turret laser "..i.." still flying")
            -- It stops within one move of the glass.
            if s.stopped and s.speed then
                local d = gap(st.glass,s.x,s.y)
                check(d*F <= s.speed+mobjinfo[MT_TURRETLASER].radius+F,"turret laser "..i.." stopped "..d.." units from the glass")
            end
        end
        check(n >= 15,"turret shots "..n)
        finish("turret MAPX5 shots "..n)
    elseif (st.map == "MAPX5" and t == 235) or (st.map == "MAPX7" and t == 35) then
        check(st.fired and st.fired > 0,"no shots fired")
        for _,s in ipairs(st.lines) do
            check(s.stopped,s.label.." at line "..#s.line.." still flying")
        end
        finish("lines "..st.map.." shots "..(st.fired or 0))
    end
end)
