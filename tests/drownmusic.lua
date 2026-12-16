-- MAPX1 with sound on. SRB32X p_user.c:1768-1772 starts the drowning
-- music when pw_underwater reaches 12*TICRATE+1, a second before the
-- first countdown number at 11 seconds. SRB2 plays the drowning jingle
-- again at 11 seconds; the song must carry on instead of starting over.
local F = FRACUNIT
local mark, failed = nil, 0
local function check(ok, msg)
    if not ok then
        failed = $+1
        print("32X FAIL "..msg)
    end
end
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local t = leveltime
    if t == 7 then
        P_SetOrigin(p.mo,8936*F,6808*F,352*F)
    elseif t == 12 then
        p.powers[pw_underwater] = 12*TICRATE+3
    elseif t > 12 and not mark and p.powers[pw_underwater] <= 12*TICRATE+1 then
        mark = t
    elseif mark and t == mark+1 then
        local name = S_MusicName():upper()
        check(name == "_DROWN","drowning music at 12 seconds left: "..name)
    elseif mark and t == mark+TICRATE+5 then
        -- Five tics after SRB2's own start at 11 seconds.
        local name, pos = S_MusicName():upper(), S_GetMusicPosition()
        check(name == "_DROWN","drowning music at 11 seconds left: "..name)
        check(pos >= 1000,"drowning music restarted at 11 seconds: "..pos.." ms")
        print("32X drownmusic failures = "..failed)
    end
end)
