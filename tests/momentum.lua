-- Load after the pack on MAPX1 with +wait 150. SRB32X p_base.c P_XYMovement
-- moves every non-player object by twice its momentum each 30 Hz tick:
-- "xleft = xuse = (mo->momx*2) & ~7" (p_base.c:421). Players move in
-- p_move.c instead. Check spilled rings, freed Flickies, a Buzz Bomber
-- and a Deton against it. Flickies and the fliers take their steps on
-- cartridge ticks. smooth.lua draws them on the line between their game
-- positions before and after the latest step, where the cartridge path
-- was one SRB2 tic earlier, so in flight they are drawn moving on every
-- tic, the skipped one included.
local F = FRACUNIT
local HZ = 30
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL momentum "..leveltime.." "..label)
    end
end
local function fx(v)
    local s = v < 0 and "-" or ""
    v = abs(v)
    return s..(v/F).."."..string.format("%03d",(v%F)*1000/F)
end

local rings,animals,bots,fliers = {},{},{},{}
-- p_user.c:181-226: 1 unit for the first 16 rings and 1.5 after.
-- info.c MT_FLICKY_01..12 speeds: 2, 2, 1.5 and 3.
local speeds = {[MT_FLICKY_01]=2*F,[MT_FLICKY_02]=2*F,[MT_FLICKY_03]=3*F/2,[MT_FLICKY_12]=3*F}
addHook("MobjSpawn",function(mo)
    if gamemap == spstage_start then rings[#rings+1] = {mo=mo,t=leveltime,x=mo.x,y=mo.y} end
end,MT_FLINGRING)
for kind in pairs(speeds) do
    addHook("MobjSpawn",function(mo)
        if gamemap == spstage_start then animals[#animals+1] = {mo=mo} end
    end,kind)
end

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t == 5 then
        -- Free eight Flickies around the start room.
        for _,o in ipairs({{-250,-250},{-120,-250},{120,-250},{200,-250},
                {-250,200},{-120,200},{120,200},{200,200}}) do
            local bot = P_SpawnMobjFromMobj(mo,o[1]*F,o[2]*F,0,MT_BLUECRAWLA)
            bots[#bots+1] = bot
            P_KillMobj(bot,mo,mo)
        end
    elseif t == 70 then
        -- Once Sonic stands still after the hit, A_BuzzFly aims at 4 units
        -- and A_DetonChase at 7.5 (p_enemy.c:524-526, 2276-2281). Half the
        -- doubled horizontal step and the climb form that speed. On one
        -- axis P_AproxDistance is exact. SRB2 explodes a Deton, a missile,
        -- that touches the floor, so it starts in the air like map Detons.
        P_SetOrigin(mo,-48*F,-272*F,0)
        mo.momx,mo.momy,mo.momz = 0,0,0
        for _,o in ipairs({{MT_GOLDBUZZ,0,200,0,4*F},{MT_DETON,-200,0,32,15*F/2}}) do
            local e = P_SpawnMobj(mo.x+o[2]*F,mo.y+o[3]*F,mo.z+o[4]*F,o[1])
            e.target,e.angle = mo,R_PointToAngle2(e.x,e.y,mo.x,mo.y)
            fliers[#fliers+1] = {mo=e,speed=o[5]}
        end
    elseif t == 8 then
        -- Twenty rings spill sixteen slow and four fast rings.
        p.rings = 20
        P_DamageMobj(mo,nil,nil)
    end
    -- Thirty cartridge ticks after the spill each ring has covered 60 or 90 units.
    for _,r in ipairs(rings) do
        if t == r.t+TICRATE then
            local d = r.mo.valid and R_PointToDist2(r.x,r.y,r.mo.x,r.mo.y)
            if d and abs(d-60*F) <= 2*F then r.kind = 1
            elseif d and abs(d-90*F) <= 2*F then r.kind = 2
            else check(false,"ring covered "..(d and fx(d) or "nothing").." units in one second, expected 60 or 90") end
        end
    end
    -- A_FlickyFly thrusts on the ground. The cartridge moves the animal by
    -- twice that speed before friction (p_base.c:417-476, p_enemy.c:1129-1149).
    for _,a in ipairs(animals) do
        local m = a.mo
        if not m.valid or a.done then continue end
        if a.x then
            local d = R_PointToDist2(a.x,a.y,m.x,m.y)
            if d > 0 then
                local want = 2*speeds[m.type]
                check(abs(d-want) <= F/32 or abs(d-want*HZ/TICRATE) <= F/32,
                    "Flicky "..m.type.." first hop step "..fx(d)..", expected "..fx(want).." per cartridge tick")
                a.done = true
            end
        end
        a.x,a.y = m.x,m.y
    end
    for _,a in ipairs(fliers) do
        local m = a.mo
        if not m.valid or a.done then continue end
        if a.x then
            local d,dz = R_PointToDist2(a.x,a.y,m.x,m.y),m.z-a.z
            if d > 0 then
                local speed = R_PointToDist2(0,0,d/2,dz)
                check(abs(speed-a.speed) <= F/64,"type "..m.type.." first step "..fx(d)
                    .." across, "..fx(dz).." up: speed "..fx(speed)..", expected "..fx(a.speed))
                a.done = true
                P_RemoveMobj(m)
                continue
            end
        end
        a.x,a.y,a.z = m.x,m.y,m.z
    end
    if t == 140 then
        local slow,fast,done = 0,0,0
        for _,r in ipairs(rings) do
            if r.kind == 1 then slow = $+1 elseif r.kind == 2 then fast = $+1 end
        end
        for _,a in ipairs(animals) do if a.done then done = $+1 end end
        check(#rings == 20,"spilled "..#rings.." rings, expected 20")
        if slow+fast == #rings then check(fast == 4,"fast rings "..fast..", expected 4") end
        check(#animals == 8 and done == 8,"Flickies "..#animals.." hopped "..done)
        for _,a in ipairs(fliers) do
            check(a.done,"a flier never moved")
        end
        print("32X momentum failures = "..failures)
    end
end)

-- The game position, kept in x32shown while smooth.lua draws it elsewhere.
local function game(mo)
    local g = mo.x32shown
    if g then return g[1],g[2],g[3] end
    return mo.x,mo.y,mo.z
end
local seen,flying = {},0
local placed
addHook("MapLoad",function()
    for mt in mapthings.iterate do
        if mt.type == 300 and mt.mobj then placed = mt.mobj break end
    end
end)
addHook("PostThinkFrame",function()
    if gamemap != spstage_start or leveltime < 3 or leveltime > 140 then return end
    -- The thinkers that just ran saw leveltime-1.
    local t = leveltime-1
    -- Rings spilled mid-cycle must immediately match the placed rings.
    if t >= 8 and t < 8+TICRATE then
        for _,r in ipairs(rings) do
            check(placed and placed.valid and r.mo.valid and r.mo.sprite == SPR_XING
                and r.mo.frame == placed.frame,"spilled ring out of sync")
        end
    end
    local ran = t*HZ/TICRATE != (t-1)*HZ/TICRATE
    local back = ran and TICRATE-HZ*(t-1)%TICRATE or 0
    local list = {}
    for _,a in ipairs(animals) do list[#list+1] = a.mo end
    for _,a in ipairs(fliers) do list[#list+1] = a.mo end
    for _,mo in ipairs(list) do
        if not mo.valid then seen[mo] = nil continue end
        local x,y,z = game(mo)
        local old = seen[mo]
        if old then
            local dx,dy,dz = x-old[1],y-old[2],z-old[3]
            local b = max(abs(dx),abs(dy),abs(dz)) > 256*F and 0 or back
            check(mo.x == x-dx*b/TICRATE and mo.y == y-dy*b/TICRATE
                and (mo.z == z-dz*b/TICRATE or mo.z == mo.floorz),
                "type "..mo.type.." drawn off the line between its cartridge positions")
            -- Airborne after a step that moved it across: drawn moving now.
            if old[7] and old[8] then
                flying = $+1
                check(mo.x != old[4] or mo.y != old[5],"type "..mo.type.." drawn standing in flight")
            end
            seen[mo] = {x,y,z,mo.x,mo.y,mo.z,z > mo.floorz,dx != 0 or dy != 0}
        else
            seen[mo] = {x,y,z,mo.x,mo.y,mo.z}
        end
    end
    if leveltime == 140 then check(flying >= 50,"drawn flight tics "..flying) end
end)
