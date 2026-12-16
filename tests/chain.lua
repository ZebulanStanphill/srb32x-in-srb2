-- Separate MAPX1 session. Exercise the gap and both grab-chain sizes.
local F = FRACUNIT
local failed, old, chain, center = 0
local function check(ok, label)
    if not ok then
        failed = $+1
        print("32X FAIL "..label)
    end
end
-- Apply each command once per simulation tic, even if several share a draw.
addHook("PreThinkFrame",function()
    if not consoleplayer then return end
    local cmd = consoleplayer.cmd
    cmd.buttons = 0
    if leveltime == 14 or leveltime == 30 or leveltime == 65 then cmd.buttons = $|BT_JUMP end
end)
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not (p and p.mo and p.mo.valid) then return end
    local mo,t = p.mo,leveltime
    if t == 10 or t == 45 then
        P_ResetPlayer(p)
        P_SetOrigin(mo,-48*F,-272*F,112*F)
        center = P_SpawnMobj(mo.x,mo.y,250*F,MT_THOK)
        center.tics,center.flags = -1,MF_NOTHINK|MF_NOGRAVITY
        chain = P_SpawnMobj(mo.x+100*F,mo.y+100*F,56*F,
            t == 10 and MT_SMALLGRABCHAIN or MT_BIGGRABCHAIN)
        chain.tracer = center
        chain.flags = $|MF_NOTHINK
        mo.momx,mo.momy,mo.momz = 0,0,-F
        if t == 10 then
            p.pflags = $|PF_JUMPED
            mo.state = S_PLAY_JUMP
        else
            -- Fall onto the second chain without pressing jump.
            P_SetOrigin(mo,chain.x,chain.y,132*F)
            mo.state = S_PLAY_FALL
        end
    elseif t == 26 or t == 61 then
        check(p.powers[pw_carry] == CR_MACESPIN and mo.tracer == chain
            and mo.sprite2 == SPR2_ROLL and mo.height == 31*F,"grab "..t)
    elseif t == 31 or t == 66 then
        check(not p.powers[pw_carry] and p.pflags & PF_JUMPED
            and not (p.pflags & PF_THOKKED) and mo.sprite2 == SPR2_ROLL,"release "..t)
        P_RemoveMobj(chain)
        P_RemoveMobj(center)
    elseif t == 78 then
        P_ResetPlayer(p)
        P_SetOrigin(mo,-48*F,-272*F,6*F)
        mo.momx,mo.momy,mo.momz = 0,0,-F
        old = mo.subsector.sector.ceilingheight
        mo.subsector.sector.ceilingheight = 44*F
    elseif t == 82 then
        check(mo.health and p.pflags & PF_SPINNING and mo.height == 31*F,"low gap")
        mo.subsector.sector.ceilingheight = old
        print("32X chain failures = "..failed)
    end
end)
