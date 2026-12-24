-- MAPX1. Jump toward a grab chain and press Jump again in midair.
-- Freeze the fixtures so only the spawn order and distances change.
local F = FRACUNIT
local cases = {
    {shield=245, expected="chain"},
    {shield=245, first=true, expected="chain"},
    {shield=100, expected="shield"},
    {shield=100, first=true, expected="shield"},
    {shield=155, expected="shield"},
    {shield=155, first=true, expected="shield"},
    {twod=true, shield=245, expected="native"},
    {twod=true},
    {twod=true, offset=100},
    {small=true},
    {expected="chain"},
    {switch=true, expected="chain"},
    {inactive="dead", shield=245, expected="shield"},
    {inactive="noclip", shield=245, expected="shield"},
    {inactive="timeout", shield=245, expected="shield"},
    {inactive="nonspecial", shield=245, expected="shield"},
    {inactive="shield", shield=100, expected="chain"},
    {disable=true, expected="chain"},
    {behind=true, shield=245, expected="shield"},
    {inactive="fret", shield=100, expected="chain"},
    {fret=true, shield=155, expected="shield"},
}
local chain,shield,anchor
local failures = 0
local function check(ok,label)
    if ok then return end
    failures = $+1
    print("32X FAIL targets "..leveltime.." "..label)
end

local function addShield(mo,distance)
    shield = P_SpawnMobj(mo.x+distance*F,mo.y,40*F,MT_EGGSHIELD)
    shield.flags = $|MF_NOTHINK|MF_NOGRAVITY
    shield.target = anchor
end

local function setup(p,c)
    for _,obj in pairs({chain,shield,anchor}) do
        if obj.valid then P_RemoveMobj(obj) end
    end
    shield = nil
    local mo = p.mo
    P_ResetPlayer(p)
    mo.flags2 = $ & ~MF2_TWOD
    if c.twod then mo.flags2 = $|MF2_TWOD end
    mo.destscale = c.small and F/2 or F
    P_SetScale(mo,mo.destscale)
    P_SetOrigin(mo,-48*F,-272*F,0)
    mo.momx,mo.momy,mo.momz = 0,0,0
    local x,y = mo.x+155*F,mo.y+(c.offset or 0)*F
    if c.behind then x,y = mo.x-F/10,mo.y+155*F end
    anchor = P_SpawnMobj(x,y,240*F,MT_THOK)
    anchor.tics,anchor.flags = -1,MF_NOTHINK|MF_NOGRAVITY
    if c.first then addShield(mo,c.shield) end
    chain = P_SpawnMobj(x,y,40*F,MT_SMALLGRABCHAIN)
    chain.tracer = anchor
    chain.flags = $|MF_NOTHINK
    if c.inactive == "dead" then chain.health = 0 end
    if c.inactive == "noclip" then chain.flags = $|MF_NOCLIPTHING end
    if c.inactive == "nonspecial" then chain.flags = $ & ~MF_SPECIAL end
    if c.inactive == "timeout" then p.powers[pw_ignorelatch] = (1<<15)|40 end
    if c.shield and not c.first then addShield(mo,c.shield) end
    if c.inactive == "fret" then shield.flags2 = $|MF2_FRET end
    if c.inactive == "shield" then shield.flags = $|MF_NOCLIPTHING end
end

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not (p and p.mo and gamestate == GS_LEVEL) then return end
    local t,c = leveltime%60,cases[leveltime/60+1]
    if not c then return end
    -- A skin switch by a later add-on precedes AbilitySpecial, but
    -- PlayerThink runs after it and must keep the new lock.
    if c.switch and t == 5 then R_SetPlayerSkin(p,"sonic") end
    if t == 5 then setup(p,c) end
    if c.fret and t == 30 then shield.flags2 = $|MF2_FRET end
    if c.disable and t == 30 then chain.flags = $|MF_NOCLIPTHING end
    if c.switch and t == 28 then R_SetPlayerSkin(p,"sonic32x") end
    p.cmd.forwardmove,p.cmd.sidemove,p.cmd.angleturn = 0,0,0
    p.cmd.buttons = ((t >= 10 and t <= 25) or t == 28) and BT_JUMP or 0
    -- A miss must leave the air move available for a fresh press.
    if t == 31 and not c.expected then
        addShield(p.mo,180)
        p.cmd.buttons = BT_JUMP
    end
    if t == 28 or (t == 31 and not c.expected) then
        check(p.pflags & PF_JUMPED and not (p.pflags & PF_THOKKED),"jump setup")
        local native = shield
        if c.inactive == "shield" or c.inactive == "fret" then native = nil end
        check(P_LookForEnemies(p,true,false) == native,"native target")
    end
end)

addHook("PostThinkFrame",function()
    local t = leveltime%60
    if t != 29 and t != 32 then return end
    local n,p = leveltime/60+1,consoleplayer
    local c,mo = cases[n],p.mo
    if t == 32 and c.expected then
        if c.fret then check(not mo.x32lock, "kept steering toward flashing shield") end
        if c.disable then check(not mo.x32lock,"kept steering toward disabled chain") end
    elseif t == 32 or c.expected == "native" then
        check(p.homing and mo.tracer == shield and mo.momx > 0,"native homing")
    elseif c.expected then
        local target = c.expected == "chain" and chain or shield
        check(mo.x32lock == target and mo.momx > 0,"expected "..c.expected)
    else
        check(not (p.pflags & PF_THOKKED) and not mo.x32lock,"wasted homing attack")
    end
    if n == #cases and t == 32 then
        print("32X targets failures = "..failures)
        COM_BufInsertText(nil,"quit")
    end
end)
