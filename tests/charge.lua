-- Hold Spin through both changes of movement rules. SRB2 charges by one
-- unit per tic while small. At full size a cartridge step adds 30/35.
local F = FRACUNIT
local previous,failures = 0,0
local function check(ok,what)
    if ok then return end
    failures = $+1
    print("32X FAIL charge "..leveltime.." "..what)
end

addHook("PreThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not (p and p.mo) then return end
    local mo = p.mo
    if t == 6 or t == 36 or t == 48 or t == 56 then
        mo.destscale = (t == 6 or t == 48) and F/2 or F
        P_SetScale(mo,mo.destscale,true)
    end
    p.cmd.forwardmove,p.cmd.sidemove,p.cmd.angleturn = 0,0,0
    p.cmd.buttons = (t >= 10 and t <= 65) and BT_SPIN or 0
end)

addHook("ThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo or t < 10 then return end
    if t <= 66 then
        check(p.pflags & PF_STARTDASH, "interrupted")
        local delta = p.dashspeed-previous
        check(delta >= 0 and delta <= F,"changed by "..delta)
        if p.mo.scale == F/2 then check(delta == F,"native charging rate") end
        previous = p.dashspeed
    elseif t == 67 then
        check(p.pflags & PF_SPINNING and p.speed == previous and p.speed > 45*F,"launch "..p.speed)
        print("32X charge failures = "..failures)
    end
end)
