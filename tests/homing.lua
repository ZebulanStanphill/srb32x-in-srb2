-- Load after the pack on MAPX1. Drive real jumps, homing attacks and
-- rolls at Crawlas and check the cartridge's homing cancel and score chain.
local F = FRACUNIT
local HZ = 30
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL homing "..leveltime.." "..label)
    end
end

local X,Y = -48*F,-272*F
local press = {}
local function at(t,buttons,last)
    for i = t,last or t do press[i] = buttons end
end
local step,base,score = 1,7,0
local target,crawlas,gains

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd = p.cmd
    cmd.forwardmove,cmd.sidemove,cmd.angleturn = 0,0,16384
    cmd.buttons = press[leveltime] or 0
end)

local function reset(p,x)
    P_ResetPlayer(p)
    P_SetOrigin(p.mo,x or X,Y,0)
    p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0

end

local function crawla(x,y,z)
    local c = P_SpawnMobj(x,y,z,MT_BLUECRAWLA)
    c.flags = $|MF_NOTHINK|MF_NOGRAVITY
    return c
end

-- Place a target ahead of Sonic, whichever way the camera turned him.
local function ahead(mo,dist)
    local c = crawla(mo.x+FixedMul(dist,cos(mo.angle)),mo.y+FixedMul(dist,sin(mo.angle)),0)
    return c
end

local steps = {
    -- Spin cancels a lock without refunding the air move (p_user.c:1600-1604).
    function(p,mo,t)
        if t == base then
            reset(p)
            target = ahead(mo,250*F)
            at(t+2,BT_JUMP,t+6) at(t+10,BT_JUMP) at(t+13,BT_SPIN) at(t+16,BT_JUMP)
        elseif t == base+12 then
            check(p.homing and mo.tracer == target,"second lock")
        elseif t == base+13 then
            check(not p.homing and target.health,"Spin cancel")
        elseif t == base+17 then
            check(not p.homing and p.pflags & PF_THOKKED,"homed again before landing")
        elseif t > base+17 and P_IsObjectOnGround(mo) then
            P_RemoveMobj(target)
            return true
        elseif t > base+90 then check(false,"no landing") return true end
    end,
    -- Five Crawlas in one roll: 100, 200, 500, 1000, 1000 (p_inter.c:525-545).
    function(p,mo,t)
        if t == base then
            -- Start at the west wall of the 650-unit starting room.
            reset(p,-350*F)
            crawlas,gains,score = {},{},p.score
            for i = 1,5 do crawlas[i] = crawla((i*45-280)*F,Y,0) end
            mo.momx = 20*F
            at(t+1,BT_SPIN,t+32)
        elseif t > base and t <= base+20 then
            if p.score != score then
                gains[#gains+1] = p.score-score
                score = p.score
            end
            if t == base+20 then
                local expect = {100,200,500,1000,1000}
                check(#gains == 5,"roll kills "..#gains)
                for i,v in ipairs(expect) do check(gains[i] == v,"chain "..i.." "..(gains[i] or 0)) end
                check(p.pflags & PF_SPINNING and p.scoreadd == 5,"roll chain "..p.scoreadd)
            end
        elseif t == base+21 then
            -- Drop a rolling Sonic onto the floor. A rolling landing keeps
            -- the chain (p_user.c:856-865)...
            P_SetOrigin(mo,mo.x,mo.y,mo.z+8*F)
            mo.momz = -F
        elseif t == base+31 then
            check(P_IsObjectOnGround(mo) and p.pflags & PF_SPINNING and p.scoreadd == 5,
                "rolling landing kept the chain "..p.scoreadd)
        elseif t == base+32 then
            return true
        end
    end,
    -- ...but landing from a jump ends it.
    function(p,mo,t)
        if t == base then
            reset(p)
            target = ahead(mo,200*F)
            p.scoreadd,score = 3,p.score
            at(t+2,BT_JUMP,t+6) at(t+10,BT_JUMP)
        elseif t < base+60 and p.score != score then
            -- The jump out of a standing start reset the chain first.
            check(p.score-score == 100,"jump chain "..(p.score-score))
            score = p.score
        elseif t > base+12 and P_IsObjectOnGround(mo) then
            check(not p.scoreadd and not target.health,"jump landing kept the chain "..p.scoreadd)
            return true
        elseif t > base+120 then check(false,"no jump landing") return true end
    end,
}

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or leveltime < base then return end
    local f = steps[step]
    if not f then return end
    if f(p,p.mo,leveltime) then
        step,base = $+1,leveltime+2
        if not steps[step] then print("32X homing failures = "..failures) end
    end
end)
