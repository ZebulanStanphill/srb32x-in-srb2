-- These jumps run on SRB2's own movement. A shield press must still
-- launch Sonic, even though the cartridge arc won't run in PlayerThink.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if ok then return end
    failures = $+1
    print("32X FAIL shieldfallback "..leveltime.." "..label)
end

local cases = {
    {plane=true},
    {small=true},
    {flip=true},
    {flip=true,small=true,force=true},
    {switch=true},
    {plane=true,slam=true},
    {small=true,slam=true},
    {flip=true,slam=true},
    {plane=true,slam=true,resume=true},
}
local function current()
    local t = leveltime-6
    return cases[1+t/35],t%35
end
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or leveltime < 6 then return end
    local mo = p.mo
    local c,t = current()
    if not c then return end
    if t == 0 then
        if c.switch then R_SetPlayerSkin(p,"sonic") end
        P_ResetPlayer(p)
        mo.flags2 = $ & ~(MF2_TWOD|MF2_OBJECTFLIP)
        if c.plane then mo.flags2 = $|MF2_TWOD end
        if c.flip then mo.flags2 = $|MF2_OBJECTFLIP end
        mo.destscale = c.small and F/2 or F
        P_SetScale(mo,mo.destscale,true)
        local z = mo.floorz
        if c.flip then z = mo.ceilingz-mo.height end
        P_SetOrigin(mo,mo.x,mo.y,z)
        mo.momx,mo.momy,mo.momz = 0,0,0
        P_SwitchShield(p,c.slam and SH_ELEMENTAL or c.force and (SH_FORCE|1) or SH_WHIRLWIND)
    end
    p.cmd.buttons = 0
    if c.slam then
        if t >= 4 and t <= 20 then p.cmd.buttons = BT_JUMP end
        if t == 21 or t == 24 then p.cmd.buttons = BT_SPIN end
        if c.resume and t == 23 then mo.flags2 = $ & ~MF2_TWOD end
        return
    end
    if t >= 4 and t <= 7 then p.cmd.buttons = BT_JUMP end
    if t == 24 then
        if c.switch then R_SetPlayerSkin(p,"sonic32x") end
        check(P_MobjFlip(mo)*mo.momz < 0 and p.pflags & PF_JUMPED,"expected descent")
        p.cmd.buttons = BT_SPIN
    end
end)
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or leveltime < 6 then return end
    local mo = p.mo
    local c,t = current()
    if not c or c.slam or t != 24 then return end
    check(p.pflags & PF_THOKKED,"ability not spent")
    if c.force then
        local found = false
        for m in mobjs.iterate() do
            if m.type == MT_GHOST and m.state == S_FORC21 then
                check(m.scale == mo.scale and P_MobjFlip(m) == -1,"Force flash size or flip")
                found = true
            end
        end
        check(found,"missing Force flash")
    elseif c.switch then
        check(mo.momz > 9*F and not (p.pflags & PF_JUMPED),"Whirlwind lost on skin change")
    else
        check(P_MobjFlip(mo)*mo.momz > 9*mo.scale and mo.state == S_PLAY_FALL
            and p.pflags & PF_NOJUMPDAMAGE,
            "Whirlwind failed to lift Sonic "..mo.momz)
    end
end)

-- A second press during the dive must not restart it. Include a handoff
-- from SRB2 to cartridge movement with the stomp already underway.
local speed
addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    local c,t = current()
    if not c or not c.slam then return end
    local mo = p.mo
    if t >= 22 and t <= 25 then
        local down = -P_MobjFlip(mo)*mo.momz
        check(down >= 24*mo.scale and (t == 22 or down >= speed),"dive restarted "..down)
        speed = down
        if gamemap != 1 then
            local diving = false
            for orb in mobjs.iterate() do
                if orb.type == MT_ELEMENTAL_ORB and orb.target == mo then diving = orb.frame == 4 end
            end
            check(diving,"missing Elemental descent pose")
        end
    elseif t == 31 then
        check(P_IsObjectOnGround(mo) and not mo.momz,"stomp landing")
        if c == cases[#cases] then print("32X shieldfallback failures = "..failures) end
    end
end)
