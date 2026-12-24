-- Load BEFORE the pack on MAPX1 with +wait 140. Walk 32X Sonic into a real
-- diagonal spring while holding Forward. SRB32X p_inter.c P_DoSpring
-- (64-160) clears the stick and sets justSprung = TICRATE for a spring with
-- both speeds, and P_MovePlayer ignores input until it runs out
-- (p_user.c:619, 1870-1871): 30 cartridge ticks, or 35 SRB2 tics.
-- Then hold Jump from the tic after a sideways spring rolls him: its
-- TICRATE>>2 lock clears the buttons too (p_inter.c:153, p_user.c:619-627),
-- so the jump waits 7 cartridge ticks, or 8 tics.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL springlock "..leveltime.." "..label)
    end
end

local spring,hit,free
local side,sideHit,jumped

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or leveltime < 8 then return end
    -- Face +y and hold Forward, then only Jump once the sideways spring hits.
    p.cmd.angleturn,p.cmd.forwardmove,p.cmd.sidemove,p.cmd.buttons = 16384,50,0,0
    if sideHit then p.cmd.forwardmove,p.cmd.buttons = 0,BT_JUMP end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t == 7 then
        P_SetOrigin(mo,-48*F,-400*F,0)
        -- A yellow diagonal spring 60 units ahead, launching toward -x.
        spring = P_SpawnMobj(-48*F,-340*F,0,MT_YELLOWDIAG)
        spring.angle = ANGLE_180
    elseif not hit and t > 8 and mo.momz > 0 then
        hit = t
        check(abs(mo.momy) < F/16 and mo.momx < -F,"launch along the spring")
    elseif hit then
        -- Hand the launch to SRB2 for ten tics and back again. Its
        -- movement code must observe the same steering lock.
        if t-hit == 6 or t-hit == 16 then
            mo.destscale = t-hit == 6 and F/2 or F
            P_SetScale(mo,mo.destscale,true)
        end
    end
    if hit and not free then
        local held = abs(mo.momy) < F/16
        if t-hit <= 33 then
            if not held then
                check(false,"Forward steered "..(t-hit).." tics after the spring")
                free = t
            end
        elseif not held then
            free = t
            check(t-hit <= 37,"lock lasted "..(t-hit).." tics, expected 35")
        elseif t-hit > 37 then
            check(false,"Forward still ignored "..(t-hit).." tics after the spring")
            free = t
        end
    end
    if t == 80 then
        if spring and spring.valid then P_RemoveMobj(spring) end
        P_ResetPlayer(p)
        P_SetOrigin(mo,-48*F,-400*F,0)
        mo.momx,mo.momy,mo.momz = 0,0,0
        -- A yellow sideways spring 40 units ahead, launching back toward -y.
        side = P_SpawnMobj(-48*F,-360*F,0,MT_YELLOWHORIZ)
        side.angle = ANGLE_270
    elseif side and not sideHit and t > 80 and p.pflags & PF_SPINNING and mo.momy < -10*F then
        sideHit = t
    elseif sideHit and not jumped and p.pflags & PF_JUMPED then
        jumped = t
        check(t-sideHit == 8,"jumped "..(t-sideHit).." tics after the sideways spring, expected 8")
    end
    if t == 130 then
        check(hit,"never reached the spring")
        check(free,"input never resumed")
        check(sideHit,"never reached the sideways spring")
        check(jumped,"never jumped after the sideways spring")
        print("32X springlock failures = "..failures)
    end
end)
