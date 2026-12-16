-- Load before the pack. See CONTRIBUTING.md for the switch schedule.
-- Keep the title and gameplay measurements independent. The title menu
-- can start in either mode, including a saved OpenGL preference.
local titleMode,titleTime
hud.add(function(v)
    local now,cur = getTimeMicros(),v.renderer()
    if titleMode and cur != titleMode then
        local where = menuactive and "menu" or "title"
        print("32X "..where.." "..titleMode.." to "..cur.." gap "..((now-titleTime)/1000).." ms")
    end
    titleMode,titleTime = cur,now
end,"title")

-- The first ascent visits 32 different skies. The descent revisits them.
local start
local climb = 31*3
addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL or leveltime < 4 or G_BuildMapName(gamemap) != "MAPX4" then return end
    local t = start and max(0,leveltime-start) or 0
    local band = max(0,31-abs(31-t/3))
    P_TeleportCameraMove(camera,-790*FRACUNIT,-11200*FRACUNIT,
                         (3050+band*32)*FRACUNIT-camera.height/2)
    camera.angle,camera.aiming = ANGLE_90,0
end)

-- Query the actual draw path. The renderer preference can change several
-- tics before the first HUD draw in the requested mode.
local last,mode,sky
local phase,draws,changes,peak,slow = 0,0,0,0,0
local expected = {"software","opengl","software","opengl","software"}
hud.add(function(v)
    local now,cur = getTimeMicros(),v.renderer()
    local gap = last and (now-last)/1000 or 0
    last = now
    if cur != mode then
        phase = $+1
        if cur != expected[phase] then print("32X FAIL renderer order") end
        print("32X renderer "..phase.." "..cur.." gap "..gap.." ms")
        if phase == 2 then start = leveltime+TICRATE end
        mode = cur
    end
    if start and leveltime >= start and leveltime < start+2*climb then
        if cur != "opengl" then print("32X FAIL missed OpenGL sweep") end
        draws = $+1
        if sky != levelskynum then changes = $+1 end
        peak = max(peak,gap)
        if gap >= 80 then slow = $+1 end
    elseif draws then
        print("32X sweep draws "..draws.." changes "..changes.." peak "..peak.." ms gaps >=80 ms "..slow)
        if G_BuildMapName(gamemap) == "MAPX4" and changes < 2 then print("32X FAIL static sky") end
        draws = 0
    end
    sky = levelskynum
end,"game")
