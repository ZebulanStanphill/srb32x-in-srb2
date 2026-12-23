-- Type 9's offsets encode vectors on 32X. Letting the host interpret
-- them as widths and angles can turn a single end into a row of 128.
local F = FRACUNIT
local function setup(center,mt)
    if not x32level.castle() then return end
    local path = paths[#mt]
    if not path then return end
    local large = mt.options & MTF_AMBUSH
    local link = large and MT_BIGMACECHAIN or MT_SMALLMACECHAIN
    local tip = large and MT_BIGMACE or MT_SMALLMACE
    if center.type == MT_CHAINPOINT then
        tip = large and MT_BIGGRABCHAIN or MT_SMALLGRABCHAIN
    end
    local step = large and 48 or 24
    local last = center
    local function add(kind,dist)
        local piece = P_SpawnMobj(center.x,center.y,center.z,kind)
        piece.tracer, piece.movecount = center,dist
        piece.flags = $|MF_NOCLIP|MF_NOCLIPHEIGHT
        last.hnext = piece
        last = piece
    end
    for i=path[2],path[1]-1 do add(link,i*step) end
    add(tip,(path[1]-1)*step+mobjinfo[tip].radius/F)
    return true
end

local function rotate(center)
    if gamestate != GS_LEVEL or not x32level.castle() or not center.spawnpoint then return end
    local path = paths[#center.spawnpoint]
    if not path then return end
    -- As on the cartridge, distant chains can skip the position updates.
    -- Evaluate once at spawn so every piece has a valid initial position.
    if leveltime > 1 then
        local near = false
        for p in players.iterate do
            if p.mo and p.mo.valid and abs(p.mo.x-center.x) <= 2048*F and abs(p.mo.y-center.y) <= 2048*F then
                near = true
                break
            end
        end
        if not near then return true end
    end
    -- The original makes one revolution per 512/speed cartridge ticks.
    -- Sample at host rate to give a carried player continuous momentum.
    local phase = (leveltime%(512*TICRATE))*30*path[3]
    local angle = ((phase/TICRATE)<<23)+((phase%TICRATE)<<23)/TICRATE
    if path[4] then angle = cos(angle)*path[4]<<9 end
    local c,s = cos(angle),sin(angle)
    local dx = path[5]+FixedMul(path[8],c)+FixedMul(path[11],s)
    local dy = path[6]+FixedMul(path[9],c)+FixedMul(path[12],s)
    local dz = path[7]+FixedMul(path[10],c)+FixedMul(path[13],s)
    local piece = center.hnext
    while piece and piece.valid do
        local d = piece.movecount
        local z = center.z+dz*d-piece.height/(piece.hnext and 4 or 2)
        P_MoveOrigin(piece,center.x+dx*d,center.y+dy*d,z)
        piece = piece.hnext
    end
    return true
end

for _,kind in ipairs({MT_CHAINPOINT,MT_MACEPOINT}) do
    addHook("MapThingSpawn",setup,kind)
    addHook("MobjThinker",rotate,kind)
end
