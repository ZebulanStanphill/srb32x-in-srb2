-- The converter prepends the next open floor/ceiling for each breakable
-- line. Several lines can lead to one wall, so check its current height.
local F = FRACUNIT
local walls, outer, button, trap, rise, pressed
local function campaign()
    return gamemap >= spstage_start and gamemap < spstage_start+7
end

addHook("MapLoad",function()
    walls = breakables[G_BuildMapName(gamemap)]
    outer,button,trap,rise,pressed = nil,nil,nil,nil,nil
    if gamemap != spstage_start+2 and gamemap != spstage_start+5 then return end
    for sec in sectors.iterate do
        if sec.tag == 254 then outer = sec end
        if sec.tag == 255 then button = sec end
    end
    for mo in mobjs.iterate() do
        if mo.type == MT_EGGTRAP then trap = mo break end
    end
end)

addHook("MobjLineCollide",function(mo,line)
    if not walls or not mo.player or not (mo.player.pflags & PF_SPINNING) then return end
    local wall = walls[#line]
    if not wall then return end
    local sec, height = sectors[wall[1]],wall[3]*F
    if wall[2] then
        if sec.ceilingheight >= height then return end
        sec.ceilingheight = height
    else
        if sec.floorheight <= height then return end
        sec.floorheight = height
    end
    S_StartSound(mo,sfx_s3k59)
    for i=1,8 do
        local piece = P_SpawnMobjFromMobj(mo,mo.momx,mo.momy,i*8*F,MT_GFZDEBRIS)
        P_InstaThrust(piece,P_RandomByte()<<24,P_RandomRange(2,7)*F)
        piece.momz, piece.fuse = P_RandomRange(3,9)*F,TICRATE
    end
end,MT_PLAYER)

-- The 32X arenas contain a sector-built capsule. Raise its shell 128
-- units and its button 16 higher. The water in GFZ must stop at the rim.
local function victory(mo)
    if not (button and outer) or rise != nil then return end
    button.floorpic, outer.floorpic = "XF106","XF105"
    for _,sec in ipairs({button,outer}) do
        for floor in sec.ffloors() do
            floor.fofflags = $ & ~FOF_EXISTS
        end
    end
    rise = outer.floorheight
    button.floorheight = rise+16*F
end
addHook("BossDeath",victory,MT_EGGMOBILE)
addHook("BossDeath",victory,MT_EGGMOBILE2)

addHook("ThinkFrame",function()
    if rise == nil or pressed then return end
    if outer.floorheight < rise+128*F then
        if leveltime*30/TICRATE != (leveltime-1)*30/TICRATE then
            outer.floorheight = $+2*F
            button.floorheight = $+2*F
        end
        return
    end
    for p in players.iterate do
        local mo = p.mo
        if not mo or not mo.valid or not mo.health or p.spectator then continue end
        if mo.subsector.sector != button or mo.z != button.floorheight then continue end
        pressed = true
        button.floorheight = $-8*F
        outer.floorheight = $-(gamemap == spstage_start+2 and 64 or 80)*F
        if trap and trap.valid then trap.fuse = TICRATE end
        P_DoPlayerExit(p,true)
        break
    end
end)

-- Opaque pools hide a submerged player if the chase camera stays dry.
-- The cartridge's eye is 41 + 20 + 20 units above a standing player.
local function poolCamera(p,cam)
    if not p or not cam.chase or p.awayviewtics or p.spectator then return end
    local mo = p.mo
    if not mo or not mo.valid or not mo.health or not (mo.eflags & MFE_UNDERWATER)
        or mo.z+mo.height > mo.watertop or mo.eflags & MFE_VERTICALFLIP then return end
    local eye = min(mo.z+81*mo.scale,mo.watertop-8*mo.scale)
    local z = eye-cam.height/2
    if cam.z <= z or z < cam.floorz or not cam.subsector then return end
    for pool in cam.subsector.sector.ffloors() do
        if pool.fofflags & FOF_EXISTS and pool.fofflags & FOF_SWIMMABLE
            and pool.topheight == mo.watertop and pool.bottomheight < z then
            cam.z = z
            if cam.momz > 0 then cam.momz = 0 end
            return
        end
    end
end

addHook("PostThinkFrame",function()
    if not campaign() then return end
    poolCamera(displayplayer,camera)
    if splitscreen then poolCamera(secondarydisplayplayer,camera2) end
end)
