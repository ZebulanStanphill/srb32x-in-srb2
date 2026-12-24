-- Load BEFORE the pack on MAPX1. Jump and home onto a small grab chain,
-- fall onto a big one, let go of both with Jump and get squeezed into a
-- roll under a low ceiling, all with real input. Expected values come from
-- SRB32X p_user.c P_DoJumpStuff (1084-1116), P_HomingAttack (1041-1081)
-- and P_MovePlayer's crushing check (1490-1503), and p_inter.c (256-276).
-- A grab locks the controls for TICRATE>>2 = 7 cartridge ticks, 8 tics
-- (p_inter.c:270-271, p_user.c:619-627), so Jump held from the grab lets
-- go only as the lock ends.
local F = FRACUNIT
local HZ = 30
local X,Y = -48*F,-272*F
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL chain "..leveltime.." "..label)
    end
end

-- press[t] is read by the tic that starts at leveltime t. Its results
-- show in PostThinkFrame at leveltime t+1.
local press = {}
local function at(t,buttons,last)
    for i = t,last or t do press[i] = buttons end
end
local pre,turnUntil
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    pre = {x=p.mo.x,y=p.mo.y,z=p.mo.z}
    local cmd = p.cmd
    -- Face +y, toward the chains.
    cmd.forwardmove,cmd.sidemove,cmd.angleturn = 0,0,16384
    cmd.buttons = press[leveltime] or 0
    if turnUntil and leveltime < turnUntil then cmd.sidemove = 50 end
end)

local chain,center,ceiling
local function hang(kind,x,y,z)
    center = P_SpawnMobj(x,y,z+200*F,MT_THOK)
    center.tics,center.flags = -1,MF_NOTHINK|MF_NOGRAVITY
    chain = P_SpawnMobj(x,y,z,kind)
    chain.tracer = center
    chain.flags = $|MF_NOTHINK
end
local function drop()
    if chain and chain.valid then P_RemoveMobj(chain) end
    if center and center.valid then P_RemoveMobj(center) end
end
local function reset(p,z)
    P_ResetPlayer(p)
    P_SetOrigin(p.mo,X,Y,z or 0)
    p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
end

local function grabbed(p,mo,label)
    check(p.powers[pw_carry] == CR_MACESPIN and mo.tracer == chain,label.." carry")
    -- p_inter.c:268 curls Sonic into S_PLAY_ATK1 on the chain.
    check(mo.state == S_PLAY_ROLL and mo.height == 31*F,label.." curl")
end
-- p_user.c:1092-1097 lets go with PF_JUMPED and TICRATE>>2 ticks of flashing.
local function released(p,mo,label)
    check(not p.powers[pw_carry] and p.pflags & PF_JUMPED and not (p.pflags & PF_THOKKED)
        and mo.height == 31*F and (mo.state == S_PLAY_JUMP or mo.state == S_PLAY_ROLL),label.." release")
    local flash = p.powers[pw_flashing]
    check(abs(flash-(HZ/4)*TICRATE/HZ) <= 1,label.." flashing "..flash)
end

-- Compare the two latch restrictions in P_TouchSpecialThing. A normal
-- timeout blocks hanging chains, bit 15 also blocks spinning chains.
local function contacts(p,mo)
    for _,kind in ipairs({MT_SMALLGRABCHAIN,MT_BIGGRABCHAIN}) do
        hang(kind,mo.x,mo.y,mo.z)
        chain.movefactor = 0
        local function touch(up,timeout,want,label)
            P_ResetPlayer(p)
            p.powers[pw_flashing],p.powers[pw_ignorelatch] = 0,timeout
            mo.momz = up*F*P_MobjFlip(mo)
            P_TouchSpecialThing(chain,mo,false)
            check((p.powers[pw_carry] != CR_NONE) == want,label.." gravity "..P_MobjFlip(mo))
            p.powers[pw_carry],mo.tracer = CR_NONE,nil
        end
        touch(1,0,false,"rising grab")
        touch(-1,0,true,"falling grab")
        touch(-1,(1<<15)|10,false,"disabled spinning chain")
        touch(-1,10,true,"allowed spinning chain")
        center.flags2 = $|MF2_STRONGBOX
        touch(-1,10,false,"disabled hanging chain")
        p.powers[pw_ignorelatch] = 0
        drop()
    end
end

local step,base,mark = 1,10
local steps = {
    -- Jump, then home onto the small chain at 30 units per cartridge tick.
    function(p,mo,t)
        if t == base then
            reset(p)
            hang(MT_SMALLGRABCHAIN,X,Y+150*F,40*F)
            -- Hold the jump to its peak, let go, press again.
            at(t,BT_JUMP,t+27)
            at(t+29,BT_JUMP)
        elseif t == base+1 then
            check(p.pflags & PF_JUMPED and mo.momz > 0,"no jump")
        elseif t == base+29 then
            check(not (p.pflags & PF_THOKKED) and mo.z > 120*F,"jump peak "..mo.z/F)
        elseif t == base+30 then
            -- P_HomingAttack aims 30 units per tick from where Sonic stood
            -- at the press, scaled by the approximate 3D distance.
            local dx,dy,dz = chain.x-pre.x,chain.y-pre.y,chain.z-pre.z
            local dist = P_AproxDistance(P_AproxDistance(dx,dy),dz)
            local mx = FixedMul(FixedDiv(dx,dist),30*F)*HZ/TICRATE
            local my = FixedMul(FixedDiv(dy,dist),30*F)*HZ/TICRATE
            check(p.pflags & PF_THOKKED and abs(mo.momx-mx) < F/64 and abs(mo.momy-my) < F/64,
                "homing step "..mo.momx.." "..mo.momy.." expected "..mx.." "..my)
        elseif t > base+30 and p.powers[pw_carry] then
            grabbed(p,mo,"small")
            check(t <= base+42,"slow homing grab")
            mark = t
            at(t,BT_JUMP,t+12)
            return true
        elseif t > base+60 then
            check(false,"never grabbed the small chain")
            return true
        end
    end,
    function(p,mo,t)
        if t == mark+7 then
            check(p.powers[pw_carry],"small let go during the grab lock")
        elseif t == mark+8 then
            released(p,mo,"small")
            drop()
        elseif t > mark+8 and P_IsObjectOnGround(mo) then
            return true
        elseif t > mark+90 then
            check(false,"no landing")
            return true
        end
    end,
    -- Fall onto the big chain without pressing Jump.
    function(p,mo,t)
        if t == base then
            reset(p)
            hang(MT_BIGGRABCHAIN,X+100*F,Y+100*F,56*F)
            P_SetOrigin(mo,chain.x,chain.y,132*F)
        elseif t == base+1 then
            check(not (p.pflags & PF_JUMPED) and mo.height == 48*F,"falling uncurled")
        elseif t > base and p.powers[pw_carry] then
            grabbed(p,mo,"big")
            -- A steerable chain reads the raw side command in SRB2.
            center.flags = $|MF_SLIDEME
            center.angle = 0
            mark,turnUntil = t,t+9
            at(t+9,BT_JUMP,t+12)
            return true
        elseif t > base+30 then
            check(false,"never grabbed the big chain")
            return true
        end
    end,
    function(p,mo,t)
        if t == mark+7 then
            check(p.powers[pw_carry],"big let go during the grab lock")
            check(center.angle == 0,"steered during the grab lock")
        elseif t == mark+8 then
            check(center.angle != 0,"steering did not resume")
        elseif t == mark+10 then
            released(p,mo,"big")
            drop()
        elseif t > mark+10 and P_IsObjectOnGround(mo) then
            return true
        elseif t > mark+90 then
            check(false,"no landing")
            return true
        end
    end,
    -- Drop into a gap lower than Sonic's standing height. The crushing
    -- check curls him (P_GetPlayerSpinHeight is 2/3 of 48).
    function(p,mo,t)
        if t == base then
            reset(p,6*F)
            mo.momz = -F
            ceiling = mo.subsector.sector.ceilingheight
            mo.subsector.sector.ceilingheight = 44*F
        elseif t == base+4 then
            check(mo.health and p.pflags & PF_SPINNING and mo.height == 31*F,"low gap")
            mo.subsector.sector.ceilingheight = ceiling
            return true
        end
    end,
    function(p,mo,t)
        if t == base then
            reset(p,160*F)
            contacts(p,mo)
            mo.flags2 = $|MF2_OBJECTFLIP
        elseif t == base+2 then
            check(P_MobjFlip(mo) == -1,"gravity did not reverse")
            contacts(p,mo)
            mo.flags2 = $ & ~MF2_OBJECTFLIP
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
        step,base = $+1,leveltime+2
        if not steps[step] then print("32X chain failures = "..failures) end
    end
end)
