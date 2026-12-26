-- Run the same score thresholds with stock and 32X Sonic in Sound mode.
local original,expectedSong
local cases = {
    -- lives before, rings before, collect a ring, lives after, rings after
    {4,0,false,5,0},
    {98,99,true,99,100},
    {99,0,false,99,0},
    {INFLIVES,0,false,INFLIVES,100},
}
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL or leveltime < 9 then return end
    local sonic = p.mo.skin == "sonic32x"
    local t = leveltime-9
    local want = gamemap == 1 and "32LIFE" or "321UP"
    if t == 170 then
        assert(not p.powers[pw_extralife] and S_MusicName():upper() == original,"music did not resume")
        assert(CV_FindVar("1upsound").value == 1,"changed 1-Up setting")
        print("32X score sound checked")
        if sonic then
            expectedSong = want
            p.lives,p.score = 4,49950
            p.pflags = $|PF_FINISHED
            G_ExitLevel()
        end
    end
    local index = t/4+1
    if not cases[index] then return end
    local lives,rings,pickup,expected,remaining = unpack(cases[index])
    if t%4 == 0 then
        if t == 0 then original = S_MusicName():upper() end
        p.score,p.lives,p.rings = 49950,lives,rings
    elseif t%4 == 1 then
        P_AddPlayerScore(p,100)
        if pickup then P_GivePlayerRings(p,1) end
    elseif t%4 == 2 then
        local song = S_MusicName():upper()
        if S_IdPlaying(sfx_oneup) == sonic or song != (sonic and want or original)
        or p.lives != expected or p.rings != remaining then
            print("32X FAIL score case "..index.." song "..song.." sfx "..tostring(S_IdPlaying(sfx_oneup))
                .." lives "..p.lives.." rings "..p.rings)
        end
    end
end)

-- SRB2 awards the life before tallying the bonus, but starts the audio
-- when the displayed score passes 50,000.
local inter = 0
addHook("IntermissionThinker",function()
    if not expectedSong then return end
    inter = $+1
    if inter == 46 then
        local song = S_MusicName():upper()
        assert(song == expectedSong,"tally played "..song)
        print("32X tally jingle checked")
    end
end)
