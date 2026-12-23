-- The engine starts the score sound synchronously, without an origin.
-- Check the mixer before and after the character's PostThinkFrame.
local lives
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL then return end
    if leveltime == 9 then
        p.score = 49950
        lives = p.lives
    elseif leveltime == 10 then
        P_AddPlayerScore(p,100)
        if not S_IdPlaying(sfx_oneup) then print("32X FAIL missing score sound") end
    elseif leveltime == 11 then
        if S_IdPlaying(sfx_oneup) or p.lives != lives then print("32X FAIL score life") end
        p.rings = 99
        P_SpawnMobj(p.mo.x,p.mo.y,p.mo.z,MT_RING)
    elseif leveltime == 15 then
        if not S_IdPlaying(sfx_oneup) or p.lives != lives+1 then print("32X FAIL ring life") end
        print("32X score sound checked")
    end
end)
