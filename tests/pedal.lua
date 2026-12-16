-- Load BEFORE the pack to supply synced input before its PreThinkFrame hook.
-- Stand on the same piece of level ground as the handling test.
local F = FRACUNIT
local total,failures = 0,0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL "..label)
    end
end

addHook("PreThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo or gamemap != spstage_start or t < 7 then return end
    local mo,cmd = p.mo,p.cmd
    cmd.forwardmove,cmd.sidemove,cmd.angleturn,cmd.buttons = 0,0,0,BT_CUSTOM1
    if mo.skin != "sonic32x" then return end
    if t == 42 then cmd.buttons = 0 end
    if t == 45 or t == 50 or t == 55 or t == 60 or t == 65 then
        P_ResetPlayer(p)
        mo.momx,mo.momy,mo.momz = 0,0,0
        mo.x32move = nil
    end
    if t == 45 then cmd.angleturn = 16384
    elseif t == 50 then cmd.sidemove = -50
    elseif t == 55 then
        mo.momx = 12*F
        cmd.forwardmove = -50
    elseif t == 60 then
        -- Curl with a real Spin press at speed.
        mo.momy = 10*F
        cmd.buttons = $|BT_SPIN
    elseif t == 65 then
        P_SetOrigin(mo,-48*F,-272*F,8*F)
        mo.momx,mo.momz = 12*F,-5*F
    end
end)

local before,rolled
addHook("ThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo or gamemap != spstage_start or t < 7 then return end
    local mo = p.mo
    if mo.skin != "sonic32x" then
        if t == 41 then
            check(not (mo.momx or mo.momy or p.cmd.forwardmove),"stock character moved")
            print("32X stock pedal failures = "..failures)
        end
        return
    end
    total = $+mo.x+48*F
    if t == 41 then
        check(abs(total-253*F) < F,"forward acceleration")
        before = mo.momx
    elseif t == 42 then check(mo.momx < before,"release drag")
    elseif t == 45 then check(mo.momy > F/2 and abs(mo.momx) < F/100,"command heading")
    elseif t == 50 then
        check(mo.momx > 0 and abs(4*mo.momx-mo.momy) < F/100,"quarter influence")
    elseif t == 55 then
        check(abs(mo.momx-1085*F/100) < F/20,"no extra reverse braking")
    elseif t == 61 then rolled = {mo.momx,mo.momy}
    elseif t == 63 then
        check(p.pflags & PF_SPINNING and mo.state == S_PLAY_ROLL,"Spin did not curl")
        -- The press tick still moves normally. After that the roll keeps
        -- its motion under the pedal.
        check(abs(mo.momy-10*F) < F/8 and abs(mo.momx) < F/8,"roll start speed")
        check(abs(mo.momx-rolled[1]) < F/100 and abs(mo.momy-rolled[2]) < F/100,
            "roll without drag or thrust")
    elseif t == 67 then
        check(P_IsObjectOnGround(mo) and mo.momx > 12*F,"landing speed")
        -- tests/springlock.lua checks the spring input lock with a real spring.
        print("32X pedal failures = "..failures)
    end
    if t < 65 or t > 67 then P_MoveOrigin(mo,-48*F,-272*F,0) end
end)
