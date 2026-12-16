-- Load after the add-on in a disposable single-player MAPX1 session.
-- This test drives the controls and temporarily raises the first step.
local F = FRACUNIT
local peak = 0
local failures = 0

local function check(ok, label)
    if not ok then
        failures = $ + 1
        print("32X FAIL "..label)
    end
end

-- Apply each command once per simulation tic, even if several share a draw.
addHook("PreThinkFrame",function()
    if not consoleplayer then return end
    local cmd = consoleplayer.cmd
    cmd.buttons = 0
    cmd.forwardmove = 0
    local t = leveltime
    if (t >= 3 and t < 60) or t == 70 or (t >= 115 and t < 215)
    or (t >= 224 and t < 260) then
        cmd.buttons = $|BT_JUMP
    end
    if t >= 224 and t < 252 then cmd.forwardmove = 50 end
    if t >= 270 and t < 305 then cmd.buttons = $|BT_SPIN end
end)

addHook("ThinkFrame", function()
    local p = consoleplayer
    if not (p and p.mo and p.mo.valid) then return end
    local mo, t = p.mo, leveltime
    peak = max(peak, mo.z)
    if t == 2 then
        check(mo.skin == "sonic32x" and mo.z == 0, "character and start")
    elseif t == 30 then
        -- 24 ascending cartridge steps, 12 + 11.5 + ... + 0.5
        check(mo.z == 150*F+1 and mo.height == 31*F, "standing apex and hitbox")
    elseif t == 59 then
        check(mo.z > 0 and peak == 150*F+1, "held jump airtime")
    elseif t == 60 then
        check(mo.z == 0, "held jump landing")
        peak = 0
    elseif t == 108 then
        check(peak == 48*F+1 and mo.z == 0, "one-tick jump")
        P_SetOrigin(mo, 8936*F, 6808*F, 352*F)
        peak = 0
    elseif t == 114 then
        check(mo.eflags & MFE_UNDERWATER, "Greenflower pool")
    elseif t == 215 then
        -- 43 ascending steps at 12*38338 initial velocity and F/6 gravity.
        local rise = 43*12*38338 - (43*42/2)*(F/6)
        check(peak == 352*F+rise+1 and mo.z == 352*F, "underwater jump")
        sectors[2].floorheight = 150*F
        P_SetOrigin(mo, 12*F, -212*F, 0)
    elseif t == 224 then
        local first = 3*F/4 * 30/TICRATE
        check(abs(R_PointToDist2(0, 0, mo.momx, mo.momy) - first) < F/100, "initial acceleration")
    elseif t == 258 then
        check(mo.z == 150*F and P_IsObjectOnGround(mo), "150-unit ledge")
    elseif t == 304 then
        check(p.dashspeed == 30*F*30/TICRATE, "one-second charge")
    elseif t == 306 then
        check(p.pflags & PF_SPINNING and p.speed > 25*F, "dash release")
        print("32X movement failures = "..failures)
    end
end)
