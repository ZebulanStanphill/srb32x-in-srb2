-- SRB2 2.2.15 with digital music and the music version of the 1-up enabled.
-- Exercise both an end-of-stream loop and the jingle late in a long track.
-- The 1-up jingle holds for 4 seconds, the cartridge's EXTRALIFETICS
-- (doomdef.h:453) and SRB2's default extralifetics. Afterward SRB2 resumes
-- the level music where it would have reached without the jingle
-- (s_sound.c:2088-2103). The cartridge starts it over (p_user.c:144-160);
-- the pack keeps SRB2's resume on purpose (FEATURES.md, intentional changes).
local looped, jingle, back, before, failed = nil, nil, nil, nil, 0
local function check(ok,label)
    if not ok then
        failed = $+1
        print("32X FAIL music "..label)
    end
end
addHook("ThinkFrame",function()
    if not consoleplayer or gamemap != spstage_start+1 then return end
    local t, name = leveltime,S_MusicName():upper()
    if t == 10 then
        -- The loop starts after the cymbal tails that ring past the source loop.
        check(name == "32GFZ2" and abs(S_GetMusicLoopPoint()-6737) <= 3,"GFZ2 loop point")
        check(extralifetics == 4*TICRATE,"extra-life jingle length "..extralifetics)
        S_SetMusicPosition(89200)
    elseif t >= 11 and t < 68 then
        local pos = S_GetMusicPosition()
        if pos >= 6100 and pos < 11000 then looped = true end
    elseif t == 68 then
        S_SetMusicPosition(75000)
    elseif t == 83 then
        before = S_GetMusicPosition()
        P_PlayLivesJingle(consoleplayer)
    elseif t > 83 and not back then
        if name == "321UP" then jingle = true end
        if jingle and name == "32GFZ2" then
            back = t
            -- pw_extralife starts at extralifetics+1, and P_PlayerThink
            -- restores the music when it reads 1, before counting it down.
            check(t-83 == extralifetics+1,"jingle held "..(t-83).." tics")
        end
    elseif back and t == back+1 then
        -- The song carries on from the old position plus the time away.
        local expected = before+(back-83)*1000/TICRATE
        local pos = S_GetMusicPosition()
        check(abs(pos-expected) <= 250,"resumed at "..pos.." ms, expected "..expected)
        check(looped,"GFZ2 did not loop")
        print("32X loop "..tostring(looped).." jingle "..tostring(jingle).." resume "..tostring(pos > 70000))
        print("32X music failures = "..failed)
    end
end)
