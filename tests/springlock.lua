-- Load BEFORE the pack on MAPX1 with +wait 140. Walk 32X Sonic into a real
-- diagonal spring while holding Forward. SRB32X p_inter.c P_DoSpring
-- (64-160) clears the stick and sets justSprung = TICRATE for a spring with
-- both speeds, and P_MovePlayer ignores input until it runs out
-- (p_user.c:619, 1870-1871): 30 cartridge ticks, or 35 SRB2 tics.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL springlock "..leveltime.." "..label)
    end
end

local spring,hit,free

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or leveltime < 8 then return end
    -- Face +y and hold Forward throughout.
    p.cmd.angleturn,p.cmd.forwardmove,p.cmd.sidemove,p.cmd.buttons = 16384,50,0,0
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
    elseif hit and not free then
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
    if t == 130 then
        check(hit,"never reached the spring")
        check(free,"input never resumed")
        print("32X springlock failures = "..failures)
    end
end)
