-- Use a hidden map for the cartridge sequence so the live emerald count
-- is available and SRB2 can still run its normal Credits destination.
local function active()
    return gamestate == GS_LEVEL and G_BuildMapName(gamemap) == "MAPXC"
end

-- F_Ticker counts down from 240 through zero before changing cards.
local duration = 8*30+1

addHook("PlayerThink",function(p)
    if active() then p.pflags = $|PF_FULLSTASIS end
end)

addHook("ThinkFrame",function()
    if active() and leveltime*30/TICRATE >= 8*duration then
        G_ExitLevel(nil,1)
    end
end)

hud.add(function(v)
    if not active() then return end
    -- Keep the last card black during the handoff to the native credits.
    local time = min(8*duration-1,leveltime*30/TICRATE)
    local page = 1+time/duration
    local elapsed = time%duration
    local left = duration-1-elapsed
    v.drawFill(0,0,320,200,31)
    local gems = emeralds & 63
    v.draw(0,0,v.cachePatch("X32CR"..(page == 8 and gems == 63 and 9 or page)))
    if page == 8 then
        for i=0,5 do
            local light = 0
            if gems & (1<<i) then light = 1+(left&1) end
            v.draw(68+32*i,60,v.cachePatch("X32E"..(i+1)..light))
        end
    end
    -- F_Ticker uses palette rows 10 through 6 on entry, then 7 through
    -- 10 on exit. The lightest shade only occurs on the way in.
    if elapsed <= 12 then v.fadeScreen(31,2+2*((12-elapsed)/3))
    elseif left < 12 then v.fadeScreen(31,10-2*(left/3)) end
end,"game")
