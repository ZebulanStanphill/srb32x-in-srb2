-- Run separately from movement.lua on MAPX1. Use real collisions to check
-- launch, animation, hitbox and the ability to chain attacks after curling.
local F = FRACUNIT
local failures = 0
local shell, box, nextBox, spring
local x, y, launchHeight

local function check(ok, label)
    if not ok then
        failures = $ + 1
        print("32X FAIL "..label)
    end
end

local function monitor(mo)
    local target = P_SpawnMobj(mo.x+100*F, mo.y+100*F, mo.z-80*F, MT_RING_BOX)
    target.flags = $|MF_NOGRAVITY
    return target
end

local function curled(p, mo)
    return (p.pflags & PF_JUMPED) and not (p.pflags & (PF_NOJUMPDAMAGE|PF_THOKKED))
        and mo.sprite2 == SPR2_ROLL and mo.height == 31*F
end

addHook("PreThinkFrame", function()
    if not consoleplayer then return end
    local cmd = consoleplayer.cmd
    if leveltime >= 142 and leveltime < 202 then cmd.angleturn,cmd.sidemove = 0,-50 end
    if leveltime >= 202 then
        cmd.angleturn,cmd.forwardmove,cmd.sidemove = 0,0,0
        cmd.buttons = (leveltime == 213 or leveltime == 225) and BT_JUMP or 0
    end
    if leveltime == 59 or leveltime == 67 then cmd.buttons = $|BT_JUMP end
end)

addHook("ThinkFrame", function()
    local p = consoleplayer
    if not (p and p.mo and p.mo.valid) then return end
    local mo, t = p.mo, leveltime
    if t == 3 then
        x, y = mo.x, mo.y
        shell = P_SpawnMobj(x, y, 0, MT_SPRINGSHELL)
        shell.flags = $|MF_NOTHINK
        P_SetOrigin(mo, x, y, 52*F)
        mo.momz = -5*F
    elseif t == 20 then
        check(mo.momz > 0 and mo.state == S_PLAY_SPRING
            and not (p.pflags & PF_JUMPED), "upright shell ascent")
    elseif t == 57 then
        -- 22 + 21.5 + ... + 0.5 above the 40-unit shell.
        check(mo.z == 535*F+1 and mo.momz < 0 and curled(p, mo), "shell apex curl")
        box = monitor(mo)
    elseif t == 59 then
        check(p.homing and mo.tracer == box, "homing after automatic curl")
    elseif t == 65 then
        check((not box.valid or not box.health) and curled(p, mo) and mo.momz > 0, "curled rebound")
        nextBox = monitor(mo)
    elseif t == 67 then
        check(p.homing and mo.tracer == nextBox, "second homing attack")
    elseif t == 85 then
        P_RemoveMobj(shell)
        P_ResetPlayer(p)
        P_SetOrigin(mo, x, y, 40*F)
        mo.momx, mo.momy, mo.momz = 0, 0, -5*F
        spring = P_SpawnMobj(x, y, 0, MT_YELLOWSPRING)
    elseif t == 100 then
        check(mo.state == S_PLAY_SPRING and mo.momz > 0, "ordinary spring launch")
    elseif t == 140 then
        check(mo.state == S_PLAY_FALL and mo.momz < 0
            and not (p.pflags & PF_JUMPED), "no curl after ordinary vertical spring")
        P_RemoveMobj(spring)
        P_SetOrigin(mo, x, y, 128*F)
        mo.momx, mo.momy, mo.momz = 0, 0, -F
        p.scoreadd = 4
        spring = P_SpawnMobj(x, y, 120*F, MT_YELLOWHORIZ)
    elseif t == 142 then
        check((p.pflags & PF_SPINNING) and mo.sprite2 == SPR2_ROLL
            and mo.z > mo.floorz, "horizontal spring rolls immediately")
        check(not p.scoreadd, "horizontal spring kept the score chain")
    elseif t == 147 then
        check(mo.y == y and mo.momx > 34*F and mo.z/F == 112,
            "horizontal spring holds its line and falls at cartridge rate")
        P_RemoveMobj(spring)
        P_ResetPlayer(p)
        shell = P_SpawnMobj(x, y, 0, MT_SPRINGSHELL)
        shell.flags = $|MF_NOTHINK
        -- Move sideways into contact right at the top while descending.
        P_SetOrigin(mo, x-shell.radius-mo.radius-F, y, shell.z+shell.height)
        mo.momx, mo.momy, mo.momz = 5*F, 0, -5*F
    elseif t == 149 then
        check(mo.health and mo.momz > 17*F and mo.state == S_PLAY_SPRING, "landing exactly on the shell top")
    elseif t == 202 or t == 214 then
        -- Use the curl from the shell, then repeat during the homing
        -- attack. Start at the west end so both targets are in sight.
        if t == 202 then
            check(mo.momz < 0 and curled(p, mo), "no curl after landing exactly on the shell top")
            P_RemoveMobj(shell)
        else
            check(p.homing and mo.tracer == box, "lost unused homing attack")
        end
        P_SetOrigin(mo, x-270*F, y, 160*F)
        mo.momx, mo.momy, mo.momz = 0, 0, -F
        spring = P_SpawnMobj(mo.x, y, 152*F, MT_YELLOWHORIZ)
    elseif t == 204 or t == 216 then
        check(p.pflags & PF_SPINNING and mo.momx > 30*F, "sideways launch during jump")
        check(p.pflags & PF_JUMPED and not p.homing, "sideways spring did not end steering in mid-jump")
        check(((p.pflags & PF_THOKKED) != 0) == (t == 216), "changed spent homing flag")
        P_RemoveMobj(spring)
        if t == 216 and box.valid then P_RemoveMobj(box) end
    elseif t == 212 or t == 224 then
        if t == 212 then launchHeight = mo.z
        else check(mo.z == launchHeight, "spent attack changed the spring arc") end
        box = P_SpawnMobj(mo.x+140*F,mo.y,mo.z-40*F,MT_RING_BOX)
        box.flags = $|MF_NOGRAVITY
        check(P_LookForEnemies(p,true,false) == box, "monitor out of reach")
    elseif t == 226 then
        check(not p.homing and p.pflags & PF_THOKKED, "refunded homing attack")
        print("32X curl failures = "..failures)
    end
end)
