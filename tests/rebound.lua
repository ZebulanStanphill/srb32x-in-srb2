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
local pre,touched
local later = {}
local step,base,s = 1,8,{}
addHook("PreThinkFrame",function()
    if not p or not p.mo or not name then return end
    local cmd,t,mo = p.cmd,leveltime,p.mo
    cmd.forwardmove,cmd.sidemove = fwd[t] or 0,0
    cmd.buttons = press[t] or 0
    cmd.angleturn = turn and turn(mo) or 0
    pre = {x=mo.x,y=mo.y,z=mo.z}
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
        if gamemap == spstage_start+2 then x = $-160*F else y = $-144*F end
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
local function guardSteps(p,mo,t)
    if t == 6 or s.next == t then
        local front = not s.front
        if s.front == nil then front = true end
        s.front,s.done,touched = front,nil,nil
        local a = shield.target.angle
        if not front then a = $+ANGLE_180 end
        local x,y = shield.x+FixedMul(60*F,cos(a)),shield.y+FixedMul(60*F,sin(a))
        P_ResetPlayer(p)
        P_SetOrigin(mo,x,y,mo.z)
        P_SetOrigin(mo,x,y,mo.floorz)
        mo.momx,mo.momy,mo.momz = 0,0,0
        local face = (a+ANGLE_180)>>16
        turn = function() return face end
        at(t+1,BT_JUMP,t+12)
        for i = t+1,t+20 do fwd[i] = 50 end
    elseif touched and not s.done and touched.thing == shield then
        s.done = true
        local th = max(F,P_AproxDistance(touched.momx,touched.momy))
        if s.front then
            check(near(mo.momx,FixedMul(th,cos(shield.target.angle)),F/16)
                and near(mo.momy,FixedMul(th,sin(shield.target.angle)),F/16),
                "shield deflection "..mo.momx.." "..mo.momy.." speed "..th)
        else
            check(near(mo.momx,-touched.momx/2,F/16) and near(mo.momy,-touched.momy/2,F/16),
                "shatter recoil "..mo.momx.." from "..touched.momx)
        end
        check(near(mo.momz,-touched.momz/2,F/2),"shield bounce "..mo.momz.." from "..touched.momz)
        check(not p.homing,"shield kept homing")
        check((shield.valid and shield.health > 0) == s.front,"shield break")
        for i = t,t+20 do fwd[i] = nil end
        if s.front then s.next = t+2 else finish("rebound MAPX7") end
    elseif t > 120 then
        check(false,"shield never touched")
        finish("rebound MAPX7")
    end
end

addHook("MapLoad",function()
    p,name,boss,shield,failures = consoleplayer,G_BuildMapName(gamemap),nil,nil,0
    step,base,s,press,fwd,turn,touched,later = 1,8,{},{},{},nil,nil,{}
    for mo in mobjs.iterate() do
        if mo.type == MT_EGGMOBILE or mo.type == MT_EGGMOBILE2 then boss = mo end
        if mo.type == MT_EGGSHIELD and not shield then shield = mo end
    end
    -- Hold the guards still. A_EggShield keeps the shield in front.
    if shield then
        for g in mobjs.iterate() do
            if g.type == MT_EGGGUARD then g.flags = $|MF_NOTHINK end
        end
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
