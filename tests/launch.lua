-- Arid Canyon 1, with both packs or just the character. Drop onto each
-- red diagonal spring, coasting to the cactus ledge and holding Forward
-- across the second gap. Both need more than the cartridge running cap.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL launch "..leveltime.." "..label)
    end
end

local function drop(p,x,y)
    for s in mobjs.iterate() do
        if s.type != MT_REDDIAG or s.x != x*F or s.y != y*F then continue end
        P_ResetPlayer(p)
        P_SetOrigin(p.mo,s.x,s.y,s.z+s.height+F)
        p.mo.momx,p.mo.momy,p.mo.momz = 0,0,-3*F
        return
    end
    check(false,"missing spring at "..x..","..y)
end

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    p.cmd.buttons,p.cmd.sidemove = 0,0
    p.cmd.angleturn,p.cmd.forwardmove = ANGLE_90>>16,leveltime >= 135 and 50 or 0
end)

addHook("ThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo then return end
    local mo = p.mo
    local speed = R_PointToDist2(0,0,mo.momx,mo.momy)*TICRATE/30
    if t == 8 then
        drop(p,-11712,-6400)
    elseif t == 100 or t == 250 then
        check(abs(speed-32*F) < F/16,"air speed "..speed)
    elseif t == 115 then
        check(P_IsObjectOnGround(mo) and mo.z == 4512*F,"missed cactus ledge")
    elseif t == 135 then
        drop(p,2048,-2688)
    elseif t == 275 then
        check(P_IsObjectOnGround(mo) and mo.z == 4328*F,"missed second ledge")
        check(abs(speed-30*F) < F/16,"running cap after landing")
        -- A ground boost under held input sheds one unit per 30 Hz tick.
        mo.momy = 40*F*30/TICRATE
    elseif t == 281 then
        check(abs(speed-35*F) < F,"ground boost speed "..speed)
    elseif t == 290 then
        check(abs(speed-30*F) < F/16,"running cap after boost")
        print("32X launch failures = "..failures)
    end
end)
