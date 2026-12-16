-- Drive actual attacks into the placed bosses and controlled targets.
-- The guard check sends contacts directly to both faces of its shield.
local F = FRACUNIT
local p,name,boss,target,failures
local function check(ok,msg)
    if ok then return end
    failures = $+1
    print("32X FAIL "..name.." "..leveltime.." "..msg)
end
local function jumping(x,y,z)
    P_ResetPlayer(p)
    local mo = p.mo
    mo.momx,mo.momy,mo.momz = 0,0,0
    P_SetOrigin(mo,x,y,z)
    p.pflags = $|PF_JUMPED
    mo.state = S_PLAY_JUMP
end
local function curled(spent)
    local mo = p.mo
    check(mo.sprite2 == SPR2_ROLL and mo.height == 31*F and p.pflags & PF_JUMPED
        and not (p.pflags & (PF_SHIELDABILITY|PF_NOJUMPDAMAGE))
        and not p.homing and ((p.pflags & PF_THOKKED) != 0) == spent,"attack curl")
end
local function place(kind,dx)
    local mo = p.mo
    target = P_SpawnMobj(mo.x+dx*F,mo.y,mo.z-110*F,kind)
    target.flags = $|MF_NOGRAVITY|MF_NOTHINK
end
addHook("MapLoad",function()
    p,name,boss,target,failures = consoleplayer,G_BuildMapName(gamemap),nil,nil,0
    for mo in mobjs.iterate() do
        if mo.type == MT_EGGMOBILE or mo.type == MT_EGGMOBILE2 then boss = mo end
    end
end)
addHook("PreThinkFrame",function()
    if not p or not p.mo or not name then return end
    local cmd,t = p.cmd,leveltime
    cmd.angleturn,cmd.buttons,cmd.forwardmove,cmd.sidemove = 0,0,0,0
    if name == "MAPX7" then
        if t != 6 and t != 10 then return end
        local shield
        for mo in mobjs.iterate() do
            if mo.type == MT_EGGSHIELD then shield = mo break end
        end
        local mo = p.mo
        local dx = t == 6 and 96*F or -96*F
        jumping(shield.x+FixedMul(dx,cos(shield.angle)),shield.y+FixedMul(dx,sin(shield.angle)),shield.z+80*F)
        p.homing,mo.tracer,mo.momz = 30,shield,-12*F
        p.pflags = $|PF_THOKKED
        P_TouchSpecialThing(shield,mo,false)
        check(not p.homing and mo.momz == 6*F,"shield deflection")
        check((shield.valid and shield.health > 0) == (t == 6),"shield break")
        return
    end
    if boss then
        if t == 5 then
            if name == "MAPX3" then jumping(boss.x-160*F,boss.y,boss.z+110*F)
            else jumping(boss.x,boss.y-144*F,boss.z+110*F) end
        end
        if t == 7 or t == 18 then cmd.buttons = BT_JUMP end
        return
    end
    if t == 5 then
        P_SwitchShield(p,SH_ELEMENTAL)
        jumping(-48*F,-272*F,270*F)
        place(MT_BLUECRAWLA,0)
    elseif t >= 7 and t <= 19 then cmd.buttons = BT_SPIN
    elseif t == 21 then place(MT_RING_BOX,0)
    elseif t == 22 then cmd.buttons = BT_SPIN
    elseif t == 40 or t == 65 or t == 90 then
        p.powers[pw_shield] = 0
        jumping(-48*F,-272*F,290*F)
        place(t == 90 and MT_FACESTABBER or MT_BLUECRAWLA,160)
    elseif t == 42 or t == 67 or t == 92 then cmd.buttons = BT_JUMP
    elseif t == 69 then cmd.buttons = BT_SPIN
    elseif t == 107 then
        -- Bring the floor to the rebound without resetting jump flags.
        P_RemoveMobj(target)
        P_SetOrigin(p.mo,-48*F,-272*F,4*F)
        p.mo.momx,p.mo.momy,p.mo.momz = 0,0,-6*F
    elseif t == 111 or t == 116 then cmd.buttons = BT_JUMP
    elseif t == 114 then
        target = P_SpawnMobj(p.mo.x+100*F,p.mo.y,0,MT_BLUECRAWLA)
        target.flags = $|MF_NOTHINK
    elseif t == 130 then
        P_SwitchShield(p,SH_ELEMENTAL)
        jumping(-48*F,-272*F,90*F)
    elseif t == 132 then cmd.buttons = BT_SPIN
    elseif t == 148 then
        p.powers[pw_shield] = 0
        jumping(-48*F,-272*F,270*F)
        place(MT_FACESTABBER,160)
        target.health = 1
    elseif t == 150 then cmd.buttons = BT_JUMP
    end
end)
addHook("PostThinkFrame",function()
    if not p or not p.mo or not name or not leveltime then return end
    local t,mo = leveltime,p.mo
    if name == "MAPX7" then
        if t == 12 then print("32X rebound "..name.." failures = "..failures) end
        return
    end
    if mo.skin == "sonic" then
        if t == 12 then
            check((not target.valid or not target.health) and mo.momz < 0
                and p.pflags & PF_SHIELDABILITY,"stock piercing stomp changed")
            print("32X stock rebound failures = "..failures)
        end
        return
    end
    if boss then
        if t == 9 then check(p.homing and mo.tracer == boss,"no boss lock") end
        if t >= 16 and t <= 21 then
            check(boss.health == 7,"boss contact")
            curled(true)
            check(mo.momz > 0 and (name == "MAPX3" and mo.momx < -10*F
                or name == "MAPX6" and mo.momy < -10*F),"boss recoil")
        end
        if t == 24 then print("32X rebound "..name.." failures = "..failures) end
        return
    end
    if t == 9 or t == 23 then
        local down = false
        for orb in mobjs.iterate() do
            if orb.type == MT_ELEMENTAL_ORB and orb.target == mo
            and orb.sprite == SPR_XELE and orb.frame == 4 then down = true end
        end
        check(mo.momz <= -24*F and down,"Elemental descent")
    elseif t == 11 or t == 27 then
        check((not target.valid or not target.health) and mo.momz >= 23*F,"full stomp reversal")
        curled(true)
    elseif t == 20 or t == 35 then
        check(mo.momz > 17*F and mo.z > 360*F,"sustained rebound")
        curled(true)
    elseif t == 44 or t == 69 or t == 94 then
        check(p.homing and mo.tracer == target,"no enemy lock")
    elseif t == 55 then
        check(not target.valid or not target.health,"single hit")
        curled(false)
    elseif t == 70 then
        check(target.valid and target.health,"cancelled too late")
        curled(true)
        P_RemoveMobj(target)
    elseif t == 105 then
        check(target.valid and target.health == 1 and mo.momx < -10*F,"Facestabber recoil")
        curled(true)
    elseif t == 110 then
        check(P_IsObjectOnGround(mo) and not (p.pflags & PF_THOKKED),"landing reset")
    elseif t == 118 then
        check(p.homing and mo.tracer == target,"lock after landing")
    elseif t == 139 then
        check(P_IsObjectOnGround(mo) and not mo.momz and not (p.pflags & PF_THOKKED),"stomp landing")
    elseif t == 152 then
        check(p.homing and mo.tracer == target,"last hit lock")
    elseif t == 164 then
        check((not target.valid or not target.health) and mo.momx < -10*F,"last hit recoil")
        curled(true)
        print("32X rebound "..name.." failures = "..failures)
    end
end)
