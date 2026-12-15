-- Keep an unsuccessful second jump available until a target comes into reach.
addHook("AbilitySpecial", function(p)
    if not (p.mo and p.mo.valid and p.mo.skin == "sonic32x") then return end
    if not P_LookForEnemies(p, true, false) then
        S_StartSound(p.mo, sfx_ngskid)
        return true
    end
end)

-- The cartridge charges one speed unit per 30 Hz tick. SRB2 runs at 35 Hz.
addHook("PlayerThink", function(p)
    if not (p.mo and p.mo.valid and p.mo.skin == "sonic32x") then return end
    if p.pflags & PF_STARTDASH then
        p.x32charge = min((p.x32charge or 0) + 1, 2*TICRATE)
        p.dashspeed = min(60, 1 + ((p.x32charge - 1)*30/TICRATE))*FRACUNIT
    else
        p.x32charge = nil
    end
end)

-- Award the short cartridge jingle on a successful sphere collection.
local previousEmeralds
addHook("MapLoad", function() previousEmeralds = emeralds end)
addHook("ThinkFrame", function()
    if gamemap >= sstage_start and gamemap < sstage_start+6
    and previousEmeralds != nil and emeralds > previousEmeralds then
        S_ChangeMusic("32CHAO", false)
    end
    previousEmeralds = emeralds
end)

-- SRB2 expects seven stages. The demo has six, so clear surplus tokens
-- only within this pack, including any queued while earning emerald six.
addHook("ThinkFrame", function()
    if (gamemap >= spstage_start and gamemap < spstage_start+7)
    or (gamemap >= sstage_start and gamemap < sstage_start+6) then
        if (emeralds & 63) == 63 then token = 0 end
    end
end)

-- Techno Hill Act 2 uses a cartridge-only executor to drop the block
-- over its turret. Its front row offset is an absolute destination.
local drop
addHook("MapLoad", function() drop = nil end)
addHook("LinedefExecute", function(line)
    drop = {tag = line.tag, height = line.frontside.rowoffset}
end, "X32DROP")

addHook("ThinkFrame", function()
    if not drop then return end
    local done = true
    for sec in sectors.iterate do
        if sec.tag == drop.tag and sec.floorheight > drop.height then
            sec.floorheight = max(drop.height, sec.floorheight - 8*FRACUNIT)
            done = false
        end
    end
    if done then
        drop = nil
        for mo in mobjs.iterate() do
            if mo.type == MT_TURRET and mo.health > 0 then
                P_KillMobj(mo)
                break
            end
        end
    end
end)
addHook("NetVars", function(net) drop = net(drop) end)
