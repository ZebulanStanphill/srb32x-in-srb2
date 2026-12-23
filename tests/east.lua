-- Zero is both a valid heading and false in SRB2 Lua. Make the fallback
-- direction different so an accidental fallback is visible in momentum.
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or leveltime < 10 then return end
    p.pflags = $ & ~PF_ANALOGMODE
    p.cmd.forwardmove,p.cmd.sidemove = 0,0
    p.cmd.buttons = leveltime < 30 and BT_SPIN or 0
    p.cmd.angleturn = 8192
    if leveltime >= 31 then p.cmd.angleturn = 0 end
end)
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or leveltime != 50 then return end
    local mo = p.mo
    p.rings = 8
    mo.momx,mo.momy,mo.angle = 10*FRACUNIT,0,ANGLE_90
    P_DamageMobj(mo,nil,nil,1)
end)
addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    local mo = p.mo
    if leveltime == 31 then
        if not (p.pflags & PF_STARTDASH) or mo.angle != ANGLE_45 then print("32X FAIL charge heading") end
    elseif leveltime == 32 then
        if mo.momx <= 0 or mo.momy != 0 then print("32X FAIL east launch") end
    elseif leveltime == 52 then
        if not P_PlayerInPain(p) or mo.momx >= 0 or mo.momy != 0 then print("32X FAIL west recoil") end
        print("32X east checks complete")
    end
end)
