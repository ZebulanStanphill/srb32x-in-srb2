-- A shrunken player charges on the floor and then on the ceiling.
-- Both the dust and a snapshot of his pose should line up with his feet.
local F = FRACUNIT
local failures,dust,above,below = 0,{},0,0
local function check(ok,label)
    if ok then return end
    failures = $+1
    print("32X FAIL effects "..leveltime.." "..label)
end
local function feet(m)
    if P_MobjFlip(m) < 0 then return m.z+m.height end
    return m.z
end
local function aligned(m,mo,label)
    check(m.scale == F/2 and m.destscale == F/2,label.." size")
    check(P_MobjFlip(m) == P_MobjFlip(mo),label.." gravity")
    check(feet(m) == feet(mo),label.." height")
end
addHook("MobjSpawn",function(m) dust[#dust+1] = m end,MT_DUST)
addHook("PreThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo then return end
    local mo = p.mo
    if t == 5 then
        mo.destscale = F/2
        P_SetScale(mo,mo.destscale,true)
    elseif t == 22 then
        P_ResetPlayer(p)
        mo.flags2 = $|MF2_OBJECTFLIP
        P_SetOrigin(mo,mo.x,mo.y,mo.ceilingz-mo.height)
        mo.momx,mo.momy,mo.momz = 0,0,0
    end
    p.cmd.buttons = ((t >= 10 and t < 22) or t >= 27) and BT_SPIN or 0
    if t == 16 or t == 31 then
        -- Call the same snapshot routine the title demos use.
        x32sonic.afterimage(p)
        local found = false
        for m in mobjs.iterate() do
            if m.type == MT_GHOST and m.x32ghost then
                aligned(m,mo,"afterimage")
                found = true
            end
        end
        check(found,"no afterimage")
    end
end)
addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    for _,m in ipairs(dust) do
        if not m.valid or not m.x32puff then continue end
        aligned(m,p.mo,"dust")
        if P_MobjFlip(p.mo) < 0 then above = $+1 else below = $+1 end
    end
    dust = {}
    if leveltime == 40 then
        check(above > 0 and below > 0,"missing dust")
        print("32X effects failures = "..failures)
    end
end)
