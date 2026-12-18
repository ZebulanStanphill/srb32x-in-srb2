-- Ask tools/preload.c for the floor polygons SRB2's OpenGL renderer built
-- for each map (hw_bsp.c HWR_CreatePlanePolygons). tools/check_game.py
-- runs this case with the OpenGL renderer offscreen and compares each
-- sector's polygons with the area its segs enclose (CONTRIBUTING.md).
local SETTLE = 10
local wait, asked, done, told = 0, nil, {}, false
addHook("MapLoad", function()
    wait, asked = 0, nil
end)
addHook("ThinkFrame", function()
    local name = G_BuildMapName(gamemap)
    if done[name] or not consoleplayer then return end
    wait = $+1
    if wait == SETTLE then
        if not told then
            print("32X opengl renderer "..CV_FindVar("renderer").string)
            told = true
        end
        local file = io.openlocal("polygons.txt", "w")
        file:write(name.." end")
        file:close()
        asked = name
    elseif asked then
        local file = io.openlocal("polygons-"..name..".txt", "r")
        if file then
            local text = file:read("*a")
            file:close()
            if text:find("end\n$") then
                done[name] = true
                print("32X opengl polygons "..name)
            end
        end
    end
end)
