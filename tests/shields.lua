-- Load BEFORE the pack on MAPX1. Earn shields from real monitors and use
-- them with Jump and Spin as in SRB32X p_user.c P_MovePlayer (1580-1606).
local F = FRACUNIT
local HZ = 30
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL shields "..leveltime.." "..label)
    end
end

local X,Y = -48*F,-272*F
local press = {}       -- leveltime -> buttons
local base = 0         -- start of the current step
local step = 1
local box,peak,act,crawlas,lastz
local fires = 0

local burning = 0
addHook("MobjSpawn",function(mo) fires = $+1 end,MT_SPINFIRE)
addHook("PostThinkFrame",function()
    for mo in mobjs.iterate() do
        if mo.type == MT_SPINFIRE and not (mo.flags2 & MF2_DONTDRAW) then burning = $+1 end
    end
end)

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd = p.cmd
    cmd.forwardmove,cmd.sidemove,cmd.angleturn = 0,0,0
    cmd.buttons = press[leveltime] or 0
end)

local function at(t,buttons,last)
    for i = t,last or t do press[i] = buttons end
end

local function reset(p)
    P_ResetPlayer(p)
    P_SetOrigin(p.mo,X,Y,0)
    p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
    p.mo.angle = ANGLE_90
end

-- Break a monitor with a homing attack and wait for its icon to award.
local function earn(p,kind,shield)
    local t = leveltime
    if t == base then
        reset(p)
        box = P_SpawnMobj(X,Y+160*F,0,kind)
        at(t+2,BT_JUMP)
        at(t+10,BT_JUMP)
    elseif (p.powers[pw_shield] & SH_NOSTACK) == shield or (shield == SH_FORCE
    and p.powers[pw_shield] & SH_FORCE) then
        check(not box.health,"monitor not broken")
        return true
    elseif t > base+120 then
        check(false,"monitor gave no shield "..shield)
        return true
    end
end

local steps
steps = {
    -- Whirlwind: one uncurled 12-unit jump at 30 Hz, nothing more.
    function(p,mo,t)
        if earn(p,MT_WHIRLWIND_BOX,SH_WHIRLWIND) then return true end
    end,
    function(p,mo,t)
        if t == base then
            reset(p)
            at(t+2,BT_JUMP,t+8)
            at(t+12,BT_SPIN)
            at(t+20,BT_JUMP) at(t+28,BT_SPIN)
        elseif t == base+12 then
            check(not (p.pflags & PF_JUMPED) and p.pflags & PF_THOKKED and mo.state == S_PLAY_FALL
                and mo.height == 48*F,"Whirlwind uncurls")
            -- This tic already took the first step of the new arc.
            act,peak = lastz,mo.z
        elseif t > base+12 and t < base+100 then
            peak = max(peak,mo.z)
            check(not p.homing and (p.powers[pw_shield] & SH_NOSTACK) == SH_WHIRLWIND,
                "second Jump or Spin acted")
            if P_IsObjectOnGround(mo) then
                -- 12 + 11.5 + ... + 0.5 = 150 units, as for a ground jump.
                check(abs(peak-act-150*F) <= F,"Whirlwind rise "..(peak-act)/F)
                return true
            end
        elseif t == base+100 then check(false,"Whirlwind landing") return true end
    end,
    -- A descending jump still qualifies. Walking off a ledge does not.
    function(p,mo,t)
        if t == base then
            reset(p)
            P_SetOrigin(mo,X,Y,96*F)
            mo.momz = -F
            at(t+1,BT_SPIN)
        elseif t == base+1 then
            check(mo.momz < 0 and not (p.pflags & PF_THOKKED),"Whirlwind from a ledge")
            reset(p)
            at(base+3,BT_JUMP,base+7)
            at(base+24,BT_SPIN)
        elseif t == base+23 then
            check(mo.momz < 0 and p.pflags & PF_JUMPED,"descending jump setup")
        elseif t == base+24 then
            check(mo.momz > 9*F and p.pflags & PF_THOKKED and not (p.pflags & PF_JUMPED)
                and mo.height == 48*F,"Whirlwind during descent")
            return true
        end
    end,
    -- Force: stop horizontally, keep falling, once per jump.
    function(p,mo,t)
        if earn(p,MT_FORCE_BOX,SH_FORCE) then return true end
    end,
    function(p,mo,t)
        if t == base then
            reset(p)
            at(t+2,BT_JUMP,t+8)
            at(t+14,BT_SPIN) at(t+20,BT_SPIN)
        elseif t == base+3 then
            mo.momy = 10*F
        elseif t == base+14 then
            check(not mo.momx and not mo.momy and p.pflags & PF_THOKKED,"Force stop")
            act = mo.momz
        elseif t > base+14 and t < base+22 then
            check(not mo.momx and not mo.momy,"Force drift")
            check(mo.momz < act,"Force halted the fall") act = mo.momz
        elseif t == base+22 then
            check(p.powers[pw_shield] == SH_FORCE|1,"Force used up")
            return true
        end
    end,
    -- Elemental: dive straight down with no fire, no landing hop.
    function(p,mo,t)
        if t == base then
            reset(p)
            P_SwitchShield(p,SH_ELEMENTAL)
            at(t+2,BT_JUMP,t+8)
            at(t+14,BT_SPIN)
        elseif t == base+3 then
            mo.momy = 10*F
        elseif t == base+14 then
            check(not mo.momx and not mo.momy,"Elemental keeps horizontal speed")
            check(mo.momz <= -24*F,"Elemental dive "..mo.momz)
        elseif t > base+14 and not act then
            if not P_IsObjectOnGround(mo) then
                check(not mo.momx and not mo.momy,"Elemental drift")
                check(t < base+60,"Elemental never landed")
            else
                act = t
            end
        elseif act and t == act+4 then
            check(P_IsObjectOnGround(mo) and not mo.momz,"Elemental landing hop")
            -- Roll along the ground with the shield: no fire trail.
            mo.momy = 12*F
            at(t+1,BT_SPIN,t+20)
        elseif act and t == act+15 then
            check(P_IsObjectOnGround(mo) and p.pflags & PF_SPINNING,"Elemental roll")
        elseif act and t == act+20 then
            -- SRB2 spawned its ground fire; none of it survived to be drawn.
            check(fires and not burning,"Elemental fire trail "..fires.." "..burning)
            return true
        end
    end,
    -- Armageddon: detonate after a homing attack has spent the jump.
    function(p,mo,t)
        if earn(p,MT_ARMAGEDDON_BOX,SH_ARMAGEDDON) then return true end
    end,
    function(p,mo,t)
        if t == base then
            reset(p)
            crawlas = {}
            crawlas[1] = P_SpawnMobj(X,Y+200*F,0,MT_BLUECRAWLA)
            crawlas[2] = P_SpawnMobj(X-1000*F,Y,0,MT_BLUECRAWLA)
            for _,c in ipairs(crawlas) do c.flags = $|MF_NOTHINK end
            at(t+2,BT_JUMP) at(t+10,BT_JUMP)
            at(t+13,BT_SPIN)
        elseif t == base+12 then
            check(p.homing and p.pflags & PF_THOKKED and mo.tracer == crawlas[1],"Armageddon homing")
        elseif t == base+13 then
            check(not p.powers[pw_shield],"Armageddon after homing")
            check(not crawlas[1].health and not crawlas[2].health,"Armageddon blast")
            return true
        end
    end,
    -- Attraction: no dash on Spin.
    function(p,mo,t)
        if t == base then
            reset(p)
            P_SwitchShield(p,SH_ATTRACT)
            at(t+2,BT_JUMP,t+8)
            at(t+10,BT_SPIN)
        elseif t == base+3 then
            mo.momy = 4*F
            act = mo.momy
        elseif t == base+11 then
            check(abs(mo.momy-act) < F/8 and not mo.momx and not p.homing
                and p.pflags & PF_JUMPED and not (p.pflags & PF_THOKKED),"Attraction dash")
            return true
        end
    end,
}

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or leveltime < 7 then return end
    if leveltime == 7 then base = 7 end
    local f = steps[step]
    if not f then return end
    local done = f(p,p.mo,leveltime)
    lastz = p.mo.z
    if done then
        step,base,act = $+1,leveltime+2,nil
        if not steps[step] then print("32X shields failures = "..failures) end
    end
end)
