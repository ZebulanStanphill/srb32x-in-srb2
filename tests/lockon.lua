-- Load AFTER the pack on MAPX1, so the pack's PostThinkFrame hides each
-- lock-on marker before this file looks at it. Lock onto a Crawla that
-- keeps out of reach and time the homing attack.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL lockon "..leveltime.." "..label)
    end
end

local X,Y = -48*F,-272*F
local target,locked,done
local markers,shown = 0,0

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd,t = p.cmd,leveltime
    cmd.forwardmove,cmd.sidemove,cmd.angleturn,cmd.buttons = 0,0,16384,0
    if (t >= 9 and t <= 13) or t == 17 then cmd.buttons = BT_JUMP end
end)

addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    for mo in mobjs.iterate() do
        if mo.type == MT_LOCKON and mo.drawonlyforplayer == p then
            markers = $+1
            if not (mo.flags2 & MF2_DONTDRAW) then shown = $+1 end
        end
    end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or done then return end
    local mo,t = p.mo,leveltime
    if t == 7 then
        P_ResetPlayer(p)
        P_SetOrigin(mo,X,Y,0)
        mo.angle = ANGLE_90
        target = P_SpawnMobj(X+FixedMul(200*F,cos(mo.angle)),Y+FixedMul(200*F,sin(mo.angle)),0,MT_BLUECRAWLA)
        target.flags = $|MF_NOTHINK|MF_NOGRAVITY|MF_NOCLIP
    elseif t == 16 then
        -- SRB2 shows its marker on every airborne frame with a target in
        -- front. The cartridge has none (FEATURES: hidden lock-on marker).
        check(markers >= 4 and not shown,"lock-on marker "..markers.." spawned, "..shown.." drawn")
    elseif t >= 17 and not locked then
        check(p.homing and mo.tracer == target,"no lock")
        locked = t
    elseif locked then
        -- Keep the target rising out of reach.
        P_MoveOrigin(target,target.x,target.y,target.z+40*F)
        if p.homing and t-locked < 5*TICRATE then return end
        -- p_user.c:1120 homingTimer = 2*TICRATE*2, 120 cartridge ticks.
        -- SRB2's CA_HOMINGTHOK lasts 3*TICRATE.
        check(t-locked == 4*TICRATE,"lock lasted "..(t-locked).." tics, expected "..4*TICRATE)
        print("32X lockon failures = "..failures)
        done = true
    end
end)
