-- Use a real title entry, including SRB2's loading and entrance wipes.
-- The native title request previously played through both of them.
local first
hud.add(function()
    if first == nil then
        first = leveltime
        assert(S_GetMusicPosition() == 0,"music started before title wipe")
    end
end,"title")
addHook("ThinkFrame",function()
    if gamestate != GS_TITLESCREEN or first == nil then return end
    if leveltime == first+53 then
        local pos = S_GetMusicPosition()
        assert(S_MusicName():upper() == "32NTRO","title song missing")
        -- Allow for mixer buffer size and the phase of the display tick.
        assert(abs(pos-1517) < 200,"title audio offset at flash "..pos)
        print("32X title music passed "..pos)
    end
end)
