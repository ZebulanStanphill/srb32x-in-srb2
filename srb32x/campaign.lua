-- The campaign's rules that sit with 32X Sonic's hooks. The combined pack
-- loaded player.lua here, between chains.lua and enemies.lua. SRB2 runs
-- hooks in the order they were added, so this file runs the character
-- pack's frame hooks at that point, whichever pack loads first.
-- maps.lua sets x32level, with the map tests the packs share.
local level = x32level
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
    return level.act(4) or level.act(5) or level.act(6)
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
        -- Only start a 30 Hz arc when the character can keep sampling it.
        -- Otherwise SRB2 would apply native gravity to a cartridge launch.
        if sonic and mo.scale == FRACUNIT and jet.scale == FRACUNIT
        and not (mo.eflags & (MFE_VERTICALFLIP|MFE_GOOWATER) or jet.eflags & MFE_VERTICALFLIP)
        and not (twodlevel or mo.flags2 & MF2_TWOD or mo.standingslope or mo.flags & MF_NOGRAVITY) then
            sonic.steam(mo)
        else
            -- SRB2's push follows the vent's gravity and both scales (p_inter.c:413-433).
            mo.eflags = $|MFE_SPRUNG
            mo.momz = P_MobjFlip(jet)*FixedMul(jet.info.mass,FixedSqrt(FixedMul(jet.scale,mo.scale)))
            if p.panim != PA_FALL then mo.state = S_PLAY_FALL end
        end
    end
    return true
end,MT_STEAM)

-- The 32X timer spends one extra tic when submerged. The host deducts
-- five extra even at the surface, before ThinkFrame, and can end the stage.
local sphereStage = level.stage

-- The cartridge keeps the stage music to the end and plays sfx_s3k_b2
-- when time runs out (st_main.c:495-498). SRB2 switches to _drown with
-- 10 seconds left and plays sfx_s3k66 at time-up (p_tick.c:605-630),
-- both without an origin, which Lua cannot stop. PlayerThink is the last
-- step of P_PlayerThink, just before P_DoSpecialStageStuff, so end the
-- stage here when SRB2 would, as SRB2 does but with the cartridge sound.
-- SRB2 then skips the player, whose timer reads 0.
freeslot("sfx_x32tup")
addHook("PlayerThink",function(p)
    if not sphereStage() or p.spectator or p.exiting or not p.nightstime then return end
    if not (p.mo and p.mo.valid) then return end
    local flags = p.mo.eflags
    local protection = (flags & MFE_TOUCHLAVA) and SH_PROTECTFIRE or SH_PROTECTWATER
    local wet = flags & (MFE_TOUCHWATER|MFE_UNDERWATER) and not (p.powers[pw_shield] & protection)
    if wet then p.nightstime = $+5 end
    if flags & MFE_UNDERWATER then p.nightstime = $-1 end
    -- SRB2 next takes 5 more in water and 1, and ends the stage at 6.
    if sstimer and p.nightstime-(wet and 5 or 0)-1 <= 6 then
        p.exiting = (14*TICRATE)/5+1
        p.pflags = $ & ~(PF_GLIDING|PF_BOUNCING)
        p.nightstime = 0
        if P_IsLocalPlayer(p) then S_StartSound(nil,sfx_x32tup) end
    end
end)
addHook("MusicChange",function(old,new)
    -- Can't drown in a special stage (p_tick.c:579-586), so this is the
    -- timer's warning.
    if sphereStage() and new:upper() == "_DROWN" then return true end
end)

-- The cartridge switches straight to the jingle on the last sphere.
-- Leave the award and exit to the engine, without the NiGHTS orbit.
addHook("MobjSpawn",function(mo)
    if sphereStage() then mo.flags2 = $|MF2_DONTDRAW end
end,MT_GOTEMERALD)

-- Award the short cartridge jingle on a successful sphere collection.
-- P_GiveEmerald also plays sfx_cgot without an origin; because it is
-- singular, replace it with a silent copy and stop it so only the
-- cartridge's emerald jingle plays.
-- A completed save restores its emeralds during the pre-load ticks.
-- P_GiveEmerald clears stagefailed on success even on a replay with
-- every emerald already held. Wait until after P_RestoreMusic to play.
local awaitingClear = false
addHook("NetVars",function(net) awaitingClear = net(awaitingClear) end)
addHook("MapLoad", function() awaitingClear = sphereStage() and stagefailed end)
addHook("ThinkFrame", function()
    if awaitingClear and not stagefailed and sphereStage() then
        awaitingClear = false
        S_ChangeMusic("32CHAO", false)
    end
end)
addHook("PostThinkFrame", function()
    if not sphereStage() or not S_IdPlaying(sfx_cgot) or not sfxinfo[sfx_cgot].singular then return end
    local mo = consoleplayer and consoleplayer.mo
    if mo and mo.valid then
        S_StartSoundAtVolume(mo, sfx_cgot, 0)
        S_StopSoundByID(mo, sfx_cgot)
    else
        S_StartSoundAtVolume(nil, sfx_cgot, 0)
    end
end)

-- SRB2 expects seven stages. The main configuration makes MAPY0-Y5 the
-- special stages on every map (g_game.c:4101-4117), and the demo has no
-- seventh, so a token collected anywhere with emeralds 1-6 held would
-- lead to the missing MAPY6 and stop the game. Clear surplus tokens on
-- every map, including any queued while earning emerald six. Respect
-- another pack's stage range or a seventh stage added at MAPY6.
local firstStage = M_MapNumber("Y0")
addHook("ThinkFrame", function()
    if not token or (emeralds & 63) != 63 then return end
    local start = (netgame or multiplayer) and smpstage_start or sstage_start
    if start == firstStage and not mapheaderinfo[start+6] then token = 0 end
end)
