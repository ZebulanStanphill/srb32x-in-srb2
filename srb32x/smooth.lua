-- Smooth drawing of objects that the cartridge moves at 30 Hz.
--
-- Enemies, bosses, projectiles, Flickies, bubbles, goop, wreckage, the
-- shattered guard shield, monitor icons and the exit sign take their
-- cartridge steps on 30 of SRB2's 35 tics, so each would stand still one
-- tic in seven. Their game positions stay exactly where those steps put
-- them: every contact, sight check, homing target and kill is the same
-- as without this file. Only between the last thinker and the next tic,
-- which is when SRB2 draws, does each object stand on the line from its
-- position before its latest step to its position after it. It is drawn
-- where the cartridge path was at the previous SRB2 tic, 30*(t-1)/35
-- ticks: each tic it covers 30/35 of a step, and on the tic that used to
-- stand still it is drawn exactly at its cartridge position. That trails
-- the game position by at most 30/35 of a step.
--
-- The move to the drawn position and back use P_MoveOrigin, which keeps
-- SRB2's frame interpolation, with MF_NOCLIPTHING so that neither touches
-- or pushes anything. While an object is drawn elsewhere, mo.x32shown holds
-- its game position. An object that a later hook moves while it is drawn,
-- such as a title demo robot, keeps that position. Hooks that run before
-- this file's see drawn positions. One that moves or touches objects there
-- calls x32restore first, as world.lua's conveyor belts do.
local LIMIT = 256*FRACUNIT
local begun, steps, followers, shown = {}, {}, {}, {}

local function move(mo, x, y, z, noclip)
    local flags = mo.flags
    local mask = noclip and (MF_NOCLIP|MF_NOCLIPTHING) or MF_NOCLIPTHING
    if (flags & mask) != mask then mo.flags = flags|mask end
    P_MoveOrigin(mo, x, y, z)
    if mo.valid and mo.flags != flags then mo.flags = flags end
end

-- Call before an object's cartridge step, with the counter that times it
-- (leveltime as the thinkers see it by default). Only its first step of
-- the tic counts.
rawset(_G, "x32step", function(mo, clock)
    if begun[mo] or not mo.valid then return end
    begun[mo] = true
    local q = (30*((clock or leveltime)-1))%TICRATE
    if q < 0 then q = $+TICRATE end
    steps[#steps+1] = {mo, mo.x, mo.y, mo.z, mo.z <= mo.floorz, TICRATE-q}
end)

-- Draw an attached object, such as a jet, with its owner's offset.
rawset(_G, "x32follow", function(mo, owner)
    if mo.valid and owner and owner.valid then followers[#followers+1] = {mo, owner} end
end)

local function show(mo, x, y, z, noclip)
    shown[#shown+1] = {mo, x, y, z, mo.x, mo.y, mo.z, noclip}
    mo.x32shown = {x, y, z}
end

addHook("PostThinkFrame", function()
    local offsets = {}
    for i,s in ipairs(steps) do
        steps[i] = nil
        local mo = s[1]
        begun[mo] = nil
        if not mo.valid then continue end
        local x, y, z = mo.x, mo.y, mo.z
        local dx, dy, dz = x-s[2], y-s[3], z-s[4]
        if dx == 0 and dy == 0 and dz == 0
        or abs(dx) > LIMIT or abs(dy) > LIMIT or abs(dz) > LIMIT then continue end
        local ground = s[5] and z <= mo.floorz and dz != 0
            and mo.flags & (MF_NOGRAVITY|MF_FLOAT|MF_NOCLIP) == 0
        local back = s[6]
        move(mo, x-dx*back/TICRATE, y-dy*back/TICRATE, z-dz*back/TICRATE)
        if not mo.valid then continue end
        -- Keep walkers on the floor under them when they cross a step.
        if ground and mo.z != mo.floorz
        and mo.floorz >= min(z, s[4]) and mo.floorz <= max(z, s[4]) then
            move(mo, mo.x, mo.y, mo.floorz)
        end
        if not mo.valid then continue end
        offsets[mo] = {mo.x-x, mo.y-y, mo.z-z}
        show(mo, x, y, z)
    end
    for i,f in ipairs(followers) do
        followers[i] = nil
        local mo, o = f[1], f[2].valid and offsets[f[2]]
        if not (o and mo.valid) or offsets[mo] then continue end
        local x, y, z = mo.x, mo.y, mo.z
        move(mo, x+o[1], y+o[2], z+o[3], true)
        if mo.valid then
            offsets[mo] = o
            show(mo, x, y, z, true)
        end
    end
end)

-- Put everything back before the players think. Calling it again in the
-- same tic does nothing.
local function restore()
    for i,e in ipairs(shown) do
        shown[i] = nil
        local mo = e[1]
        if not mo.valid then continue end
        mo.x32shown = nil
        if mo.x == e[5] and mo.y == e[6] and mo.z == e[7] then move(mo, e[2], e[3], e[4], e[8]) end
    end
end
rawset(_G, "x32restore", restore)
addHook("PreThinkFrame", restore)

addHook("NetVars", function(net) shown = net(shown) end)
addHook("MapChange", function() begun, steps, followers, shown = {}, {}, {}, {} end)
