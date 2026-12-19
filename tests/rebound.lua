-- Load before the pack. Jump, home, slam and roll into enemies, monitors,
-- bosses and an Egg Guard's shield with real button presses, then compare
-- each rebound with the cartridge's P_TouchSpecialThing (p_inter.c:291-400),
-- its homing kill (p_user.c:1507-1524) and its Elemental slam
-- (p_user.c:1585-1593), converted to 35 Hz.
local F = FRACUNIT
local HZ = 30
local p,name,boss,shield,failures
local function check(ok,msg)
    if ok then return end
    failures = $+1
    print("32X FAIL "..name.." "..leveltime.." "..msg)
end
local function near(a,b,tol) return abs(a-b) <= tol end
local function hspeed(mo) return P_AproxDistance(mo.momx,mo.momy) end

-- Input for the next PreThinkFrame, by leveltime.
local press,fwd,turn = {},{},nil
local function at(t,buttons,last)
    for i = t,last or t do press[i] = buttons end
end
-- Let go of a held Jump and press Spin.
local function spin(t)
    for i = t,t+40 do press[i] = nil end
    press[t] = BT_SPIN
end
local pre,touched,shieldTouch
local later = {}
local step,base,s = 1,8,{}
-- This hook runs before the pack's, while smooth.lua may still draw a
-- moving object away from its game position, which it keeps in x32shown.
local function spot(mo)
    local g = mo.x32shown
    if g then return {x=g[1],y=g[2],z=g[3]} end
    return {x=mo.x,y=mo.y,z=mo.z}
end
addHook("PreThinkFrame",function()
    if not p or not p.mo or not name then return end
    local cmd,t,mo = p.cmd,leveltime,p.mo
    cmd.forwardmove,cmd.sidemove = fwd[t] or 0,0
    cmd.buttons = press[t] or 0
    cmd.angleturn = turn and turn(mo) or 0
    pre = {x=mo.x,y=mo.y,z=mo.z,spots={}}
    if shield and shield.valid then
        pre.spots.shield = spot(shield)
        local g = shield.target
        if g and g.valid then pre.spots.guard = spot(g) end
    end
    -- The pack sets the pose in its own PostThinkFrame, after this
    -- script's. Check it at the start of the next tic.
    for i,f in ipairs(later) do f(mo) later[i] = nil end
end)

-- Momentum just before a contact, as P_TouchSpecialThing sees it.
addHook("TouchSpecial",function(special,toucher)
    if toucher.player == p and not touched and (special == s.target or special == s.box
    or special == boss or special == shield) then
        touched = {thing=special,momx=toucher.momx,momy=toucher.momy,momz=toucher.momz,
            t=leveltime,health=special.health}
    end
    if toucher.player == p and special == shield then shieldTouch = leveltime end
end)

-- Monitors pop in PIT_CheckThing without P_TouchSpecialThing. The player's
-- MobjThinker runs after every PlayerThink hook and before the move.
local before
addHook("MobjThinker",function(mo)
    if mo.player == p then before = {momx=mo.momx,momy=mo.momy,momz=mo.momz,t=leveltime} end
end,MT_PLAYER)

local function curled(spent,label)
    local mo = p.mo
    check((mo.state == S_PLAY_JUMP or mo.state == S_PLAY_ROLL) and mo.height == 31*F
        and p.pflags & PF_JUMPED and not (p.pflags & (PF_SHIELDABILITY|PF_NOJUMPDAMAGE))
        and not p.homing and ((p.pflags & PF_THOKKED) != 0) == spent,label.." curl")
    later[#later+1] = function(mo) check(mo.sprite2 == SPR2_ROLL,label.." curled pose") end
end

-- One cartridge homing step from the position before input, at 30 units
-- a tick normalized by the approximate 3D distance (p_user.c:1060-1082).
local function homingStep(mo,target,label)
    local dx,dy,dz = target.x-pre.x,target.y-pre.y,target.z-pre.z
    local dist = P_AproxDistance(P_AproxDistance(dx,dy),dz)
    local ns = 30*F*HZ/TICRATE
    local ex,ey,ez = FixedMul(FixedDiv(dx,dist),ns),FixedMul(FixedDiv(dy,dist),ns),FixedMul(FixedDiv(dz,dist),ns)
    check(near(mo.momx,ex,F/64) and near(mo.momy,ey,F/64),
        label.." homing step "..mo.momx.." "..mo.momy.." expected "..ex.." "..ey)
    check(near(mo.momz,ez,F/2),label.." homing descent "..mo.momz.." expected "..ez)
end

local function target(kind,x,y,z)
    local t = P_SpawnMobj(x,y,z,kind)
    t.flags = $|MF_NOTHINK|MF_NOGRAVITY
    return t
end
local function ahead(mo,kind,dist)
    return target(kind,mo.x+FixedMul(dist,cos(mo.angle)),mo.y+FixedMul(dist,sin(mo.angle)),mo.floorz)
end
local function orbDown(mo)
    for orb in mobjs.iterate() do
        if orb.type == MT_ELEMENTAL_ORB and orb.target == mo and orb.sprite == SPR_XELE then
            return orb.frame == 4
        end
    end
    return false
end

local X,Y = -48*F,-272*F
local function reset(p)
    P_ResetPlayer(p)
    P_SetOrigin(p.mo,X,Y,0)
    p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
    p.powers[pw_shield] = 0
end

-- Cartridge gravity is half a unit per 30 Hz tick. Seven SRB2 tics are
-- six cartridge ticks: 3 units of speed, sampled as 3*30/35 per tic.
local ARC = 3*F*HZ/TICRATE
local slamSpeed = -28*F*HZ/TICRATE

local steps = {
    -- An Elemental slam stops horizontal motion and drops at 28 units a
    -- tick. On bare floor Sonic just lands, without SRB2's shield bounce.
    function(p,mo,t)
        if t == base then
            reset(p)
            P_SwitchShield(p,SH_ELEMENTAL)
            at(t+1,BT_JUMP,t+30)
            for i = t+1,t+30 do fwd[i] = 50 end
        elseif t > base+1 and not s.slam and mo.momz <= 0 and not s.pressed then
            check(hspeed(mo) > F/2,"no air movement before the slam")
            s.pressed = t
            spin(t)
            for i = t,t+30 do fwd[i] = nil end
        elseif s.pressed and t == s.pressed+1 then
            check(not mo.momx and not mo.momy and mo.momz <= slamSpeed and mo.momz > slamSpeed-F
                and p.pflags & PF_THOKKED,"Elemental slam "..mo.momx.." "..mo.momz)
            s.slam = t
        elseif s.slam and not s.landed then
            if P_IsObjectOnGround(mo) then
                check(not mo.momz and not (p.pflags & (PF_THOKKED|PF_JUMPED|PF_SHIELDABILITY)),
                    "stomp landing "..mo.momz.." "..p.pflags)
                s.landed = t
            else
                later[#later+1] = function(mo) check(orbDown(mo),"Elemental descent pose") end
                check(t < s.slam+20,"slam never landed")
                if t >= s.slam+20 then return true end
            end
        elseif s.landed and t == s.landed+4 then
            check(P_IsObjectOnGround(mo) and not mo.momz,"bounced off the floor")
            return true
        end
    end,
    -- Slam onto a Crawla: the full descent reverses into a 30 Hz arc.
    -- The bounce clears PF_ELEMENTALBOUNCE (p_user.c:1626), so a second
    -- slam while rising stomps a monitor too.
    function(p,mo,t)
        if t == base then
            reset(p)
            P_SwitchShield(p,SH_ELEMENTAL)
            at(t+1,BT_JUMP,t+30)
        elseif t > base+1 and not s.pressed and mo.momz <= 0 then
            s.pressed = t
            spin(t)
            s.target = target(MT_BLUECRAWLA,mo.x,mo.y,0)
            touched = nil
        elseif s.pressed and not s.hit then
            if touched then
                s.hit = touched
            s.hit.t = t
                check(touched.thing == s.target and touched.momz <= slamSpeed,"slam contact "..touched.momz)
                check(not s.target.valid or not s.target.health,"slam kill")
                check(near(mo.momz,-touched.momz,F/2),"full stomp reversal "..mo.momz.." from "..touched.momz)
                curled(true,"stomp")
            elseif t > s.pressed+20 then
                check(false,"slam missed")
                return true
            end
        elseif s.hit and t == s.hit.t+1 then
            s.v = mo.momz
        elseif s.hit and t == s.hit.t+8 then
            check(mo.momz > 0 and near(s.v-mo.momz,ARC,F/8),"30 Hz rebound arc "..(s.v-mo.momz))
            later[#later+1] = function(mo) check(not orbDown(mo),"rising in the descent pose") end
            spin(t)
            s.again,touched = t,nil
        elseif s.again and t == s.again+1 then
            check(mo.momz <= slamSpeed and not mo.momx and not mo.momy,"second slam "..mo.momz)
            s.box = target(MT_RING_BOX,mo.x,mo.y,0)
        elseif s.box and not s.box.health then
            check(before.t == t-1 and before.momz <= slamSpeed,"second slam contact")
            check(near(mo.momz,-before.momz,F/2),"monitor reversal "..mo.momz.." from "..before.momz)
            curled(true,"monitor")
            return true
        elseif s.box and t > s.again+40 then
            check(false,"second slam missed")
            return true
        end
    end,
    -- A plain jump onto a Crawla reverses the descent into the same 30 Hz
    -- arc. Holding Jump keeps the whole bounce. Letting go before the
    -- contact halves it on the next tick (p_user.c:1126-1129).
    function(p,mo,t)
        if t == base then
            reset(p)
            s.held = not s.held
            at(t+1,BT_JUMP,t+200)
        elseif t > base+1 and not s.target and mo.momz <= 0 then
            -- Past the peak, letting go leaves PF_STARTJUMP set.
            if not s.held then for i = t,base+200 do press[i] = nil end end
            s.target = target(MT_BLUECRAWLA,mo.x,mo.y,0)
            touched = nil
        elseif s.target and not s.hit then
            if touched then
                s.hit = touched
                s.hit.t = t
                check(not s.target.valid or not s.target.health,"stomp kill")
                check(near(mo.momz,-touched.momz,F/2),"stomp reversal "..mo.momz.." from "..touched.momz)
                curled(false,"stomp")
            elseif t > base+80 then
                check(false,"stomp missed")
                return true
            end
        elseif s.hit and t == s.hit.t+1 then
            -- SRB2's gravity follows, which the pack takes back at the next sample.
            local v = s.held and -s.hit.momz or -s.hit.momz/2
            local sampled = mo.momz-P_GetMobjGravity(mo)
            check(near(sampled,v,F/2),(s.held and "held" or "cut").." stomp bounce "..sampled.." expected "..v)
            s.v = mo.momz
        elseif s.hit and t == s.hit.t+8 then
            check(mo.momz > 0 and near(s.v-mo.momz,ARC,F/8),"30 Hz stomp arc "..(s.v-mo.momz))
            for i = t,base+200 do press[i] = nil end
            if s.held then
                -- Run this step again with Jump released before the contact.
                base,s.target,s.hit = t+2,nil,nil
                return
            end
            return true
        end
    end,
    -- A homing kill halves the speed, rebounds at 8 units or more and
    -- frees the air move (p_user.c:1507-1524).
    function(p,mo,t)
        if t == base then
            reset(p)
            s.target = ahead(mo,MT_BLUECRAWLA,160*F)
            at(t+1,BT_JUMP,t+6) at(t+10,BT_JUMP)
            touched = nil
        elseif t == base+11 then
            check(p.homing and mo.tracer == s.target,"no enemy lock")
            if mo.tracer == s.target then homingStep(mo,s.target,"enemy") end
        elseif t > base+11 and touched and not s.hit then
            s.hit = touched
            s.hit.t = t
            check(touched.thing == s.target and (not s.target.valid or not s.target.health),"homing kill")
            check(near(mo.momx,touched.momx/2,F/64) and near(mo.momy,touched.momy/2,F/64),
                "homing kill halves speed "..mo.momx.." from "..touched.momx)
            curled(false,"homing kill")
        elseif s.hit and t == s.hit.t+1 then
            -- P_TouchSpecialThing reversed the descent. The next cartridge
            -- tick halves it, to at least 8 units. SRB2 has since added its
            -- own gravity, which the pack takes back at the next sample.
            local up = max(8*F,-touched.momz*TICRATE/(2*HZ))*HZ/TICRATE
            local v = mo.momz-P_GetMobjGravity(mo)
            check(v <= up and v > up-F/2,"homing kill rebound "..v.." expected "..up)
        elseif s.hit and P_IsObjectOnGround(mo) then
            return true
        elseif t > base+120 then
            check(false,s.hit and "no landing" or "homing missed")
            return true
        end
    end,
    -- Same target, but cancel just before contact. The hit still kills
    -- the Crawla and keeps horizontal momentum at the cost of the lock.
    function(p,mo,t)
        if t == base then
            reset(p)
            s.target = ahead(mo,MT_BLUECRAWLA,160*F)
            at(t+1,BT_JUMP,t+6) at(t+10,BT_JUMP)
            touched = nil
        elseif touched then
            check(s.cancel and touched.thing == s.target and not s.target.health,"cancelled hit")
            check(hspeed(mo) > 10*F and near(hspeed(mo),hspeed(touched),F/64),
                "cancelled hit lost momentum")
            curled(true,"cancelled hit")
            return true
        elseif p.homing and not s.cancel and P_AproxDistance(mo.x-s.target.x,mo.y-s.target.y) < 60*F then
            s.cancel = t
            at(t,BT_SPIN,t+2)
        elseif t > base+28 then
            check(false,"cancelled hit missed")
            return true
        end
    end,
    -- Spin cancels a lock without refunding the air move.
    function(p,mo,t)
        if t == base then
            reset(p)
            s.target = ahead(mo,MT_BLUECRAWLA,250*F)
            at(t+1,BT_JUMP,t+6) at(t+10,BT_JUMP) at(t+13,BT_SPIN) at(t+16,BT_JUMP)
        elseif t == base+11 then
            check(p.homing and mo.tracer == s.target,"no lock to cancel")
        elseif t == base+14 then
            check(s.target.valid and s.target.health and not p.homing,"Spin cancel")
            curled(true,"cancel")
        elseif t == base+17 then
            check(not p.homing,"homed again after a cancel")
            P_RemoveMobj(s.target)
            return true
        end
    end,
    -- A multi-hit enemy reverses horizontal speed and leaves the attack
    -- spent (p_inter.c:341-345, 685-689). Landing frees it again.
    function(p,mo,t)
        if t == base then
            reset(p)
            s.target = ahead(mo,MT_FACESTABBER,160*F)
            at(t+1,BT_JUMP,t+6) at(t+10,BT_JUMP)
            touched = nil
        elseif t == base+11 then
            check(p.homing and mo.tracer == s.target,"no Facestabber lock")
        elseif t > base+11 and touched and not s.hit then
            s.hit = touched
            s.hit.t = t
            check(touched.thing == s.target and s.target.health == touched.health-1,"Facestabber hit")
            check(near(mo.momx,-touched.momx,F/32) and near(mo.momy,-touched.momy,F/32),
                "Facestabber recoil "..mo.momx.." from "..touched.momx)
            check(mo.momz > 0,"Facestabber bounce "..mo.momz)
            curled(true,"Facestabber")
            at(t+3,BT_JUMP)
        elseif s.hit and t == s.hit.t+4 then
            check(not p.homing,"locked again after a multi-hit")
        elseif s.hit and not s.landed and P_IsObjectOnGround(mo) then
            check(not (p.pflags & (PF_THOKKED|PF_JUMPED)),"landing reset")
            s.landed = t
            P_RemoveMobj(s.target)
            s.target = ahead(mo,MT_BLUECRAWLA,160*F)
            at(t,BT_JUMP,t+5) at(t+9,BT_JUMP)
        elseif s.landed and t == s.landed+10 then
            check(p.homing and mo.tracer == s.target,"lock after landing")
        elseif s.landed and t > s.landed+10 and P_IsObjectOnGround(mo) then
            check(not s.target.valid or not s.target.health,"second target")
            return true
        elseif t > base+200 then
            check(false,"Facestabber step stalled")
            return true
        end
    end,
    -- The last hit on a multi-hit enemy still recoils.
    function(p,mo,t)
        if t == base then
            reset(p)
            s.target = ahead(mo,MT_FACESTABBER,160*F)
            s.target.health = 1
            at(t+1,BT_JUMP,t+6) at(t+10,BT_JUMP)
            touched = nil
        elseif t == base+11 then
            check(p.homing and mo.tracer == s.target,"last hit lock")
        elseif t > base+11 and touched then
            check(not s.target.valid or not s.target.health,"last hit")
            check(near(mo.momx,-touched.momx,F/32) and near(mo.momy,-touched.momy,F/32),
                "last hit recoil "..mo.momx.." from "..touched.momx)
            curled(true,"last hit")
            return true
        elseif t > base+60 then
            check(false,"last hit missed")
            return true
        end
    end,
}

local function finish(label)
    print("32X "..label.." failures = "..failures)
    name = nil
end

-- Bosses take one hit per attack and push Sonic back (p_inter.c:341-345).
local function bossSteps(p,mo,t)
    if t == 6 then
        local x,y = boss.x,boss.y
        -- The Egg Slimer's orbit heads south for its first 256 ticks
        -- (A_Boss2Chase), toward Sonic. Start far enough ahead of it that
        -- the homing attack takes more than a tick.
        if gamemap == spstage_start+2 then x = $-160*F else y = $-288*F end
        P_ResetPlayer(p)
        P_SetOrigin(mo,x,y,boss.floorz)
        P_SetOrigin(mo,x,y,mo.floorz)
        mo.momx,mo.momy,mo.momz = 0,0,0
        turn = function(mo) return R_PointToAngle2(mo.x,mo.y,boss.x,boss.y)>>16 end
        at(t+1,BT_JUMP,t+40)
        touched = nil
    elseif t > 8 and not s.pressed and mo.z+20*F >= boss.z then
        -- Let go of the jump for a tic, then press it again.
        for i = t,t+40 do press[i] = nil end
        s.pressed = t+1
        at(t+1,BT_JUMP)
    elseif s.pressed and t == s.pressed+1 then
        check(p.homing and mo.tracer == boss,"no boss lock")
    elseif s.pressed and touched and not s.hit then
        s.hit = touched
            s.hit.t = t
        check(touched.thing == boss and boss.health == touched.health-1,"boss contact "..boss.health)
        check(near(mo.momx,-touched.momx,F/32) and near(mo.momy,-touched.momy,F/32)
            and hspeed(mo) > 10*F,"boss recoil "..mo.momx.." "..mo.momy.." from "..touched.momx.." "..touched.momy)
        check(mo.momz > 0,"boss bounce")
        curled(true,"boss")
        at(t+2,BT_JUMP)
    elseif s.hit and t == s.hit.t+3 then
        check(not p.homing,"relocked the boss")
    elseif s.hit and t == s.hit.t+8 then
        check(boss.health == s.hit.health-1,"second boss hit")
        finish("rebound "..G_BuildMapName(gamemap))
    elseif t > 60 then
        check(false,"boss never hit")
        finish("rebound "..G_BuildMapName(gamemap))
    end
end

-- The front of an Egg Guard's shield turns Sonic along its facing at his
-- own speed. The back shatters and halves his speed (p_inter.c:349-385).
-- Both halve and reverse his vertical speed and end homing. The guard
-- (MF2_ENEMY) and its shield (MF2_SHOOTABLE, one hit point) are homing
-- targets (p_user.c:920-991), and so is a shattered shield, which keeps
-- its hit point and can be shattered again (p_inter.c:370-384). That
-- restarts its TICRATE/2 = 15 ticks and relaunches it at 3 units along its
-- facing and 4 up. A second shield, alone, is approached from behind,
-- where its guard is the nearer target.
local function cartTick() return (leveltime-1)*HZ/TICRATE != (leveltime-2)*HZ/TICRATE end
local function place(p,mo,sh,back,dist)
    for i = leveltime,leveltime+80 do press[i],fwd[i] = nil,nil end
    local a = sh.target.angle
    if back then a = $+ANGLE_180 end
    local x,y = sh.x+FixedMul(dist,cos(a)),sh.y+FixedMul(dist,sin(a))
    P_ResetPlayer(p)
    P_SetOrigin(mo,x,y,mo.z)
    P_SetOrigin(mo,x,y,mo.floorz)
    mo.momx,mo.momy,mo.momz = 0,0,0
    local face = (a+ANGLE_180)>>16
    turn = function() return face end
end
-- The homing step from the positions before this tic's movement.
local function homedAt(mo,spot,label)
    check(spot,label.." target missing")
    if spot then homingStep(mo,spot,label) end
end
local function contact(p,mo,label,front)
    local th = max(F,P_AproxDistance(touched.momx,touched.momy))
    local a = shield.angle
    if front then
        check(near(mo.momx,FixedMul(th,cos(a)),F/16) and near(mo.momy,FixedMul(th,sin(a)),F/16),
            label.." deflection "..mo.momx.." "..mo.momy.." speed "..th)
    else
        check(near(mo.momx,-touched.momx/2,F/16) and near(mo.momy,-touched.momy/2,F/16),
            label.." recoil "..mo.momx.." from "..touched.momx)
    end
    check(near(mo.momz,-touched.momz/2,F/2),label.." bounce "..mo.momz.." from "..touched.momz)
    check(not p.homing,label.." kept homing")
    check(shield.valid and (shield.state == S_EGGSHIELDBREAK) == not front,label.." shield break")
end
local guardSteps
local stages = {
    -- A plain jump into the front, then into the back.
    jump = function(p,mo,t,front)
        if not s.start then
            s.start = t
            place(p,mo,shield,not front,60*F)
            at(t+2,BT_JUMP,t+13)
            for i = t+2,t+21 do fwd[i] = 50 end
        elseif touched and touched.thing == shield then
            contact(p,mo,front and "front" or "shatter",front)
            for i = t,t+20 do fwd[i] = nil end
            return true
        elseif t > s.start+60 then
            check(false,"shield never touched")
            return true
        end
    end,
    -- Jump, then press Jump again in midair 160 units away.
    home = function(p,mo,t,back,target,label)
        if not s.start then
            s.start = t
            place(p,mo,shield,back,160*F)
            at(t+2,BT_JUMP,t+7) at(t+11,BT_JUMP)
        elseif t == s.start+12 then
            homedAt(mo,pre.spots[target],label)
        elseif touched and touched.thing == shield and not s.hit then
            s.hit = t
            contact(p,mo,label,not back)
            s.away = {momx=mo.momx,momy=mo.momy}
        elseif s.hit and (back or t == s.hit+2) then
            -- No homing pulls him back toward the shield. Behind it he
            -- keeps shattering it while they overlap.
            if back then return true end
            check(FixedMul(mo.momx,s.away.momx)+FixedMul(mo.momy,s.away.momy) > 0
                and hspeed(mo) > hspeed(s.away)/2,label.." steered after the contact")
            return true
        elseif t > s.start+60 then
            check(false,label.." never touched")
            return true
        end
    end,
    -- Right after the back shatter, home onto the shattered shield. The
    -- guard goes, so the shield is the nearest target.
    rehit = function(p,mo,t)
        if not s.start then
            s.start = t
            P_RemoveMobj(shield.target)
            for i = t,t+40 do press[i] = nil end
            at(t+2,BT_JUMP)
        elseif t == s.start+3 then
            homedAt(mo,pre.spots.shield,"shattered shield")
        elseif touched and touched.thing == shield and not s.hit then
            s.hit = t
            contact(p,mo,"second shatter",false)
            -- P_RunMobjBase follows P_PlayerThink (p_tick.c:366-382), so in
            -- a cartridge tick the shield already made its first move:
            -- friction 0xd240 on the floor (p_base.c:385-411), then rise
            -- and gravity GRAVITY/2 (p_base.c:481-583).
            local sh, a, speed, up = shield, shield.angle, 3*F, 4*F
            if cartTick() then
                if pre.spots.shield.z <= shield.floorz then speed = FixedMul($,0xd240) end
                up = $-F/2
            end
            later[#later+1] = function()
                check(sh.valid and sh.momz == up and near(sh.momx,FixedMul(speed,cos(a)),2)
                    and near(sh.momy,FixedMul(speed,sin(a)),2),
                    "second shatter launch "..sh.momx.." "..sh.momy.." "..sh.momz
                    .." expected speed "..speed.." up "..up)
            end
        end
        if s.hit then
            -- Each touch while they overlap shatters it again. Count the
            -- cartridge ticks from the last one, which counts its own.
            if shieldTouch == t-1 then s.ticks = 0 end
            if cartTick() then s.ticks = $+1 end
            if not shield.valid then
                check(s.ticks == 15,"shattered again for "..s.ticks.." ticks, expected 15")
                return true
            end
            check(s.ticks < 15,"second shatter outlived 15 ticks")
        elseif t > s.start+40 then
            check(false,"shattered shield never hit again")
            return true
        end
    end,
}
local order = {
    {stages.jump,true},
    {stages.home,false,"shield","front homing"},
    {stages.jump,false},
    {stages.rehit},
    {stages.home,true,"guard","back homing",true},
}
function guardSteps(p,mo,t)
    if t < 6 then return end
    local stage = order[s.stage or 1]
    if not stage then return end
    if stage[5] and shield != s.second then
        shield = s.second
    end
    local f = stage[1]
    if f(p,mo,t,stage[2],stage[3],stage[4]) then
        local n = (s.stage or 1)+1
        local second = s.second
        s = {stage=n,second=second}
        touched = nil
        if not order[n] then finish("rebound MAPX7") end
    end
end

addHook("MapLoad",function()
    p,name,boss,shield,failures = consoleplayer,G_BuildMapName(gamemap),nil,nil,0
    step,base,s,press,fwd,turn,touched,later = 1,8,{},{},{},nil,nil,{}
    local guards = {}
    for mo in mobjs.iterate() do
        if mo.type == MT_EGGMOBILE or mo.type == MT_EGGMOBILE2 then boss = mo end
        if mo.type == MT_EGGSHIELD and not shield then shield = mo end
        if mo.type == MT_EGGGUARD then guards[#guards+1] = mo end
    end
    -- Hold the guards still. A_EggShield keeps the shield in front.
    -- The second shield's guard is the one farthest from any other.
    local far = 0
    for _,g in ipairs(guards) do
        g.flags = $|MF_NOTHINK
        local gap
        for _,o in ipairs(guards) do
            if o != g then
                local d = R_PointToDist2(g.x,g.y,o.x,o.y)
                if not gap or d < gap then gap = d end
            end
        end
        if gap and gap > far and g.tracer != shield then far,s.second = gap,g.tracer end
    end
end)

addHook("PostThinkFrame",function()
    if not p or not p.mo or not name or not leveltime then return end
    local t,mo = leveltime,p.mo
    if name == "MAPX7" then return guardSteps(p,mo,t) end
    if boss then return bossSteps(p,mo,t) end
    if gamemap != spstage_start then return end
    if mo.skin == "sonic" then
        -- SRB2's own Elemental stomp pierces enemies.
        if t == 8 then
            reset(p)
            P_SwitchShield(p,SH_ELEMENTAL)
            at(t+1,BT_JUMP,t+30)
        elseif t > 9 and not s.pressed and mo.momz <= 0 then
            s.pressed = t
            spin(t)
            s.target = target(MT_BLUECRAWLA,mo.x,mo.y,0)
            touched = nil
        elseif s.pressed and touched then
            check((not s.target.valid or not s.target.health) and mo.momz < 0
                and p.pflags & PF_SHIELDABILITY,"stock piercing stomp changed")
            print("32X stock rebound failures = "..failures)
            name = nil
        elseif t > 80 then
            check(false,"stock stomp missed")
            print("32X stock rebound failures = "..failures)
            name = nil
        end
        return
    end
    if t < base then return end
    local f = steps[step]
    if not f then return end
    if f(p,mo,t) then
        step,base,s = $+1,t+2,{}
        if not steps[step] then finish("rebound "..name) end
    end
end)
