-- Local gameplay only, no attract replay. Reuse a level patch at the X1
-- start so walls and height changes don't contaminate the distance totals.
local F = FRACUNIT
local x,y,failures = 0,0,0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL "..label)
    end
end

addHook("PreThinkFrame",function()
    if not consoleplayer or gamemap != spstage_start then return end
    local cmd,t = consoleplayer.cmd,leveltime
    cmd.forwardmove,cmd.sidemove,cmd.buttons = 0,0,0
    cmd.angleturn = 0
    if t >= 7 and t < 77 or t >= 133 and t < 168 or t >= 245 and t < 280 then
        cmd.forwardmove = 50
    elseif t >= 168 and t < 203 then cmd.forwardmove = -50
    elseif t >= 280 and t < 315 then cmd.sidemove = -50
    elseif t == 351 then cmd.buttons = BT_SPIN end
end)

local ceiling
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t == 7 or t == 133 or t == 245 then x,y = 0,0 end
    x,y = x+mo.x+48*F,y+mo.y+272*F
    -- Whole-second checkpoints from the cartridge thrust, steering and
    -- drag equations. Allow for fixed-point trig and the last partial step.
    if t == 41 then check(abs(x-253*F) < F,"one-second acceleration")
    elseif t == 76 then check(abs(x-861*F) < 2*F,"two-second acceleration")
    elseif t == 118 then check(abs(x-1180*F) < 5*F and not mo.momx,"coast to rest")
    elseif t == 181 then check(mo.momx < 0 and abs(x-309*F) < 3*F,"reverse braking")
    elseif t == 202 then check(abs(x-177*F) < 4*F,"reverse run")
    elseif t == 314 then
        check(abs(x-517*F) < 4*F and abs(y-302*F) < 4*F,"right-angle turn")
    elseif t == 350 then
        mo.momx,mo.momy = 9*F/2,0
    elseif t == 351 then
        check(p.pflags & PF_SPINNING and not (p.pflags & PF_STARTDASH) and mo.momx > 4*F,
            "roll just above five cartridge units")
    elseif t == 354 then
        check(not (p.pflags & PF_SPINNING) and not mo.momx,"unroll to a stop")
    elseif t == 360 then
        P_ResetPlayer(p)
        mo.momx,mo.momy = 0,0
        ceiling = mo.subsector.sector.ceilingheight
        mo.subsector.sector.ceilingheight = 44*F
    elseif t == 364 then
        check(p.pflags & PF_SPINNING and R_PointToDist2(0,0,mo.momx,mo.momy) > 5*F
            and R_PointToDist2(0,0,mo.momx,mo.momy) < 7*F,
            "keep moving under a low ceiling")
        mo.subsector.sector.ceilingheight = ceiling
    elseif t == 368 then
        P_ResetPlayer(p)
        mo.momx,mo.momy,mo.momz = 12*F,0,-5*F
        p.pflags = $|PF_SPINNING
        mo.state = S_PLAY_ROLL
        P_SetOrigin(mo,-48*F,-272*F,8*F)
        return
    elseif t == 370 then
        check(P_IsObjectOnGround(mo) and p.pflags & PF_SPINNING and mo.momx > 11*F,
            "preserve a roll and its momentum on landing")
        print("32X handling failures = "..failures)
    end
    if t < 368 then P_MoveOrigin(mo,-48*F,-272*F,0) end
end)
