-- Keep the cartridge's sprites, music and sound effects under private
-- names. On converted maps this file substitutes the cartridge versions
-- where SRB2 would use its own. Load it after every script that sets
-- sprites or starts sounds.
local level = x32level
local function converted(map)
    local kind = level.which(map)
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

local animation = {}
addHook("PostThinkFrame",function()
    if gamestate != GS_LEVEL or not converted() then return end
    -- Match the clock before SRB2 advanced leveltime. A picked-up ring
    -- has already changed to its sparkle sprite by this point.
    local t = (leveltime-1)*30/TICRATE
    for sprite,frameAt in pairs(level.animations) do animation[sprite] = frameAt(t) end
    for mo in mobjs.iterate() do
        local sprite = mo.sprite
        local frame = animation[sprite]
        if frame != nil then
            mo.frame = frame
            continue
        end
        local copy = private[sprite]
        if copy and frames[sprite][mo.frame & FF_FRAMEMASK] then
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
local last_converted = false
addHook("MapLoad",function() last_converted = converted() end)
addHook("MusicChange",function(old,new)
    local name = new:lower()
    if name == "_title" then
        -- The title screen and its menus are the pack's while MAPXT is
        -- the title map (MAINCFG TitleMap). SRB2 never plays a title map's
        -- own level music (p_setup.c P_SetupLevel), so redirect the song.
        if gamestate != GS_LEVEL and titlemap and level.which(titlemap) == "title" then
            return "32NTRO"
        end
    elseif name == "_chsel" and chsel then
        -- Character Select uses the 32X demake whenever this pack owns the
        -- campaign title screen and was built with SRB2's music.pk3.
        if titlemap and level.which(titlemap) == "title" then
            return "32CHSL"
        end
    elseif name == "_conti" and conti and gamestate == GS_CONTINUING and last_converted then
        -- The Continue screen clears level geometry (#lines == 0), so use
        -- the map's verified converted status from MapLoad.
        return "32CONT"
    elseif jingles[name] and (gamestate == GS_LEVEL or gamestate == GS_INTERMISSION)
    and converted() then
        return jingles[name]
    end
end)

-- Sounds. The converter prepends `sounds`: each SRB2 sound and the private
-- cartridge effect to play in its place (audio.py sounds()). Most object
-- sounds come from mobjinfo, which names the copies while a converted map
-- runs. For the sounds the engine starts by number, after the last thinker
-- each SRB2 sound that started from an object or a sector is stopped and
-- its copy started from the same origin, within the same tic. This pass
-- leaves sounds without origins alone. The character pack handles its
-- own 1-up cue in sonic.lua.
local copies, initialized = {}, {}
for name,copy in pairs(sounds) do
    local id = _G["sfx_"..name]
    if id then
        if not initialized[copy] then
            freeslot("sfx_"..copy)
            local sfx,info = _G["sfx_"..copy],sfxinfo[id]
            sfxinfo[sfx].singular = info.singular
            sfxinfo[sfx].priority = info.priority
            sfxinfo[sfx].flags = info.flags
            sfxinfo[sfx].caption = info.caption
            initialized[copy] = sfx
        else
            local sfx,info = initialized[copy],sfxinfo[id]
            sfxinfo[sfx].priority = max($,info.priority)
            sfxinfo[sfx].flags = $|info.flags
        end
        copies[id] = initialized[copy]
    end
end
-- The sound to start on this map for an SRB2 sound.
level.sound = function(id) return converted() and copies[id] or id end

-- Title-screen menus (Save Select, Level Select, Sound Test, Options,
-- Add-Ons). SRB2's menu-only beeps (DSMENU1, DSS3KB7) are replaced in the
-- level pack with S3K_5B so they work even while the Pause Menu freezes
-- Lua thinkers. The remaining menu cues share gameplay sound IDs, so only
-- intercept them while MAPXT owns the title screen and restore sfxinfo
-- before any level loads.
freeslot("sfx_x32skd")
sfxinfo[sfx_x32skd].priority = sfxinfo[sfx_skid].priority
sfxinfo[sfx_x32skd].flags = sfxinfo[sfx_skid].flags & ~SF_NOINTERRUPT
sfxinfo[sfx_x32skd].caption = sfxinfo[sfx_skid].caption

local menu_copies = {
    [sfx_skid] = sfx_x32skd,
    [sfx_strpst] = copies[sfx_strpst],
    [sfx_itemup] = copies[sfx_itemup],
    [sfx_s3kb2] = copies[sfx_s3kb2],
    [sfx_lose] = copies[sfx_s3kb2],
    [sfx_shldls] = copies[sfx_shldls],
    [sfx_zoom] = sfx_x32b6,
}
local menu_saved, menu_quiet = nil, {}
local function titleMenu()
    return titlemapinaction and titlemap and level.which(titlemap) == "title"
end
local function restoreMenuSounds()
    if not menu_saved then return end
    for id, orig in pairs(menu_saved) do
        sfxinfo[id].singular = orig[1]
        sfxinfo[id].flags = orig[2]
    end
    menu_saved, menu_quiet = nil, {}
end
local function enableMenuSounds()
    if menu_saved then return end
    menu_saved = {}
    for id in pairs(menu_copies) do
        menu_saved[id] = {sfxinfo[id].singular, sfxinfo[id].flags}
        sfxinfo[id].singular = true
        sfxinfo[id].flags = $ & ~SF_NOINTERRUPT
    end
end

local fields = {"seesound","attacksound","painsound","deathsound","activesound"}
local switched
local function unswitch()
    for _,v in ipairs(switched) do
        -- Unless another script has changed it since.
        if v[1][v[2]] == copies[v[3]] then v[1][v[2]] = v[3] end
    end
    switched = nil
end
local function switch(map)
    if converted(map) then
        if switched then return end
        switched = {}
        for i = 0,#mobjinfo-1 do
            local info = mobjinfo[i]
            for _,field in ipairs(fields) do
                local id = info[field]
                if copies[id] then
                    info[field] = copies[id]
                    switched[#switched+1] = {info,field,id}
                end
            end
        end
    elseif switched then
        unswitch()
    end
end
-- MapChange names the next map before anything in it spawns.
addHook("MapChange",function(map)
    if level.which(map) != "title" then restoreMenuSounds() end
    switch(map)
end)
addHook("MapLoad",function()
    if titleMenu() then enableMenuSounds()
    else restoreMenuSounds() end
end)
addHook("PreThinkFrame",function()
    if titleMenu() then enableMenuSounds()
    else restoreMenuSounds() end
    switch()
end)
-- A later add-on may define objects with SRB2's sounds.
addHook("AddonLoaded",function() if switched then unswitch() end end)

local unfound = {}
-- S_StopSoundByID stops one channel at a time. Stop searching the map
-- as soon as the last channel for this sound has been replaced.
local function finished(origin,id)
    if not S_SoundPlaying(origin,id) then return false end
    for i=1,8 do
        S_StopSoundByID(origin,id)
        S_StartSound(origin,copies[id])
        if not S_SoundPlaying(origin,id) then break end
    end
    return not S_IdPlaying(id)
end
addHook("PostThinkFrame",function()
    if titleMenu() then
        enableMenuSounds()
        for id, copy in pairs(menu_copies) do
            if not S_IdPlaying(id) then
                menu_quiet[id] = nil
            elseif not menu_quiet[id] then
                menu_quiet[id] = true
                S_StartSoundAtVolume(nil, id, 0)
                S_StartSound(nil, copy)
            end
        end
        return
    end
    if gamestate != GS_LEVEL or not converted() then return end
    local playing
    for id in pairs(copies) do
        if not S_IdPlaying(id) then unfound[id] = nil
        elseif not unfound[id] then
            if not playing then playing = {} end
            playing[#playing+1] = id
        end
    end
    if not playing then return end
    for mo in mobjs.iterate() do
        local i = 1
        while i <= #playing do
            if finished(mo,playing[i]) then
                table.remove(playing,i)
                if not playing[1] then return end
            else i = $+1 end
        end
    end
    for _,id in ipairs(playing) do
        if S_IdPlaying(id) then
            for sec in sectors.iterate do
                if finished(sec,id) then break end
            end
            -- No origin: leave it, and stop looking until it ends.
            if S_IdPlaying(id) then unfound[id] = true end
        end
    end
end)
addHook("MapChange",function() unfound = {} end)
