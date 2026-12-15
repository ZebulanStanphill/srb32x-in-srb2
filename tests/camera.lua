-- Run after the pack with 32X Sonic in Automatic and Manual, and with
-- stock Sonic in Automatic. Compare untouched views to the engine's view
-- immediately after PlayerAfterThink, before the add-on's PostThinkFrame.
local F = FRACUNIT
local failed,stock,angle
local function check(ok,label)
    if not ok then
        failed = $+1
        print("32X FAIL "..label)
    end
end
-- SRB2 runs two camera updates for the next map before calling MapLoad.
addHook("MapChange",function() failed,stock,angle = 0,nil,nil end)

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not stock then return end
    if not stock.custom then
        check(camera.momx == stock.dx and camera.momy == stock.dy and camera.momz == stock.dz,
            "stock velocity")
    elseif gamemap == spstage_start and leveltime >= 45 and leveltime < 52 then
        p.cmd.buttons = $|BT_CAMLEFT
    end
end)

addHook("ThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo or t < 3 then return end
    local mo,c = p.mo,camera
    local auto = p.pflags & PF_ANALOGMODE and p.pflags & PF_DIRECTIONCHAR
    local custom = auto and mo.skin == "sonic32x" and c.chase
    if gamemap == spstage_start+1 and t == 10 then
        P_SetOrigin(mo,-2900*F,-9600*F,928*F)
    elseif gamemap == spstage_start+4 then
        if t == 14 then P_LinedefExecute(79,mo)
        elseif t == 40 then P_LinedefExecute(80,mo)
        elseif t == 75 then P_LinedefExecute(108,mo) end
    end
    stock = {custom=custom,x=c.x,y=c.y,z=c.z,a=c.angle,pitch=c.aiming,
        dx=c.momx,dy=c.momy,dz=c.momz}
end)

addHook("PostThinkFrame",function()
    if not stock then return end
    local p,c,t = consoleplayer,camera,leveltime
    local mo = p.mo
    if not stock.custom then
        check(c.x == stock.x and c.y == stock.y and c.z == stock.z
            and c.angle == stock.a and c.aiming == stock.pitch,"stock position and aim")
        check(not p.awayviewtics,"stock cutaway")
    elseif gamemap == spstage_start then
        if t == 44 then
            check(abs(R_PointToDist2(mo.x,mo.y,c.x,c.y)-192*F) < F,"follow distance")
            check(abs(c.z+c.height/2-mo.z-81*F) < F,"eye height")
            check(abs(c.aiming+FixedAngle(10*F)) < FixedAngle(2*F),"pitch")
            angle = c.angle
        elseif t == 54 then
            check(c.angle-angle > FixedAngle(15*F),"orbit left")
        elseif t == 104 then
            check(abs(c.angle-angle) < FixedAngle(5*F),"idle recenter")
        end
    elseif gamemap == spstage_start+1 and t == 34 then
        check(mo.eflags & MFE_UNDERWATER and c.z+c.height/2 < mo.watertop,"lake camera")
    elseif gamemap == spstage_start+4 then
        check(not p.awayviewtics,"chase view during focus")
        if t == 13 then angle = c.angle
        elseif t == 38 or t == 99 then check(abs(c.angle-angle) > ANGLE_45,"marker focus "..t)
        elseif t == 73 then check(abs(c.angle-angle) < FixedAngle(10*F),"release marker") end
    end
    if t == 105 then
        print("32X camera "..G_BuildMapName(gamemap).." "..mo.skin.." "
            ..(stock.custom and "32X" or "stock").." failures = "..failed)
    end
end)
