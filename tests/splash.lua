-- Load BEFORE the pack on MAPX1 with sound on. p_user.c:1534-1544
-- P_MovePlayer splashes while the player is at a water surface, faster
-- than 25 units per cartridge tick or charging a spindash, with no
-- vertical motion, on every fifth cartridge tick (leveltime % (TICRATE/6)),
-- at the player's own position and the water's top. SRB2 splashes above
-- its runspeed every fifth SRB2 tic, a radius behind the player.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL splash "..leveltime.." "..label)
    end
end
local function cart(t) return t*30/TICRATE end
local function step(t) return cart(t) != cart(t-1) end

-- A point inside a sector near its bounding-box center.
local function inside(n)
    local sec = sectors[n]
    local x0,y0,x1,y1 = INT32_MAX,INT32_MAX,INT32_MIN,INT32_MIN
    for i = 0,#sec.lines-1 do
        local l = sec.lines[i]
        for _,v in ipairs({l.v1,l.v2}) do
            x0,y0,x1,y1 = min(x0,v.x),min(y0,v.y),max(x1,v.x),max(y1,v.y)
        end
    end
    local cx,cy = (x0+x1)/2,(y0+y1)/2
    for r = 0,256,16 do
        for _,o in ipairs({{0,0},{r,0},{-r,0},{0,r},{0,-r}}) do
            local x,y = cx+o[1]*F,cy+o[2]*F
            if R_PointInSubsector(x,y).sector == sec then return x,y end
        end
    end
end

local scaled = 0
local phase,start,charged,splashes,fast,natives = nil,0,0,{},0,{}
addHook("MapLoad",function()
    scaled = 0
    phase,start,charged,splashes,fast,natives = nil,0,0,{},0,{}
end)
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd,t = p.cmd,leveltime
    cmd.forwardmove,cmd.sidemove,cmd.buttons = 0,0,0
    cmd.angleturn = ANGLE_90>>16
    if phase == "charge" or phase == "scaled" then
        cmd.buttons = BT_SPIN
    elseif phase == "run" then
        cmd.forwardmove = 50
    end
end)

addHook("MobjSpawn",function(water)
    local p = consoleplayer
    local mo = p and p.mo
    if not (mo and mo.valid) or gamemap != spstage_start then return end
    if water.x == mo.x and water.y == mo.y then
        splashes[#splashes+1] = {t=leveltime,mo=water,z=water.z,top=mo.watertop,
            speed=P_AproxDistance(p.rmomx,p.rmomy)*TICRATE/30,momz=mo.momz,
            dash=p.pflags & PF_STARTDASH,phase=phase}
    else
        natives[#natives+1] = water
    end
end,MT_SPLISH)

addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or phase == "done" then return end
    local mo,t = p.mo,leveltime
    for _,w in ipairs(natives) do
        if phase == "scaled" then
            check(w.valid and w.scale == mo.scale,"missing scaled surface splash")
            scaled = $+1
        else
            check(not w.valid,"SRB2's own splash behind the player")
        end
    end
    natives = {}
    if t == 8 then
        -- Sector 147 is 24 units deep, so even a curled Sonic (31 units)
        -- reaches the surface.
        local x,y = inside(147)
        P_SetOrigin(mo,x,y,sectors[147].floorheight)
        mo.momx,mo.momy,mo.momz = 0,0,0
        mo.angle = ANGLE_90
        phase,start = "settle",t
    elseif phase == "settle" and t == start+10 then
        phase,start = "charge",t+1
    elseif phase == "charge" and t > start and t < start+70 then
        -- PostThinkFrame sees the next tic's leveltime.
        local at = t-1
        if p.pflags & PF_STARTDASH and step(at) and cart(at)%5 == 0 and not mo.momz then
            charged = $+1
            local found
            for _,s in ipairs(splashes) do if s.t == at then found = true end end
            check(found,"no splash on cartridge tick "..cart(at).." while charging")
        end
    elseif phase == "charge" and t == start+70 then
        check(charged >= 10,"charging splash ticks "..charged)
        -- Sector 121 continues into sector 4: 32 units deep, so a standing
        -- Sonic (48 units) runs through the surface.
        local x,y = inside(121)
        P_ResetPlayer(p)
        P_SetOrigin(mo,x,y-96*F,sectors[121].floorheight)
        mo.momx,mo.momy,mo.momz = 0,0,0
        mo.angle = ANGLE_90
        phase,start = "run",t
    elseif phase == "run" and t == start+90 then
        for _,s in ipairs(splashes) do
            check(step(s.t) and cart(s.t)%5 == 0,"splash on tic "..s.t..", cartridge tick "..cart(s.t))
            check(s.z == s.top,"splash height")
            check(not s.momz,"splash with vertical motion")
            check(s.dash or s.speed > 25*F,"splash at "..s.speed.." units per cartridge tick")
            if s.phase == "run" then fast = $+1 end
        end
        -- Standing in 32 units of water counts as underwater, so the run
        -- stays far below 25 units per cartridge tick and never splashes.
        check(fast == 0,"splashes while running slowly "..fast)
        -- SRB2 handles movement and surface splashes at double size.
        local x,y = inside(147)
        P_ResetPlayer(p)
        mo.destscale = 2*F
        P_SetScale(mo,mo.destscale,true)
        P_SetOrigin(mo,x,y,sectors[147].floorheight)
        mo.momx,mo.momy,mo.momz = 0,0,0
        phase,start = "scaled",t
    elseif phase == "scaled" and t == start+35 then
        check(scaled > 0,"no native splash while charging")
        print("32X splash checked "..#splashes.." failures = "..failures)
        phase = "done"
    end
end)
