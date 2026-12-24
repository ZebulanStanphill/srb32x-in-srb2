-- A_DetonChase (p_enemy.c:2298-2308) times beeps against leveltime.
-- Hold the Deton at (128,64,160) from the player. Combining Y and Z
-- first gives 256 units, a four-tick period. XY first would give 240.
local F = FRACUNIT
local bot,failures = nil,0
addHook("PreThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo or t < 10 or t > 80 then return end
    local mo = p.mo
    local x,y,z = mo.x-128*F,mo.y+64*F,mo.z+160*F
    if t == 10 then
        bot = P_SpawnMobj(x,y,z,MT_DETON)
        bot.target = mo
    end
    P_MoveOrigin(bot,x,y,z)
    bot.momx,bot.momy,bot.momz = 0,0,0
end)
addHook("ThinkFrame",function()
    local t = leveltime
    if t < 50 or t > 80 then return end
    -- The randomized initial wait has expired. Stop each beep as soon
    -- as it starts so the next tick can distinguish a new one.
    local tick = t*30/TICRATE
    local expected = tick != (t-1)*30/TICRATE and tick%4 == 0
    local playing = S_SoundPlaying(bot,sfx_deton)
    if playing then S_StopSoundByID(bot,sfx_deton) end
    if playing != expected then
        failures = $+1
        print("32X FAIL Deton beep at "..t.." expected "..tostring(expected))
    end
    if t == 80 then print("32X deton failures = "..failures) end
end)
