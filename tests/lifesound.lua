-- Run the same score thresholds with stock and 32X Sonic in Sound mode.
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
    local t = leveltime-9
    local index = t/4+1
    if not cases[index] then return end
    local lives,rings,pickup,expected,remaining = unpack(cases[index])
    if t%4 == 0 then
        p.score,p.lives,p.rings = 49950,lives,rings
    elseif t%4 == 1 then
        P_AddPlayerScore(p,100)
        if pickup then P_GivePlayerRings(p,1) end
    elseif t%4 == 2 then
        if not S_IdPlaying(sfx_oneup) or p.lives != expected or p.rings != remaining then
            print("32X FAIL score case "..index.." lives "..p.lives.." rings "..p.rings)
        end
        if index == #cases then print("32X score sound checked") end
    end
end)
