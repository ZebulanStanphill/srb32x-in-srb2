-- Load BEFORE the pack on MAPX1. Real input on the flat start patch, then
-- the Greenflower pool. Expected values come from SRB32X p_user.c
-- P_PlayerHitFloor (856-884), P_PlayerZMovement (402-423), P_HomingAttack
-- (1041-1081) and P_MovePlayer (1316-1317), and p_mobj.c P_MobjCheckWater
-- (884-893).
local F = FRACUNIT
local HZ = 30
local X,Y = -48*F,-272*F
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL airborne "..leveltime.." "..label)
    end
end

-- press[t] is read by the tic that starts at leveltime t. Its results
-- show in PostThinkFrame at leveltime t+1.
local press,forward,turn = {},{},{}
local function at(t,buttons,last)
    for i = t,last or t do press[i] = buttons end
end
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd = p.cmd
    cmd.sidemove,cmd.angleturn = 0,turn[leveltime] or 16384
    cmd.forwardmove = forward[leveltime] or 0
    cmd.buttons = press[leveltime] or 0
end)

local function reset(p,z)
    P_ResetPlayer(p)
    P_SetOrigin(p.mo,X,Y,z or 0)
    p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
    p.mo.state = S_PLAY_STND
end
local function roof()
    return R_PointInSubsector(X,Y).sector
end

local step,base,mark,ceiling,crawla,last,spot,dist,spring,peak = 1,10
local steps = {
    -- Run, jump, hold Spin from the air through the landing. SRB2 would
    -- land rolling; the cartridge lands uncurled, ends the score chain and
    -- needs a fresh press to roll again.
    function(p,mo,t)
        if t > base then P_MoveOrigin(mo,X,Y,mo.z) end
        if t == base then
            reset(p)
            for i = t,t+120 do forward[i] = 50 end
            at(t+30,BT_JUMP)
            at(t+31,BT_SPIN,t+120)
        elseif t == base+31 then
            check(p.pflags & PF_JUMPED and p.speed > 10*F,"no running jump")
        elseif t == base+33 then
            p.scoreadd = 5
        elseif t > base+33 and not mark and P_IsObjectOnGround(mo) then
            mark = t
            check(p.speed >= 5*F,"landing speed "..p.speed)
            check(not (p.pflags & PF_SPINNING) and mo.state != S_PLAY_ROLL,"landed curled holding Spin")
            check(p.scoreadd == 0,"score chain "..p.scoreadd.." after landing")
        elseif mark and t == mark+1 then
            check(mo.height == 48*F,"curled height "..mo.height/F.." after landing")
        elseif mark and t == mark+5 then
            check(not (p.pflags & PF_SPINNING),"held Spin rolled after landing")
            mark = nil
            return true
        elseif t > base+110 then
            check(false,"no landing")
            return true
        end
    end,
    -- Bump a 110-unit ceiling. The cartridge stops the rise and falls from
    -- rest at GRAVITY/2 a tick: 4.4 units a tic 12 tics later, not SRB2's 6.
    function(p,mo,t)
        if t == base then
            reset(p)
            ceiling = roof().ceilingheight
            roof().ceilingheight = roof().floorheight+110*F
            at(t,BT_JUMP,t+12)
        elseif t > base+1 and not mark and mo.momz <= 0 then
            mark = t
            check(mo.z+mo.height >= mo.ceilingz-2*F,"turned "..(mo.ceilingz-mo.z-mo.height)/F.." below the ceiling")
        elseif mark and t == mark+12 then
            check(mo.momz < -18*F/5 and mo.momz > -26*F/5,"falling at "..mo.momz.." after 12 tics")
        elseif mark and P_IsObjectOnGround(mo) or t > base+80 then
            check(mark and t > mark+12,"no fall from the ceiling")
            roof().ceilingheight = ceiling
            mark = nil
            return true
        end
    end,
    -- Home toward a Crawla, then cancel with Spin: the fall goes on at the
    -- cartridge's gravity.
    function(p,mo,t)
        if t == base then
            reset(p)
            crawla = P_SpawnMobj(X,Y+200*F,110*F,MT_BLUECRAWLA)
            -- A thinking target: P_LookForEnemies skips one with MF_NOTHINK.
            crawla.flags = $|MF_NOGRAVITY
            at(t,BT_JUMP,t+15)
            at(t+20,BT_JUMP,t+21)
            at(t+24,BT_SPIN,t+25)
        elseif t == base+23 then
            check(p.pflags & PF_THOKKED,"no homing")
        elseif t == base+26 then
            -- Clear the path: the dive would carry on into the Crawla.
            if crawla.valid then P_RemoveMobj(crawla) end
        elseif t == base+27 then
            last = mo.momz
        elseif t == base+37 then
            local fall = mo.momz-last
            check(not P_IsObjectOnGround(mo) and fall < -3*F and fall > -21*F/5,
                "cancelled homing fell "..fall.." in 10 tics")
        elseif t > base+37 and P_IsObjectOnGround(mo) then
            return true
        elseif t > base+120 then
            check(false,"no landing")
            return true
        end
    end,
    -- A player object without a player must not break the crush hook.
    function(p,mo,t)
        local body = P_SpawnMobj(X+200*F,Y,0,MT_PLAYER)
        body.skin = "sonic32x"
        -- ShouldDamage runs before the shootable check.
        body.flags = $ & ~MF_SHOOTABLE
        P_DamageMobj(body,nil,nil,1,DMG_CRUSHED)
        if body.valid then P_RemoveMobj(body) end
        return true
    end,
    -- Where the pack falls back to SRB2's own physics (here at a scale
    -- one step above 1), the S_SKIN stats still reach the cartridge's
    -- 253, 861, 1739 and 2639 units after 1-4 seconds of running from rest.
    function(p,mo,t)
        if t == base then
            reset(p)
            mo.scale,mo.destscale = F+1,F+1
            for i = t,t+140 do forward[i] = 50 end
            dist = 0
        elseif t > base then
            dist = $+R_PointToDist2(X,Y,mo.x,mo.y)
            P_MoveOrigin(mo,X,Y,mo.z)
            local want = ({[35]=253,[70]=861,[105]=1739,[140]=2639})[t-base]
            if want then
                local got = dist/F
                check(abs(got-want) <= max(12,want/25),"fallback ran "..got.." units in "..(t-base).." tics, expected "..want)
            end
            if t == base+140 then
                check(p.normalspeed == 30*F*HZ/TICRATE,"fallback top speed "..p.normalspeed)
                mo.scale,mo.destscale = F,F
                return true
            end
        end
    end,
    -- Roll into the pool at 20 units a tic. The skip off the water costs a
    -- quarter of the speed.
    function(p,mo,t)
        if t == base then
            for sec in sectors.iterate do
                for rover in sec.ffloors() do
                    if rover.valid and rover.fofflags & FOF_SWIMMABLE and not spot then
                        local x,y = 8824*F,6392*F
                        if R_PointInSubsector(x,y).sector == sec then spot = {x,y,rover.topheight} end
                    end
                end
            end
            check(spot,"no pool")
            if not spot then return true end
            reset(p)
            P_SetOrigin(mo,spot[1]-300*F,spot[2],spot[3]+6*F)
            p.pflags = $|PF_SPINNING
            mo.state = S_PLAY_ROLL
            mo.height = P_GetPlayerSpinHeight(p)
            mo.momx,mo.momy,mo.momz = 20*F,0,-2*F
            last = nil
        elseif t > base then
            if last and last < 0 and mo.momz > 0 then
                local speed = R_PointToDist2(0,0,mo.momx,mo.momy)
                check(abs(speed-15*F) < F/16,"skip speed "..speed)
                return true
            end
            last = mo.momz
            if t > base+40 then
                check(false,"no skip")
                return true
            end
        end
    end,
    -- In a 2D section, springs fall back to SRB2's native 35 Hz launch
    -- instead of shrinking momz by 30/35 and dropping 30 Hz gravity.
    function(p,mo,t)
        if t == base then
            reset(p)
            mo.flags2 = $|MF2_TWOD
            spring = P_SpawnMobj(X,Y,0,MT_YELLOWSPRING)
            peak = 0
        elseif t > base then
            peak = max(peak,mo.z)
            if t == base+45 then
                if spring and spring.valid then P_RemoveMobj(spring) end
                mo.flags2 = $ & ~MF2_TWOD
                check(peak >= 420*F and peak <= 432*F,"2D spring peak "..peak/F)
                return true
            end
        end
    end,
    -- Charging a spindash in Manual mode (no PF_ANALOGMODE) aims directly
    -- with the mouse/turn angle (cmd.angleturn) and launches along it.
    function(p,mo,t)
        if t == base then
            reset(p)
            p.pflags = $ & ~PF_ANALOGMODE
            at(t,BT_SPIN,t+15)
            for i = t,t+5 do turn[i] = 16384 end
            for i = t+6,t+20 do turn[i] = 8192 end
        elseif t == base+10 then
            check(p.pflags & PF_STARTDASH,"manual charge did not start")
            check(mo.angle == (8192<<16),"manual charge angle "..mo.angle)
        elseif t == base+18 then
            local heading = R_PointToAngle2(0,0,mo.momx,mo.momy)
            check(p.pflags & PF_SPINNING and abs(heading-(8192<<16)) < ANG1,"manual dash heading "..heading)
            p.pflags = $|PF_ANALOGMODE
            return true
        end
    end,
}

addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or leveltime < base then return end
    local f = steps[step]
    if not f then return end
    if f(p,p.mo,leveltime) then
        -- Drop the rest of this step's input.
        for i = leveltime,leveltime+200 do press[i],forward[i],turn[i] = nil,nil,nil end
        step,base = $+1,leveltime+2
        if not steps[step] then print("32X airborne failures = "..failures) end
    end
end)

-- Keep the homing target in the air where Sonic aims at it. The cartridge
-- walker rules would drop it to the floor and walk it away. This runs
-- after smooth.lua puts it back at its game position.
addHook("PreThinkFrame",function()
    if crawla and crawla.valid then
        P_SetOrigin(crawla,X,Y+200*F,110*F)
        crawla.momx,crawla.momy,crawla.momz = 0,0,0
    end
end)
