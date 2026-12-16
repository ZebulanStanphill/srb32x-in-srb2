-- SRB2 advances native states and links shield overlays after MobjThinker.
-- Apply the cartridge's presentation after those updates, leaving state
-- actions, shield abilities, monitor rewards and collision to the engine.
freeslot("SPR_XFOR","SPR_XELE","SPR_XMAG","SPR_XWND","SPR_XARM")

local shields = {
    [MT_FORCE_ORB] = {SPR_XFOR,4},
    [MT_ELEMENTAL_ORB] = {SPR_XELE,4},
    [MT_ATTRACT_ORB] = {SPR_XMAG,7},
    [MT_WHIRLWIND_ORB] = {SPR_XWND,4},
    [MT_ARMAGEDDON_ORB] = {SPR_XARM,8}
}

local function shield(mo,entry)
    local owner = mo.target
    if not owner or not owner.player or not (mo.flags2 & MF2_SHIELD) then return end
    local p = owner.player
    if mo.x32start == nil then mo.x32start = leveltime end
    local frame = ((leveltime-mo.x32start)*30/TICRATE)%entry[2]
    if mo.type == MT_FORCE_ORB and not (p.powers[pw_shield] & SH_FORCEHP) then
        frame = $+4
    elseif mo.type == MT_ELEMENTAL_ORB and p.pflags & PF_SHIELDABILITY
    and owner.momz*P_MobjFlip(owner) < 0 then
        frame = 4
    end
    -- The cartridge draws these opaque sprites behind Sonic at his feet.
    -- Native translucent orbs sit in front and would cover the player.
    mo.dispoffset = owner.dispoffset-1
    mo.spriteyoffset = FixedDiv(owner.z-mo.z,mo.scale)
    mo.sprite,mo.frame = entry[1],frame
end

local icons = {
    [MT_RING_ICON]=SPR_TVRI, [MT_ATTRACT_ICON]=SPR_TVAT,
    [MT_FORCE_ICON]=SPR_TVFO, [MT_ARMAGEDDON_ICON]=SPR_TVAR,
    [MT_WHIRLWIND_ICON]=SPR_TVWW, [MT_ELEMENTAL_ICON]=SPR_TVEL,
    [MT_SNEAKERS_ICON]=SPR_TVSS, [MT_INVULN_ICON]=SPR_TVIV, [MT_1UP_ICON]=SPR_TV1U
}

local function draw(mo)
    local kind = mo.type
    if shields[kind] then
        shield(mo,shields[kind])
    elseif kind == MT_OVERLAY then
        -- Keep the native tracer for the slam action. The 32X has the
        -- flames in the shield itself and the portrait in the 1-up art.
        local parent = mo.target
        if parent and (shields[parent.type] or parent.type == MT_1UP_ICON
        or parent.type == MT_1UP_BOX) then mo.flags2 = $|MF2_DONTDRAW end
    elseif kind == MT_GHOST and mo.state == S_FORC21 then
        mo.sprite,mo.frame = SPR_XFOR,8
    elseif icons[kind] then
        -- Each monitor has one rising C frame. D-F are PC-only art.
        mo.sprite,mo.frame = icons[kind],2
    elseif kind == MT_SPINFIRE then
        -- Retain a visible flame for the PC Elemental attack's hitbox.
        mo.sprite,mo.frame = SPR_XLAM,FF_FULLBRIGHT|((leveltime*30/TICRATE/2)%4)
    elseif kind == MT_SPINDUST and mo.state >= S_SPINDUST_FIRE1 and mo.state <= S_SPINDUST_FIRE4 then
        mo.sprite,mo.frame = SPR_DUST,mo.state-S_SPINDUST_FIRE1
    elseif kind == MT_JETFUME1 and mo.sprite == SPR_JETF then
        mo.frame = FF_FULLBRIGHT
    elseif kind == MT_DROWNNUMBERS then
        mo.frame = (mo.frame & FF_FRAMEMASK)%6
    elseif kind == MT_ARROW and mo.sprite == SPR_AROW then
        mo.frame = 0
    elseif kind == MT_LASER and mo.state == S_LASERFLASH then
        mo.frame = FF_FULLBRIGHT
    elseif kind == MT_EGGMOBILE_FIRE then
        if mo.state == S_LASERFLAME4 then mo.frame = FF_FULLBRIGHT|2
        elseif mo.state == S_LASERFLAME5 then mo.frame = FF_FULLBRIGHT|3 end
    elseif kind == MT_BOSSJUNK and mo.sprite == SPR_TANK then
        mo.frame = mo.state == S_BOSSSPIGOT and 1 or 0
    elseif kind == MT_GOOPTRAIL then
        -- The cartridge leaves no trail behind the falling goop.
        mo.flags2 = $|MF2_DONTDRAW
    elseif kind == MT_SMOKE and (gamemap == spstage_start+2 or gamemap == spstage_start+5) then
        mo.flags2 = $|MF2_DONTDRAW
    elseif (kind == MT_FLICKY_02 or kind == MT_FLICKY_03) and (mo.frame & FF_FRAMEMASK) == 1 then
        mo.frame = 0
    elseif kind == MT_FLICKY_03 and mo.state == S_FLICKY_03_FLAP2 then
        mo.frame = 2
    elseif mo.sprite == SPR_SPRK then
        -- Both native sparkle variants use the same nine 32X frames.
        mo.frame = min(8,max(0,(18-mo.tics)/2))
    elseif mo.state == S_BLUESPHERESPARK then
        mo.flags2 = $|MF2_DONTDRAW
    elseif mo.sprite == SPR_SPHR then
        mo.sprite,mo.frame = SPR_XPHR,0
    end
end

local pending,pickups = {},{}
local function campaign()
    return gamestate == GS_LEVEL and ((gamemap >= spstage_start and gamemap < spstage_start+7)
        or (gamemap >= sstage_start and gamemap < sstage_start+6))
end
local function queue(mo)
    if campaign() then pending[#pending+1] = mo end
end

local function watch(kind)
    addHook("MobjSpawn",queue,kind)
    addHook("MobjThinker",queue,kind)
end
for kind in pairs(shields) do watch(kind) end
for kind in pairs(icons) do watch(kind) end
for _,kind in ipairs({MT_OVERLAY,MT_GHOST,MT_SPINFIRE,MT_SPINDUST,MT_JETFUME1,MT_DROWNNUMBERS,
    MT_ARROW,MT_LASER,MT_EGGMOBILE_FIRE,MT_BOSSJUNK,MT_GOOPTRAIL,MT_SMOKE,
    MT_FLICKY_02,MT_FLICKY_03,MT_SPARK,MT_FLINGBLUESPHERE}) do watch(kind) end
for _,kind in ipairs({MT_RING,MT_FLINGRING,MT_TOKEN,MT_BLUESPHERE}) do
    -- Track only collected items, not every ring on the map.
    addHook("MobjDeath",function(mo)
        if campaign() then pickups[mo] = true end
    end,kind)
end
addHook("PostThinkFrame",function()
    for mo in pairs(pickups) do
        if mo.valid and mo.health <= 0 then draw(mo) else pickups[mo] = nil end
    end
    for i,mo in ipairs(pending) do
        if mo.valid then draw(mo) end
        pending[i] = nil
    end
end)
