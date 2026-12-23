-- The cartridge chooses its heading before moving the camera, then looks
-- 64 units past Sonic. SRB2 moves the camera during PlayerAfterThink, so
-- supply the velocity before that step and aim from the resulting position.
local F = FRACUNIT
local auto = PF_ANALOGMODE|PF_DIRECTIONCHAR
local views = {{},{}}
local boss
local deadzone = {CV_FindVar("joy_deadzone"),CV_FindVar("joy_deadzone2")}
local sonic = rawget(_G,"x32sonic") -- player.lua
local function frame(phase,fn) table.insert(sonic.frames[phase],fn) end

local function enabled(p,cam)
    if gamestate != GS_LEVEL or not leveltime or not consoleplayer or not p or not cam.chase
    or (p.pflags & auto) != auto or p.spectator or p.awayviewtics or twodlevel
    or p.powers[pw_carry] == CR_NIGHTSMODE then return false end
    local mo = p.mo
    return mo and mo.valid and mo.skin == "sonic32x" and not (mo.flags2 & MF2_TWOD)
end

-- p_setup.c:516-518 focuses on the map's first Eggmobile, or else its
-- first Egg Slimer, on any map. Of the converted maps only the two boss
-- acts have one. Clients that join a netgame skip MapLoad and take the
-- focus from the server. A pack added during a level finds it the first
-- time the camera needs it.
local looked
local function findBoss()
    if looked then return boss end
    looked = true
    local slimer
    for mo in mobjs.iterate() do
        if mo.type == MT_EGGMOBILE then
            boss = mo
            return boss
        end
        if mo.type == MT_EGGMOBILE2 and not slimer then slimer = mo end
    end
    boss = slimer
    return boss
end
addHook("MapLoad",function()
    views,boss,looked = {{},{}},nil,false
    findBoss()
end)
addHook("NetVars",function(net)
    -- A removed boss archives as nil, but the camera still turns toward
    -- the map's center, where the capsule is.
    local gone
    boss,looked,gone = net(boss,looked,boss != nil and not boss.valid)
    if gone then boss = {valid=false} end
end)

-- Greenflower's postgame visitor uses the cartridge's boss focus
-- (st_main.c:615). The level pack's secrets.lua spawns it.
function sonic.focus(mo) boss,looked = mo,true end

-- Techno Hill 2's 221 lines point the chase camera toward a marker.
-- They never switch to looking through the marker as SRB2's 422 does.
addHook("LinedefExecute",function(line,mo)
    if not mo or not mo.player then return end
    local p = mo.player
    local second = splitscreen and p == secondarydisplayplayer
    if not (second or p == displayplayer) or not enabled(p,second and camera2 or camera) then return end
    local v = views[second and 2 or 1]
    local ticks = line.frontside.rowoffset/F
    v.target,v.untiltic = nil,nil
    if not ticks then return end
    for mt in mapthings.iterate do
        if mt.type == 752 and mt.angle == line.tag then
            v.target = mt.mobj
            if ticks > 0 then v.untiltic = leveltime+ticks*TICRATE/30 end
            break
        end
    end
end,"X32FOCUS")

-- Send camera-relative steering as a regular local input command. Never
-- use the local view in the synced movement code or change a control cvar.
addHook("PlayerCmd",function(p,cmd)
    local second = splitscreen and p == secondarydisplayplayer
    local cam = second and camera2 or camera
    if not (second or p == displayplayer) or not enabled(p,cam) then return end
    local down = second and input.gameControl2Down or input.gameControlDown
    local axis = second and input.joy2Axis or input.joyAxis
    local mouse = second and input.mouse2 or input.mouse
    local v = views[second and 2 or 1]
    v.center = down(GC_CAMRESET) or down(GC_CENTERVIEW)
    local turn = axis(JA_TURN)
    local threshold = JOYAXISRANGE*deadzone[second and 2 or 1].value/F
    if abs(turn) <= threshold then turn = 0 end
    if down(GC_TURNLEFT) then turn = $-JOYAXISRANGE end
    if down(GC_TURNRIGHT) then turn = $+JOYAXISRANGE end
    v.turn = max(-F,min(F,turn*F/JOYAXISRANGE+mouse.dx*F/96))
    if not v.center then cmd.angleturn = cam.angle>>16 end
end)

-- Keep a submerged player visible through the converted acts' opaque pools.
local function poolCamera(mo,cam)
    if not mo.health or not (mo.eflags & MFE_UNDERWATER)
        or mo.z+mo.height > mo.watertop or mo.eflags & MFE_VERTICALFLIP then return end
    local eye = min(mo.z+81*mo.scale,mo.watertop-8*mo.scale)
    local z = eye-cam.height/2
    if cam.z <= z or z < cam.floorz or not cam.subsector then return end
    for pool in cam.subsector.sector.ffloors() do
        if pool.fofflags & FOF_EXISTS and pool.fofflags & FOF_SWIMMABLE
            and pool.topheight == mo.watertop and pool.bottomheight < z then
            cam.z = z
            return
        end
    end
end

local function before(p,cam,v)
    if not enabled(p,cam) or v.mo != p.mo then return end
    cam.momx,cam.momy,cam.momz = v.dx,v.dy,v.dz
end

local function after(p,cam,v)
    if not enabled(p,cam) then
        v.mo,v.target,v.untiltic,v.turn,v.center = nil,nil,nil,nil,nil
        return
    end
    local mo = p.mo
    local scale = mo.scale
    local distance = 192*scale
    local carried = p.powers[pw_carry] == CR_MACESPIN
    local turn = v.turn or 0
    if p.cmd.buttons & BT_CAMLEFT or (carried and p.cmd.sidemove < 0) then turn = -F
    elseif p.cmd.buttons & BT_CAMRIGHT or (carried and p.cmd.sidemove > 0) then turn = F end
    local flip = mo.eflags & MFE_VERTICALFLIP
    local base = mo.z
    if flip then base = $+mo.height end
    local dir = flip and -1 or 1
    local eye = cam.z+cam.height/2
    if not p.exiting and mo.health and P_AproxDistance(P_AproxDistance(cam.x-mo.x,cam.y-mo.y),
        eye-base) > 3*distance then
        P_TeleportCameraMove(cam,mo.x,mo.y,base+dir*61*scale-cam.height/2)
        v.mo = nil
    end
    if v.mo != mo then
        v.mo,v.x,v.y,v.pitch,v.still = mo,cam.x,cam.y,cam.aiming,0
    end
    local level = rawget(_G,"x32level")
    if level and level.act() then poolCamera(mo,cam) end
    local stopped = scale*30/(16*TICRATE)
    if turn or p.cmd.forwardmove or p.cmd.sidemove or p.cmd.buttons & BT_CUSTOM1
    or abs(p.rmomx) > stopped
    or abs(p.rmomy) > stopped or abs(mo.momz) > stopped then v.still = 0
    else v.still = $+1 end
    local idle = not p.exiting and v.still > TICRATE/2
    if v.untiltic and leveltime >= v.untiltic then v.target,v.untiltic = nil,nil end
    local target = findBoss() or v.target
    local heading
    if v.center or (mo.x == v.x and mo.y == v.y) then heading = mo.angle
    elseif target then
        if target.valid and (target.health or target.flags2 & MF2_BOSSFLEE) then
            heading = R_PointToAngle2(v.x,v.y,target.x,target.y)
        else heading = R_PointToAngle2(v.x,v.y,0,0) end
    elseif idle or p.pflags & PF_STARTDASH then heading = mo.angle
    else heading = R_PointToAngle2(v.x,v.y,mo.x,mo.y) end

    -- Match the 30 Hz easing over a 35 Hz tick: 1 - (1-rate)^(30/35).
    local speed = idle and 3527 or 14322
    if p.exiting then distance,speed = 3*distance,3527
    elseif carried then distance = 3*distance/2 end
    local c,s = cos(heading),sin(heading)
    local x,y = mo.x+FixedMul(64*scale,c),mo.y+FixedMul(64*scale,s)
    cam.angle = R_PointToAngle2(cam.x,cam.y,x,y)
    v.x,v.y = cam.x,cam.y
    if mo.health then
        -- SRB32X renders the eye 20 units above its camera origin.
        local z = base+dir*81*scale-cam.height/2
        local mid = R_PointInSubsector(mo.x/2+cam.x/2,mo.y/2+cam.y/2).sector
        if mid.ceilingheight != mid.floorheight and not flip then
            z = min(z,mid.ceilingheight-3*scale-cam.height/2)
        end
        local orbit = FixedMul(16*scale,turn)*30/TICRATE
        v.dx = FixedMul(mo.x-FixedMul(distance,c)-cam.x,speed)-FixedMul(orbit,sin(cam.angle))
        v.dy = FixedMul(mo.y-FixedMul(distance,s)-cam.y,speed)+FixedMul(orbit,cos(cam.angle))
        v.dz = FixedMul(z-cam.z,speed)
        local d = P_AproxDistance(x-cam.x,y-cam.y)
        local pitch = R_PointToAngle2(0,cam.z+cam.height/2-dir*20*scale,d,base+dir*12*scale)
        pitch = max(-ANGLE_45,min(ANGLE_45,pitch))
        v.pitch = $+FixedMul(pitch-v.pitch,7088)
    else
        v.dx,v.dy,v.dz = 0,0,0
    end
    cam.aiming = v.pitch
end

frame("PreThinkFrame",function()
    before(displayplayer,camera,views[1])
    if splitscreen then before(secondarydisplayplayer,camera2,views[2]) end
end)

frame("PostThinkFrame",function()
    after(displayplayer,camera,views[1])
    if splitscreen then after(secondarydisplayplayer,camera2,views[2]) end
end)
