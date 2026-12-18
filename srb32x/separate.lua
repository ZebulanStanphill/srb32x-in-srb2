-- Keep the cartridge's resources off SRB2's own maps. The level pack names
-- none of SRB2's sprites or music. On the converted maps this file
-- shows the private copies where the engine would use SRB2's own. It loads
-- last, after every script that sets sprites.
local level = x32level
local function converted()
    local kind = level.which()
    return kind == "act" or kind == "stage"
end

-- Sprites. The converter prepends `shared`: for each SRB2 sprite, the
-- private copy and the frames the cartridge has (art.py SHARED_SPRITES).
-- After the last thinker, each object showing one of those frames shows
-- the copy instead, and before the next tic's thinkers it gets SRB2's
-- sprite back, so every script and state sees the sprites SRB2 set. A
-- frame the cartridge lacks keeps SRB2's sprite.
local private,frames = {},{}
for name,def in pairs(shared) do
    freeslot("SPR_"..def[1])
    local sprite = _G["SPR_"..name]
    private[sprite],frames[sprite] = _G["SPR_"..def[1]],def[2]
end
local vanilla = {}
for sprite,copy in pairs(private) do vanilla[copy] = sprite end
local swapped,rescan = {},true

local function restore()
    if rescan then
        -- After a map change or a netgame join, any object may still
        -- hold a copy.
        rescan,swapped = false,{}
        if gamestate != GS_LEVEL then return end
        for mo in mobjs.iterate() do
            local sprite = vanilla[mo.sprite]
            if sprite then mo.sprite = sprite end
        end
        return
    end
    for i,mo in ipairs(swapped) do
        if mo.valid and vanilla[mo.sprite] then mo.sprite = vanilla[mo.sprite] end
        swapped[i] = nil
    end
end
level.restore = restore
addHook("MapChange",function() rescan,swapped = true,{} end)
addHook("NetVars",function() rescan = true end)

addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL or not converted() then return end
    for mo in mobjs.iterate() do
        local copy = private[mo.sprite]
        if copy and frames[mo.sprite][mo.frame & FF_FRAMEMASK] then
            mo.sprite = copy
            swapped[#swapped+1] = mo
        end
    end
end)

-- The SRB2 sprite an object shows, whichever copy it is drawn with.
level.sprite = function(mo) return vanilla[mo.sprite] or mo.sprite end

-- Music. SRB2 asks for its jingles by name (p_user.c jingleinfo, p_inter.c
-- and y_inter.c). On the converted maps, and in their intermissions, play
-- the cartridge's under its private name instead. The music stack keeps
-- SRB2's name, and each later request for it comes back here, so the
-- jingle still ends and the level music still resumes as in SRB2.
local jingles = {_1up="321UP", _shoes="32SHOE", _inv="32INVC", _drown="32DRWN",
    _gover="32OVER", _clear="32ACLR"}
addHook("MusicChange",function(old,new)
    local name = new:lower()
    if name == "_title" then
        -- The title screen and its menus are the pack's while MAPXT is
        -- the title map (MAINCFG TitleMap). SRB2 never plays a title map's
        -- own level music (p_setup.c P_SetupLevel), so redirect the song.
        if gamestate != GS_LEVEL and titlemap and G_BuildMapName(titlemap) == "MAPXT" then
            return "32NTRO"
        end
    elseif jingles[name] and (gamestate == GS_LEVEL or gamestate == GS_INTERMISSION)
    and converted() then
        return jingles[name]
    end
end)
