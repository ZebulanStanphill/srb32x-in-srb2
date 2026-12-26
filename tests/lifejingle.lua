-- Earn a ring life in Jingle mode. Both packs include a private track,
-- so the character can play it on vanilla maps without replacing _1UP.
local original
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL then return end
    local t,song = leveltime,S_MusicName():upper()
    if t == 10 then
        assert(CV_FindVar("1upsound").value == 0,"expected Jingle mode")
        original = song
        P_GivePlayerRings(p,100)
    elseif t == 12 then
        local expected = "321UP"
        if gamemap == 1 then expected = p.mo.skin == "sonic32x" and "32LIFE" or "_1UP" end
        assert(song == expected,"expected "..expected..", heard "..song)
        assert(not S_IdPlaying(sfx_oneup),"extra 1-up sound")
    elseif t == 155 then
        assert(song == original,"music did not resume")
        print("32X life jingle checked")
    end
end)
