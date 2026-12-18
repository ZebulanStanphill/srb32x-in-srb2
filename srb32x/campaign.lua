-- The campaign's rules that sit with 32X Sonic's hooks. The combined pack
-- loaded player.lua here, between chains.lua and enemies.lua. SRB2 runs
-- hooks in the order they were added, so this file runs the character
-- pack's frame hooks at that point, whichever pack loads first.
local function act()
    return gamestate == GS_LEVEL and gamemap >= spstage_start and gamemap < spstage_start+7
end
rawset(_G,"x32level",{
    -- A converted act, MAPX1-X7, where the world hooks run.
    act = act,
    -- Castle Eggman 1, where chains.lua swings the chains at host rate.
    castle = function() return gamemap == spstage_start+6 end,
})
for _,phase in ipairs({"PreThinkFrame","ThinkFrame","PostThinkFrame","PlayerThink"}) do
    addHook(phase,function(p)
        local sonic = rawget(_G,"x32sonic")
        if not sonic then return end
        for _,fn in ipairs(sonic.frames[phase]) do fn(p) end
    end)
end

-- Techno Hill gas jets fire once when the first steam frame starts.
-- The cartridge uses seven two-tic frames and a fifteen-tic pause.
-- SRB2 normally checks contact for two tics and applies 20 units at 35 Hz.
local function ventMap()
    return gamestate == GS_LEVEL and gamemap >= spstage_start+3 and gamemap <= spstage_start+5
end

addHook("MapThingSpawn",function(jet)
    if ventMap() then
        jet.flags = ($ & ~MF_SPECIAL)|MF_NOGRAVITY
        jet.tics = -1
    end
end,MT_STEAM)

addHook("MobjThinker",function(jet)
    if not ventMap() then return end
    local time = leveltime*30/TICRATE
    -- At the first recorded input the cartridge has already run its
    -- four-second level intro. Spawn tics are randomized to one or two.
    if not jet.x32burst then
        jet.x32burst = 27+P_RandomKey(2)-(4*30+1)%29
    end
    local phase = (time+29-jet.x32burst)%29
    jet.frame = min(6,phase/2)
    if phase >= 14 then jet.flags2 = $|MF2_DONTDRAW
    else jet.flags2 = $ & ~MF2_DONTDRAW end
    if time < jet.x32burst then return true end
    jet.x32burst = $+29
    S_StartSound(jet,P_RandomKey(8) and jet.info.painsound or jet.info.deathsound)
    for p in players.iterate do
        local mo = p.mo
        if not mo or not mo.valid or not mo.health or p.spectator or P_PlayerInPain(p)
        or mo.z < jet.z or mo.z > jet.z+8*FRACUNIT
        or P_AproxDistance(mo.x-jet.x,mo.y-jet.y) > jet.radius+mo.radius then continue end
        P_ResetPlayer(p)
        local sonic = mo.skin == "sonic32x" and rawget(_G,"x32sonic")
        if sonic then
            -- 20 units per cartridge tick on 32X Sonic's own jump clock.
            sonic.steam(mo)
        else
            -- The vent fires on the cartridge's cycle. Its push on other
            -- characters is SRB2's own (p_inter.c:413-433).
            mo.eflags = $|MFE_SPRUNG
            mo.momz = P_MobjFlip(jet)*FixedMul(jet.info.mass,FixedSqrt(FixedMul(jet.scale,mo.scale)))
            if p.panim != PA_FALL then mo.state = S_PLAY_FALL end
        end
    end
    return true
end,MT_STEAM)

-- The 32X timer spends one extra tic when submerged. The host deducts
-- five extra even at the surface, before ThinkFrame, and can end the stage.
local function sphereStage()
    return gamestate == GS_LEVEL and gamemap >= sstage_start and gamemap < sstage_start+6
end

addHook("PlayerThink",function(p)
    if not sphereStage() or p.spectator or p.exiting or not p.nightstime then return end
    local flags = p.mo.eflags
    local protection = (flags & MFE_TOUCHLAVA) and SH_PROTECTFIRE or SH_PROTECTWATER
    if flags & (MFE_TOUCHWATER|MFE_UNDERWATER) and not (p.powers[pw_shield] & protection) then
        p.nightstime = $+5
    end
    if flags & MFE_UNDERWATER then p.nightstime = $-1 end
end)

-- The cartridge switches straight to the jingle on the last sphere.
-- Leave the award and exit to the engine, without the NiGHTS orbit.
addHook("MobjSpawn",function(mo)
    if sphereStage() then mo.flags2 = $|MF2_DONTDRAW end
end,MT_GOTEMERALD)

-- Award the short cartridge jingle on a successful sphere collection.
local previousEmeralds
addHook("MapLoad", function() previousEmeralds = emeralds end)
addHook("ThinkFrame", function()
    if sphereStage() and previousEmeralds != nil and emeralds > previousEmeralds then
        S_StopSoundByID(nil,sfx_cgot)
        S_ChangeMusic("32CHAO", false)
    end
    previousEmeralds = emeralds
end)

-- SRB2 expects seven stages. The main configuration makes MAPY0-Y5 the
-- special stages on every map (g_game.c:4101-4117), and the demo has no
-- seventh, so a token collected anywhere with emeralds 1-6 held would
-- lead to the missing MAPY6 and stop the game. Clear surplus tokens on
-- every map, including any queued while earning emerald six. With all
-- seven, after Castle Eggman 1, SRB2 clears them itself.
addHook("ThinkFrame", function()
    if (emeralds & 63) == 63 then token = 0 end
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
