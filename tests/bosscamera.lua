-- Run MAPX3 with only the level pack. The runner prepends `local
-- CHARACTER`, the character pack's path. Add it during the level, as
-- after a join, its MapLoad hook never sees this map. Become 32X Sonic,
-- stand still facing away from the frozen boss, and require the
-- automatic camera to turn toward the boss anyway (p_setup.c:516-518).
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL bosscamera "..leveltime.." "..label)
    end
end

local boss, done
addHook("ThinkFrame",function()
    local p = consoleplayer
    if done or gamemap != spstage_start+2 or not p or not p.mo then return end
    local t, mo = leveltime, p.mo
    if t == 3 then
        for m in mobjs.iterate() do
            if m.type == MT_EGGMOBILE then boss = m break end
        end
        check(boss,"no boss")
        if not boss then done = true return end
        boss.flags = $|MF_NOTHINK
        mo.flags = $|MF_NOCLIPTHING
        COM_BufInsertText(p,'addfile "'..CHARACTER..'"')
    elseif t == 10 then
        check(rawget(_G,"x32sonic") and skins["sonic32x"],"the character pack did not load")
        R_SetPlayerSkin(p,"sonic32x")
        P_SetOrigin(mo,boss.x-160*F,boss.y,boss.floorz)
        mo.momx,mo.momy,mo.momz = 0,0,0
        mo.angle,p.drawangle = ANGLE_180,ANGLE_180
    elseif t == 115 then
        local toward = R_PointToAngle2(mo.x,mo.y,boss.x,boss.y)
        local off = AngleFixed(camera.angle-toward)/F
        if off > 180 then off = $-360 end
        check(camera.chase and abs(off) < 20,"camera "..off.." degrees from the boss")
        check(mo.skin == "sonic32x","skin "..mo.skin)
        print("32X bosscamera off "..off.." failures = "..failures)
        done = true
        COM_BufInsertText(nil,"quit")
    end
end)
