-- Use the real Castle Eggman chain above (5856,-240), then the one
-- above (-1312,-5824). They rotate in different vertical planes.
local F = FRACUNIT
local first,second,failed = nil,nil,0
local function check(ok,what)
    if not ok then
        failed = $+1
        print("32X FAIL "..what)
    end
end

addHook("PreThinkFrame",function()
    if consoleplayer and (leveltime == 61 or leveltime == 132) then
        consoleplayer.cmd.buttons = BT_JUMP
    end
end)

local function approach(p,tip)
    P_ResetPlayer(p)
    p.mo.momx,p.mo.momy,p.mo.momz = 0,0,-F
    P_SetOrigin(p.mo,tip.x,tip.y,tip.z+tip.height/2)
end

local dx
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start+6 then return end
    local t,mo = leveltime,p.mo
    if t == 3 then
        local tips,balls,links = 0,0,0
        for item in mobjs.iterate() do
            if item.type == MT_BIGGRABCHAIN or item.type == MT_SMALLGRABCHAIN then
                tips = $+1
                if item.tracer.x == 5856*F then first = item end
                if item.tracer.x == -1312*F then second = item end
            elseif item.type == MT_BIGMACE or item.type == MT_SMALLMACE then balls = $+1
            elseif item.type == MT_BIGMACECHAIN or item.type == MT_SMALLMACECHAIN then links = $+1 end
        end
        check(tips == 8 and balls == 56 and links == 143,"Castle Eggman chain counts")
        check(first and second,"grab chains present")
    elseif t == 4 then
        P_SetOrigin(mo,5856*F,-240*F,1168*F)
    elseif t == 28 then
        approach(p,first)
    elseif t == 40 then
        check(p.powers[pw_carry] == CR_MACESPIN and mo.tracer == first,"moving chain grab")
        check(first.x == 5856*F and abs(first.y+274*F) < 2*F and abs(first.z-1187*F) < 2*F,
            "chain radius and phase")
    elseif t == 61 then
        check(not p.powers[pw_carry] and p.pflags & PF_JUMPED and mo.momz > 22*F,"rising release")
    elseif t == 80 then
        check(mo.z > 1700*F and mo.momy > 7*F,"release arc")
        P_SetOrigin(mo,-1312*F,-5824*F,472*F)
        mo.momx,mo.momy,mo.momz = 0,0,0
    elseif t == 100 then
        approach(p,second)
    elseif t == 130 then
        dx = second.x
    elseif t == 131 then
        check(mo.tracer == second and p.powers[pw_carry] == CR_MACESPIN,"second chain grab")
        dx = second.x-dx
    elseif t == 132 then
        check(not p.powers[pw_carry] and abs(dx) > F and abs(mo.momx-dx) < F/4,"X release speed")
        print("32X Castle failures = "..failed)
    end
end)
