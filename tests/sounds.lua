-- Run once with +skin sonic and once with +skin sonic32x, with sound on.
local slots = {{SKSJUMP,sfx_jump},{SKSSPIN,sfx_spin},{SKSSPNDSH,sfx_spndsh},
               {SKSSKID,sfx_skid},{SKSGASP,sfx_gasp},{SKSTHOK,sfx_thok},{SKSZOOM,sfx_zoom}}
addHook("ThinkFrame",function()
    local mo = consoleplayer and consoleplayer.mo
    if not mo then return end
    if leveltime == 6 then
        for _,pair in ipairs(slots) do
            local index,base = pair[1],pair[2]
            if skins["sonic"].soundsid[index] != base or skins["sonic32x"].soundsid[index] == base then
                print("32X FAIL character sound slot "..index)
            end
        end
        -- The countdown has no skin slot and is routed after player movement.
        S_StartSound(mo,sfx_dwnind)
    elseif leveltime == 7 then
        local custom = mo.skin == "sonic32x"
        if S_SoundPlaying(mo,sfx_x32dwn) != custom or S_SoundPlaying(mo,sfx_dwnind) == custom then
            print("32X FAIL countdown routing")
        end
        print("32X sounds checked "..mo.skin)
    end
end)
