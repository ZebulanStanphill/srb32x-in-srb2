-- MAPX1 with sound on. SRB32X p_user.c:1768-1772 starts the drowning
-- music when pw_underwater reaches 12*TICRATE+1, a second before the
-- first countdown number at 11 seconds.
local F = FRACUNIT
local mark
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
        if name != "_DROWN" then
            print("32X FAIL drowning music at 12 seconds left: "..name)
        end
        print("32X drownmusic checked")
    end
end)
