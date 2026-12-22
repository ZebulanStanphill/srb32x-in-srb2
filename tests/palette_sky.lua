-- Compare with and without --no-palette-sky. Load after the level pack.
local t, sky = 0, 1
addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL then return end
    local p = consoleplayer
    t = $+1
    if t < 4 then return end
    if t == 65 then sky = 3221 end
    if t == 95 then P_FlashPal(p,1,22) end
    if t == 125 then P_FlashPal(p,4,22) end
    if t == 155 then sky = 3222 end
    if t == 180 then sky = 1 end
    if levelskynum != sky then P_SetupLevelSky(sky,p) end
    P_TeleportCameraMove(camera,-790*FRACUNIT,-11200*FRACUNIT,3050*FRACUNIT-camera.height/2)
    camera.angle,camera.aiming = ANGLE_90,0
    if t == 60 or t == 85 or t == 110 or t == 140 or t == 173 or t == 195 then
        print("32X sky "..sky.." flash "..p.flashcount.." depth "..CV_FindVar("gr_palettedepth").value)
        COM_BufInsertText(p,"screenshot")
    end
    if t == 200 then COM_BufInsertText(p,"quit") end
end)

hud.add(function(v)
    for i = 0,255 do
        v.drawFill(i%32*4,i/32*4,4,4,i)
        v.drawFill(i%32*4,36+i/32*4,4,4,i|V_50TRANS)
    end
end,"game")
