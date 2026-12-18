-- MAPY0 and MAPY5 with sound and music on. Run each special-stage timer
-- out. SRB2 asks for _drown with 10 seconds left and plays sfx_s3k66 at
-- time-up (p_tick.c:605-630). The cartridge keeps the stage music and
-- plays sfx_s3k_b2 (st_main.c:495-498), which the pack ships as x32tup.
local failed, asked, stage, ended
local function check(ok,label)
    if not ok then
        failed = $+1
        print("32X FAIL sstimeout "..stage.." "..label)
    end
end
addHook("MapLoad",function()
    stage,failed,asked,ended = G_BuildMapName(gamemap),0,nil,nil
end)
addHook("MusicChange",function(old,new)
    if new:upper() == "_DROWN" then asked = leveltime end
end)
addHook("ThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo or gamestate != GS_LEVEL or not G_IsSpecialStage(gamemap) then return end
    local song = S_MusicName():upper()
    if t == 5 then
        -- Cross 10 seconds on tic 9.
        p.nightstime = 10*TICRATE+4
    elseif t == 12 then
        check(asked == 9,"SRB2 asked for the drowning music at "..tostring(asked))
    elseif t > 5 and t <= 40 then
        check(song == "32SS","stage music with 10 seconds left: "..song)
        if t == 40 then p.nightstime = 9 end
    elseif t > 40 and not ended then
        -- SRB2 counts 9, 8, 7 and would end the stage on reaching 6.
        if p.exiting then
            ended = t
            check(t == 43,"time-up tic "..t)
            check(p.nightstime == 0,"timer "..p.nightstime)
            check(S_IdPlaying(sfx_x32tup),"no cartridge time-up sound")
            check(not S_IdPlaying(sfx_s3k66),"SRB2 time-up sound")
            check(not emeralds,"emerald")
        elseif t > 43 then
            check(false,"no time-up")
            ended = t
        end
    elseif ended and t == ended+10 then
        check(song == "32SS","stage music after time-up: "..song)
        check(not S_IdPlaying(sfx_s3k66),"SRB2 time-up sound later")
        print("32X sstimeout "..stage.." failures = "..failed)
    end
end)
