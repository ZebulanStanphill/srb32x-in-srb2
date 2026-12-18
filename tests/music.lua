-- SRB2 2.2.15 with digital music and the music version of the 1-up enabled.
-- Exercise both an end-of-stream loop and resume late in a long track.
local looped, jingle, resumed
addHook("ThinkFrame",function()
    if not consoleplayer or gamemap != spstage_start+1 then return end
    local t, name = leveltime,S_MusicName():upper()
    if t == 10 then
        -- The loop starts after the cymbal tails that ring past the source loop.
        if name != "32GFZ2" or abs(S_GetMusicLoopPoint()-6737) > 3 then
            print("32X FAIL GFZ2 music loop point")
        end
        S_SetMusicPosition(89200)
    elseif t >= 11 and t < 68 then
        local pos = S_GetMusicPosition()
        if pos >= 6100 and pos < 11000 then looped = true end
    elseif t == 68 then
        S_SetMusicPosition(75000)
    elseif t == 83 then
        P_PlayLivesJingle(consoleplayer)
    elseif t > 83 and t < 219 then
        if name == "321UP" then jingle = true end
        if jingle and name == "32GFZ2" and S_GetMusicPosition() > 74000 then resumed = true end
    elseif t == 219 then
        if not (looped and jingle and resumed) then print("32X FAIL playback") end
        print("32X loop "..tostring(looped).." jingle "..tostring(jingle).." resume "..tostring(resumed))
    end
end)
