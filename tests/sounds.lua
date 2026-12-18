-- Run once with +skin sonic and once with +skin sonic32x, with sound on.
local slots = {{SKSJUMP,sfx_jump},{SKSSPIN,sfx_spin},{SKSSPNDSH,sfx_spndsh},
               {SKSSKID,sfx_skid},{SKSGASP,sfx_gasp},{SKSTHOK,sfx_thok},{SKSZOOM,sfx_zoom}}
-- The level pack is absent in the -vanilla run on MAP01.
local level = rawget(_G,"x32level")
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
        -- On a 32X map, SRB2's ring sound started by number from an object
        -- plays the cartridge's private copy by the end of the tic, and
        -- objects name the copies (separate.lua).
        S_StartSound(mo,sfx_itemup)
        if level and (mobjinfo[MT_YELLOWSPRING].painsound != sfx_x32b1 or mobjinfo[MT_RING].deathsound != sfx_x3233
        or mobjinfo[MT_EXTRALARGEBUBBLE].deathsound != sfx_gasp) then
            print("32X FAIL object sounds on a 32X map")
        end
    elseif leveltime == 7 then
        local custom = mo.skin == "sonic32x"
        if S_SoundPlaying(mo,sfx_x32dwn) != custom or S_SoundPlaying(mo,sfx_dwnind) == custom then
            print("32X FAIL countdown routing")
        end
        if level and (not S_SoundPlaying(mo,sfx_x3233) or S_SoundPlaying(mo,sfx_itemup)) then
            print("32X FAIL ring sound routing")
        end
        print("32X sounds checked "..mo.skin)
    end
end)
