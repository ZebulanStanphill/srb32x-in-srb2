-- Check the converted level geometry against the
-- cartridge's renderer and FOF setup (see FEATURES.md, Level art).
--
-- Every map: diagonal springs face their map angle. SRB2 turns them 22.5
-- degrees further with the Ambush flag (p_mobj.c:13355-13356), which the
-- cartridge never reads. Water rovers ripple exactly when their surface
-- flat is one of the cartridge's wavy flats 9-30 (r_main.c IsWavyFlat).
--
-- MAPX2, MAPX4, MAPX5, MAPX7, MAPY0: the walls of 3D floors that swap
-- heights on the cartridge show what the cartridge draws there.
-- MAPX4: line 4008 draws texture 0, a red wall, instead of a hole.
-- MAPY5: the stepping stones (line 170) stay up while Sonic stands on one.
local F = FRACUNIT
local failures, name = 0, nil
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL geometry "..name.." "..leveltime.." "..label)
    end
end

-- {line, texture} for the 3D floor lines, and {target sector, texture}
-- where the converter splits a line by target.
local walls = {
    MAPX2 = {lines = {{906,"XW003"}}},
    MAPY0 = {lines = {{68,"XW026"}}},
    MAPX5 = {lines = {{5394,"XW110"}}},
    MAPX7 = {lines = {{2577,"XW000"}}, targets = {{131,"XW133"},{526,"XW122"}}},
    MAPX4 = {lines = {{4008,"XW000"}},
             targets = {{69,"XW110"},{98,"XW000"},{139,"XW042"},{468,"XW110"},{502,"XW000"}}},
}
local function texture(num) return num != 0 and R_TextureNameForNum(num) or "-" end
local function wavy(pic)
    local n = tonumber(string.match(pic,"^XF(%d%d%d)$"))
    return n != nil and n >= 9 and n <= 30
end

local stone
addHook("MapLoad",function()
    name, stone = G_BuildMapName(gamemap), nil
    failures = 0
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not name or not p or not p.mo then return end
    local t = leveltime
    if t == 3 then
        local springs = 0
        for mt in mapthings.iterate do
            local mo = mt.mobj
            if mo and mo.valid and (mo.type == MT_YELLOWDIAG or mo.type == MT_REDDIAG) then
                check(mo.angle == FixedAngle(mt.angle*F),"diagonal spring at "
                    ..mt.x..","..mt.y.." turned "..AngleFixed(mo.angle)/F.." from "..mt.angle)
                springs = $+1
            end
        end
        local water, ripples = 0, 0
        for sec in sectors.iterate do
            for rover in sec.ffloors() do
                if (rover.fofflags & FOF_SWIMMABLE) != 0 then
                    local rippling = (rover.fofflags & FOF_RIPPLE) != 0
                    check(rippling == wavy(rover.master.frontsector.ceilingpic),"water in sector "
                        ..#sec.." with "..rover.master.frontsector.ceilingpic.." ripple "..tostring(rippling))
                    water = $+1
                    if rippling then ripples = $+1 end
                end
            end
        end
        local expect = walls[name]
        for _,want in ipairs(expect and expect.lines or {}) do
            local got = texture(lines[want[1]].frontside.midtexture)
            check(got == want[2],"line "..want[1].." shows "..got.." not "..want[2])
        end
        for _,want in ipairs(expect and expect.targets or {}) do
            local found
            for rover in sectors[want[1]].ffloors() do found = texture(rover.master.frontside.midtexture) end
            check(found == want[2],"sector "..want[1].." 3D floor shows "..tostring(found).." not "..want[2])
        end
        print("32X geometry "..name.." springs "..springs.." water "..water.." ripples "..ripples)
        if name == "MAPY5" then
            -- Stand on the first stepping stone, sector 39 with control 33.
            for rover in sectors[39].ffloors() do
                if rover.master.frontsector == sectors[33] then stone = rover end
            end
            check(stone != nil and (stone.fofflags & FOF_SOLID) != 0 and (stone.fofflags & FOF_CRUMBLE) == 0,
                "sector 39 has no solid stepping stone")
            if stone then
                P_SetOrigin(p.mo,-1344*F,40*F,stone.topheight)
                p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
            end
        end
    elseif t == 150 then
        if stone then
            check((stone.fofflags & FOF_EXISTS) != 0 and stone.topheight == sectors[33].ceilingheight,
                "the stepping stone fell to "..stone.topheight/F)
            check(p.mo.z == stone.topheight and P_IsObjectOnGround(p.mo),
                "Sonic at "..p.mo.z/F.." not on the stone at "..stone.topheight/F)
        end
        print("32X geometry "..name.." failures = "..failures)
    end
end)
