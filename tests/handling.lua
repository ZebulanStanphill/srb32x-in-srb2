-- Load BEFORE the pack on MAPX1. Reuse a level patch at the start so walls
-- and height changes don't contaminate the distance totals. Expected values
-- come from SRB32X p_user.c P_MovePlayer (1297-1640), P_PlayerXYMovement
-- (308-366), P_DoSpinDash (736-855) and P_PlayerHitFloor (856-884).
local F = FRACUNIT
local HZ = 30
local X,Y = -48*F,-272*F
local x,y,failures = 0,0,0
local dx,dy = 0,0 -- the last tic's step
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL handling "..leveltime.." "..label)
    end
end
-- The cartridge rolls instead of charging above 5 units per 30 Hz tick.
local ROLL = 5*F*HZ/TICRATE

local function speed(mo) return R_PointToDist2(0,0,mo.momx,mo.momy) end

-- Later steps hold Forward until Sonic reaches a speed band, then press.
local want
addHook("PreThinkFrame",function()
    if not consoleplayer or not consoleplayer.mo or gamemap != spstage_start then return end
    local cmd,t,mo = consoleplayer.cmd,leveltime,consoleplayer.mo
    cmd.forwardmove,cmd.sidemove,cmd.buttons = 0,0,0
    cmd.angleturn = 0
    if t >= 7 and t < 77 or t >= 133 and t < 168 or t >= 245 and t < 280 then
        cmd.forwardmove = 50
    elseif t >= 168 and t < 203 then cmd.forwardmove = -50
    elseif t >= 280 and t < 315 then cmd.sidemove = -50
    elseif want then
        if speed(mo) > want.low and speed(mo) < want.high and not want.pressed then
            want.pressed = t
        end
        if want.pressed then
            if t < want.pressed+want.hold then cmd.buttons = BT_SPIN end
        else
            cmd.forwardmove = 50
        end
    end
end)

local base,step,mark,air,ceiling,again = 330,1
local function reset(p)
    P_ResetPlayer(p)
    P_SetOrigin(p.mo,X,Y,0)
    p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
end
local steps = {
    -- Exactly five starts neither a charge nor a roll (p_user.c:743,785).
    function(p,mo,t)
        if t == base then
            reset(p)
            mo.momx = ROLL
            want = {low=ROLL-1,high=ROLL+1,hold=1}
        else
            check(want.pressed and not (p.pflags & (PF_SPINNING|PF_STARTDASH)),
                "Spin at exactly five "..p.speed)
            want = nil
            return true
        end
    end,
    -- Spin between 5 cartridge units and SRB2's own 5 units per tic rolls.
    function(p,mo,t)
        if t == base then
            reset(p)
            want = {low=ROLL,high=5*F,hold=1}
        elseif want.pressed and t == want.pressed+1 then
            check(p.pflags & PF_SPINNING and not (p.pflags & PF_STARTDASH)
                and mo.state == S_PLAY_ROLL and mo.height == 31*F,"roll just above five cartridge units")
            p.scoreadd = 3
            mark = t
        elseif mark and not (p.pflags & PF_SPINNING) then
            check(not p.scoreadd,"chain survived unroll")
            -- Roll friction of 1/4 per tick soon drops below 5, then
            -- P_DoSpinDash unrolls and stops dead.
            check(t-mark >= 1 and t-mark <= 5 and not mo.momx and not mo.momy,"unroll to a stop "..(t-mark))
            want,mark = nil,nil
            return true
        elseif t > base+120 then
            check(false,"never rolled")
            want = nil
            return true
        end
    end,
    -- Below 5 cartridge units, Spin starts a spindash and stops Sonic.
    function(p,mo,t)
        if t == base then
            reset(p)
            want = {low=2*F,high=ROLL,hold=10}
        elseif want.pressed and t == want.pressed+1 then
            check(p.pflags & PF_STARTDASH and not mo.momx and not mo.momy,"charge below five cartridge units "..p.pflags.." "..mo.momx.." "..mo.momy.." "..p.speed.." "..mo.state)
        elseif want.pressed and t == want.pressed+12 then
            want = nil
            reset(p)
            return true
        elseif t > base+120 then
            check(false,"never charged")
            want = nil
            return true
        end
    end,
    -- In a gap too low to stand, P_DoSpinDash pushes a slow roll along
    -- at 8 units per tick whenever it drops below 5, with no input.
    function(p,mo,t)
        local push = 8*F*HZ/TICRATE
        local d = R_PointToDist2(0,0,dx,dy)
        if t == base then
            reset(p)
            ceiling = mo.subsector.sector.ceilingheight
            mo.subsector.sector.ceilingheight = 44*F
        elseif t > base and not mark then
            if d then
                -- Friction applies after the move, so measure the step.
                check(abs(d-push) < F/64,"crawlspace push "..d)
                mark,air = t,d
            elseif t > base+5 then
                check(false,"never pushed under a low ceiling")
                mo.subsector.sector.ceilingheight = ceiling
                return true
            end
        elseif mark and t < mark+40 then
            check(p.pflags & PF_SPINNING and d > 0 and d < push+F/64,"keep rolling under a low ceiling "..d)
            -- Roll friction runs it down below 5 units, then a new push.
            if d > air and abs(d-push) < F/64 then again = true end
            air = d
        elseif mark then
            check(again,"never pushed again")
            mo.subsector.sector.ceilingheight = ceiling
            return true
        end
    end,
    -- Roll at speed, then drop 24 units. P_PlayerHitFloor keeps the roll
    -- and its speed.
    function(p,mo,t)
        if t == base then
            reset(p)
            want = {low=12*F,high=40*F,hold=1}
        elseif want.pressed and t == want.pressed+3 then
            check(p.pflags & PF_SPINNING and not (p.pflags & PF_STARTDASH),"roll at speed")
            P_MoveOrigin(mo,mo.x,mo.y,24*F)
            mark = t
        elseif mark and t > mark and not air then
            air = speed(mo)
        elseif air and P_IsObjectOnGround(mo) then
            check(t-mark <= 12,"slow landing")
            check(p.pflags & PF_SPINNING and mo.state == S_PLAY_ROLL and speed(mo) > air-F/2,
                "preserve a roll and its momentum on landing "..speed(mo).." from "..air)
            want = nil
            return true
        elseif air then
            air = speed(mo)
            if t > mark+40 then
                check(false,"never landed")
                want = nil
                return true
            end
        end
    end,
}

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t == 7 or t == 133 or t == 245 then x,y = 0,0 end
    dx,dy = mo.x-X,mo.y-Y
    x,y = x+dx,y+dy
    -- Whole-second checkpoints from the cartridge thrust, steering and
    -- drag equations. Allow for fixed-point trig and the last partial step.
    if t == 41 then check(abs(x-253*F) < F,"one-second acceleration")
    elseif t == 76 then check(abs(x-861*F) < 2*F,"two-second acceleration")
    elseif t == 118 then check(abs(x-1180*F) < 5*F and not mo.momx,"coast to rest")
    elseif t == 181 then check(mo.momx < 0 and abs(x-309*F) < 3*F,"reverse braking")
    elseif t == 202 then check(abs(x-177*F) < 4*F,"reverse run")
    elseif t == 314 then
        check(abs(x-517*F) < 4*F and abs(y-302*F) < 4*F,"right-angle turn")
    end
    P_MoveOrigin(mo,X,Y,P_IsObjectOnGround(mo) and 0 or mo.z)
end)

-- Results of the later steps, after the pack's own ThinkFrame.
addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or leveltime < base then return end
    local f = steps[step]
    if not f then return end
    if f(p,p.mo,leveltime) then
        step,base,mark,air = $+1,leveltime+2,nil,nil
        if not steps[step] then print("32X handling failures = "..failures) end
    end
end)
