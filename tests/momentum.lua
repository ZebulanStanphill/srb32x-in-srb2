-- Load after the pack on MAPX1 with +wait 150. SRB32X p_base.c P_XYMovement
-- moves every non-player object by twice its momentum each 30 Hz tick:
-- "xleft = xuse = (mo->momx*2) & ~7" (p_base.c:421). Players move in
-- p_move.c instead. Check spilled rings and freed Flickies against it.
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

local rings,animals,bots = {},{},{}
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
    if t == 140 then
        local slow,fast,done = 0,0,0
        for _,r in ipairs(rings) do
            if r.kind == 1 then slow = $+1 elseif r.kind == 2 then fast = $+1 end
        end
        for _,a in ipairs(animals) do if a.done then done = $+1 end end
        check(#rings == 20,"spilled "..#rings.." rings, expected 20")
        if slow+fast == #rings then check(fast == 4,"fast rings "..fast..", expected 4") end
        check(#animals == 8 and done == 8,"Flickies "..#animals.." hopped "..done)
        print("32X momentum failures = "..failures)
    end
end)
