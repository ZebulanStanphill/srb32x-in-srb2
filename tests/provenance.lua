-- Every wall, flat, 3D floor, sky and map object frame in each 32X map
-- must come from the pack's converted cartridge art. tools/check_game.py
-- prepends PACK (texture and flat names in the pack), VANILLA (the names
-- srb2.pk3 defines), FRAMES (sprite prefix plus frame in the pack) and
-- SIDES (each map's sidedef wall numbers, as tools/check_game.py lists).

local LAST = 60

local function framechar(f)
    if f < 26 then return string.char(65+f) end
    if f < 36 then return string.char(48+f-26) end
    if f < 62 then return string.char(97+f-36) end
    return f == 62 and "!" or "@"
end

local failed,frames,reported = 0,0,{}
local function fail(what)
    if reported[what] then return end
    reported[what] = true
    if failed < 12 then print("32X FAIL "..G_BuildMapName(gamemap).." "..what) end
    failed = $+1
end
addHook("MapLoad",function() failed,frames,reported = 0,0,{} end)

-- Sample the frame each object actually shows on every tic, after the
-- pack's own hooks replace the PC sprites. Players use their skin's art.
addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL or leveltime < 1 or leveltime > LAST then return end
    for mo in mobjs.iterate() do
        if mo.player or mo.sprite == SPR_NULL or mo.sprite == SPR_PLAY
        or mo.flags2 & MF2_DONTDRAW then continue end
        local key = sprnames[mo.sprite]..framechar(mo.frame & FF_FRAMEMASK)
        if not FRAMES[key] then
            local mt = mo.spawnpoint and " thing "..mo.spawnpoint.type or ""
            fail("frame "..key.." not in pack for type "..mo.type..mt)
        end
        frames = $+1
    end
end)

addHook("PostThinkFrame",function()
    if leveltime != LAST then return end
    local name = G_BuildMapName(gamemap)
    local walls,flats = 0,0
    local function art(kind,pic,where)
        if pic == "-" or pic == "" then return end
        if VANILLA[pic] then fail(kind.." "..pic.." also in srb2.pk3 at "..where)
        elseif not PACK[pic] then fail(kind.." "..pic.." not in pack at "..where) end
    end
    local function wall(num,where)
        if num == 0 then return end
        art("wall",R_TextureNameForNum(num),where)
        walls = $+1
    end
    local function flat(pic,where)
        -- The sky flat draws the level's sky texture, checked below.
        if pic == "F_SKY1" then return end
        art("flat",pic,where)
        flats = $+1
    end
    -- SRB2 clears the textures of sidedefs whose line special stores text
    -- in them. Each wall must keep the texture the converted map names.
    local expect = SIDES[name]
    for side in sides.iterate do
        local i,got = #side,{side.toptexture, side.bottomtexture, side.midtexture}
        for n = 1, 3 do
            local code = string.sub(expect,9*i+3*n-2,9*i+3*n)
            local actual = got[n] != 0 and R_TextureNameForNum(got[n]) or "-"
            if code != "000" and code != "---" and actual != "XW"..code then
                fail("side "..i.." expected XW"..code.." got "..actual)
            end
            wall(got[n],"side "..i)
        end
    end
    -- The converter moves those specials to undrawn copies of the walls.
    local textured = {}
    for line in lines.iterate do
        if not line.backside and line.frontside.midtexture != 0 then
            textured[line.v1.x.." "..line.v1.y.." "..line.v2.x.." "..line.v2.y] = true
        end
    end
    for line in lines.iterate do
        if line.special == 443 and not line.backside
        and not textured[line.v1.x.." "..line.v1.y.." "..line.v2.x.." "..line.v2.y] then
            fail("Lua executor without a textured wall at line "..#line)
        end
    end
    for sec in sectors.iterate do
        local where = "sector "..#sec
        flat(sec.floorpic,where)
        flat(sec.ceilingpic,where)
        for rover in sec.ffloors() do
            if not (rover.flags & FOF_EXISTS) then continue end
            local master = "3D floor line "..#rover.master
            flat(rover.toppic,master)
            flat(rover.bottompic,master)
            -- Water and fog draw the control line's front middle texture.
            wall(rover.master.frontside.midtexture,master)
        end
    end
    local sky = "SKY"..mapheaderinfo[gamemap].skynum
    if R_CheckTextureNumForName(sky) == -1 then fail("missing "..sky) end
    art("sky",sky,"level header")
    print("32X provenance "..name.." walls "..walls.." flats "..flats.." frames "..frames
        .." failures = "..failed)
end)
