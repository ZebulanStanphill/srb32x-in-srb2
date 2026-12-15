-- Use the same chase view while toggling the renderer settings.
local F = FRACUNIT
addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL or leveltime < 4 then return end
    local map = G_BuildMapName(gamemap)
    if map == "MAPX4" then
        local z = leveltime < 170 and 3050 or 4030
        P_TeleportCameraMove(camera,-790*F,-11200*F,z*F-camera.height/2)
    elseif map == "MAPX5" then
        P_TeleportCameraMove(camera,6416*F,1712*F,1820*F-camera.height/2)
    else
        return
    end
    camera.angle,camera.aiming = ANGLE_90,0
    if leveltime == 110 or leveltime == 189 or leveltime == 235 or leveltime == 280 then
        print("32X "..map.." sky "..levelskynum.." palette "..CV_FindVar("gr_paletterendering").value
              .." shaders "..CV_FindVar("gr_shaders").value.." dome "..CV_FindVar("gr_skydome").value
              .." renderer "..CV_FindVar("renderer").string)
    end
end)
