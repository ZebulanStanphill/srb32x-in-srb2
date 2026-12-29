-- Load before the pack to set water contact just before the engine
-- drains the timer. Use a real pickup for the last sphere of each stage.
local limits = {150,150,140,140,170,100}
local quotas = {100,140,120,80,170,100}
local before, failed, stage
local function check(ok,label)
    if not ok then
        print("32X FAIL spheres "..stage.." "..label)
        failed = $+1
    end
end
addHook("MapLoad",function()
    stage,failed = gamemap-sstage_start+1,0
    if not quotas[stage] then return end
    emeralds = (1<<(stage-1))-1
    -- The main configuration makes MAPY0-Y5 SRB2's special stages.
    check(sstage_start == M_MapNumber("Y0") and smpstage_start == sstage_start
        and G_IsSpecialStage(gamemap),"special stage")
end)
addHook("PlayerThink",function(p)
    if not quotas[stage] or leveltime < 4 or leveltime > 10 then return end
    before = p.nightstime
    local water = 0
    if leveltime == 5 then water = MFE_TOUCHWATER
    elseif leveltime >= 6 and leveltime < 10 then water = MFE_UNDERWATER end
    p.mo.eflags = ($ & ~(MFE_TOUCHWATER|MFE_UNDERWATER))|water
end)
addHook("ThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not quotas[stage] then return end
    if t == 4 then
        check(abs(before-limits[stage]*TICRATE) <= 6,"initial time")
        -- Restoring a completed save adds emeralds without a clear.
        if stage == 2 then emeralds = 127 end
    elseif t == 6 and stage == 2 then
        check(S_MusicName():upper() == "32SS","save restore interrupted music")
        emeralds = 1
    end
    if t >= 4 and t <= 10 then
        check(before-p.nightstime == (t >= 6 and t < 10 and 2 or 1),"drain "..t)
    elseif t == 11 then
        p.spheres = quotas[stage]-1
    elseif t == 14 then
        check(not p.exiting,"early exit")
        for mo in mobjs.iterate() do
            if mo.type != MT_BLUESPHERE or not mo.health then continue end
            P_TouchSpecialThing(mo,p.mo,false)
            break
        end
        check(p.spheres == quotas[stage],"last pickup")
        if stage == 6 then token = 2 end
    elseif t == 16 then
        check(not S_IdPlaying(sfx_cgot),"vanilla emerald sound")
    elseif t == 19 then
        check(p.exiting and emeralds == (1<<stage)-1,"emerald award")
        check(S_MusicName():upper() == "32CHAO","jingle")
        check(not S_IdPlaying(sfx_cgot),"vanilla emerald sound lingered")
        if stage == 6 then check(not token,"seventh stage") end
        for mo in mobjs.iterate() do
            if mo.type == MT_GOTEMERALD then check(mo.flags2 & MF2_DONTDRAW,"orbit") end
        end
        print("32X spheres "..stage.." failures = "..failed)
    end
end)
