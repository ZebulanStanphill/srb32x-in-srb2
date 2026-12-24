-- Which maps are the pack's own. Each converted map's level header names
-- its kind and its number within that kind (Lua.X32Map and Lua.X32Number
-- in __main__.py): act 1-7, stage 1-6, the title and the credits. The
-- spstage_start and sstage_start ranges would also follow another
-- add-on's MAINCFG onto SRB2's own maps. This file loads first, so every
-- script in the level pack and the character pack can use x32level.
local current, kind, number, slot, pending
local function lookup(map)
    local info = map and mapheaderinfo[map]
    if not info then return end
    return info.x32map, tonumber(info.x32number)
end
-- The kind and number of a map, the current one by default.
local function which(map)
    if map != nil then return lookup(map) end
    -- A demo can query its header before loading geometry, then run two
    -- tic-zero frames before MapLoad. Retry as soon as its layout arrives.
    if gamemap != current or (pending and #lines == pending[1] and #sectors == pending[2]) then
        current,pending = gamemap,nil
        kind,number = lookup(gamemap)
        -- Geometry and recordings use fixed slots. A later add-on may
        -- replace a slot or put a different converted map there.
        local name = G_BuildMapName(gamemap)
        -- A WAD-only replacement inherits the old header. Never use
        -- indices for the original layout in a differently sized map.
        local layout = layouts[name]
        slot = nil
        if layout and (#lines != layout[1] or #sectors != layout[2]) then
            kind,number,pending = nil,nil,layout
        elseif (kind == "act" and number and name == "MAPX"..number)
        or (kind == "stage" and number and name == "MAPY"..(number-1))
        or (kind == "title" and name == "MAPXT")
        or (kind == "credits" and name == "MAPXC") then slot = name end
    end
    return kind,number
end
-- A later add-on can rewrite level headers.
local function invalidate() current = nil end
addHook("AddonLoaded",invalidate)
-- A header can be queried before the new geometry is ready.
addHook("MapLoad",invalidate)
addHook("MapChange",invalidate)

local found = {}
rawset(_G,"x32level",{
    which = which,
    slot = function()
        which()
        return slot
    end,
    -- A converted act, MAPX1-X7 (or only act n), where the world hooks run.
    act = function(n)
        local k,i = which()
        return gamestate == GS_LEVEL and k == "act" and (n == nil or i == n)
    end,
    -- A converted special stage, MAPY0-Y5 (or only stage n).
    stage = function(n)
        local k,i = which()
        return gamestate == GS_LEVEL and k == "stage" and (n == nil or i == n)
    end,
    -- Castle Eggman 1, where chains.lua swings the chains at host rate.
    castle = function()
        local k,i = which()
        return k == "act" and i == 7
    end,
    -- The map number of act or stage n.
    map = function(k,n)
        local key = k..n
        if found[key] == nil then
            found[key] = false
            for map=1,#mapheaderinfo do
                local a,b = lookup(map)
                if a == k and b == n then found[key] = map break end
            end
        end
        return found[key] or nil
    end,
})
addHook("AddonLoaded",function() found = {} end)

-- separate.lua, the last script, shows private sprite copies after the last
-- thinker. This hook, the pack's first, gives SRB2's sprites back before
-- any other script's PreThinkFrame hook or thinker sees them.
addHook("PreThinkFrame",function()
    local restore = x32level.restore
    if restore then restore() end
    if x32level.restorePositions then x32level.restorePositions() end
end)
