-- Load AFTER the pack on MAPX1. Home 32X Sonic onto a Crawla that keeps
-- out of reach and check his afterimages against the cartridge.
-- P_MovePlayer spawns an MT_GHOST on every tick of homingTimer, at his
-- position before he moves, in his current state (p_user.c:1306-1312).
-- Nothing in the renderer blends sprites, so it is solid (r_phase3.c:
-- 184-198). It runs the state's own tics, one frame a tick for the roll,
-- from the same tick, and its six reactiontime ticks leave it on screen
-- for five (p_base.c:915-930, p_mobj.c:17-24 adds it after the player).
local F = FRACUNIT
local HZ = 30
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL afterimages "..leveltime.." "..label)
    end
end

local X,Y = -48*F,-272*F
local target,done
local seen = {}
local spawned,expired,homingTicks = 0,0,0
local last

local function tick(t) return t*HZ/TICRATE end
local function step(t) return tick(t) != tick(t-1) end

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd,t = p.cmd,leveltime
    cmd.forwardmove,cmd.sidemove,cmd.angleturn,cmd.buttons = 0,0,16384,0
    if (t >= 9 and t <= 13) or t == 17 then cmd.buttons = BT_JUMP end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or done then return end
    local mo,t = p.mo,leveltime
    if t == 7 then
        P_ResetPlayer(p)
        P_SetOrigin(mo,X,Y,0)
        mo.angle = ANGLE_90
        target = P_SpawnMobj(X,Y+200*F,0,MT_BLUECRAWLA)
        target.flags = $|MF_NOTHINK|MF_NOGRAVITY|MF_NOCLIP
    elseif t > 17 and target and target.valid then
        P_MoveOrigin(target,target.x,target.y,target.z+40*F)
    end
end)

addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or done then return end
    -- PlayerThink and ThinkFrame saw leveltime before it advanced.
    local mo,t = p.mo,leveltime-1
    local now = tick(t)
    local fresh = 0
    for ghost in mobjs.iterate() do
        if ghost.type != MT_GHOST or ghost.sprite != SPR_PLAY then continue end
        check(not (ghost.frame & FF_TRANSMASK),"translucent afterimage")
        check(ghost.x32ghost != nil,"SRB2 ghost for 32X Sonic")
        local g = seen[ghost]
        if not g then
            fresh = $+1
            spawned = $+1
            g = {start=now, ticks={}, frame=ghost.frame & FF_FRAMEMASK}
            seen[ghost] = g
            check(step(t),"afterimage between cartridge ticks")
            check(last and ghost.x == last.x and ghost.y == last.y and ghost.z == last.z,
                "afterimage away from Sonic's position before the move")
            check(ghost.sprite2 == SPR2_ROLL,"afterimage pose "..ghost.sprite2)
            -- The roll steps one frame a tick, starting in the spawn tick.
            check(g.frame == (last.frame+1)%5,"first afterimage frame "..g.frame
                .." after Sonic's "..last.frame)
        end
        local k = now-g.start
        check(k <= 4,"afterimage still shown "..k.." ticks on")
        check((ghost.frame & FF_FRAMEMASK) == (g.frame+k)%5,"afterimage frame "
            ..(ghost.frame & FF_FRAMEMASK).." at tick "..k)
        g.ticks[k] = true
    end
    for ghost,g in pairs(seen) do
        if not ghost.valid and not g.gone then
            g.gone = true
            expired = $+1
            local n = 0
            for k = 0,4 do if g.ticks[k] then n = $+1 end end
            check(n == 5,"afterimage lasted "..n.." cartridge ticks")
        end
    end
    if p.homing > 0 and step(t) then
        homingTicks = $+1
        check(fresh == 1,fresh.." afterimages on a homing tick")
    elseif not step(t) then
        check(fresh == 0,"afterimage on a skipped tic")
    end
    last = {x=mo.x,y=mo.y,z=mo.z,frame=mo.frame & FF_FRAMEMASK}
    if t == 119 then
        check(homingTicks >= 60 and expired >= 50,"homed "..homingTicks.." ticks, "
            ..expired.." afterimages expired")
        print("32X afterimages failures = "..failures.." spawned "..spawned)
        done = true
    end
end)
