-- Load before the pack, or alone. tools/check_game.py runs this script with
-- the same input for each stock character in three sessions: Greenflower 1
-- without the pack, and both Greenflower 1 and MAPX1 with the full pack and
-- with only the pack's maps and SOC. It prints the player on every tic and
-- compares the sessions: they must match exactly, pickups included.
-- Every tenth tic a ring appears at the player, so SRB2's own collision
-- picks it up or refuses it. The player loses a shield to a hit at tic 120
-- and meets a diagonal spring at tic 240 and an upright one at tic 275.
-- On the converted map the enemies are removed first, since their 32X
-- thinkers are world behavior that legitimately differs from SRB2's.
-- Both maps start at the same spot, facing the same line of rings.
local TICS = 300
local base,cleared
-- {first tic, last tic, forward, side, buttons, heading in degrees}
local script = {
    {35,70,50,0,0,0}, {50,58,50,0,BT_JUMP,0},
    {71,110,50,0,0,-90}, {80,84,50,0,BT_JUMP,-90}, {90,100,50,0,BT_JUMP,-90},
    {141,160,50,0,0,180}, {150,160,50,0,BT_SPIN,180},
    {191,215,0,0,BT_SPIN,180},
    {230,260,50,0,0,90}, {240,250,50,0,BT_JUMP,90},
    {261,300,50,30,BT_CUSTOM1,0},
}
local function input(t)
    local fwd,side,buttons,turn = 0,0,0,0
    for _,s in ipairs(script) do
        if t >= s[1] and t <= s[2] then
            fwd,side,buttons,turn = s[3],s[4],buttons|s[5],s[6]
        end
    end
    return fwd,side,buttons,turn
end

addHook("MapLoad",function() base,cleared = ANGLE_45,false end)
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if gamestate != GS_LEVEL or not p or not p.mo or not p.mo.valid then return end
    local cmd,t = p.cmd,leveltime
    if base == nil then return end
    if not cleared then
        cleared = true
        if string.sub(G_BuildMapName(gamemap),4,4) == "X" then
            for mo in mobjs.iterate() do
                if mo.flags & (MF_ENEMY|MF_BOSS) then P_RemoveMobj(mo) end
            end
        end
    end
    local mo = p.mo
    if t >= 40 and t%10 == 0 then P_SpawnMobj(mo.x,mo.y,mo.z,MT_RING) end
    if t == 120 then
        P_SwitchShield(p,SH_PITY)
        P_DamageMobj(mo,nil,nil,1)
    end
    if t == 240 or t == 275 then
        local spring = P_SpawnMobj(mo.x,mo.y,mo.floorz,t == 240 and MT_YELLOWDIAG or MT_YELLOWSPRING)
        spring.angle = mo.angle
    end
    local fwd,side,buttons,turn = input(t)
    cmd.forwardmove,cmd.sidemove,cmd.buttons = fwd,side,buttons
    cmd.angleturn = (base+FixedAngle(turn*FRACUNIT))>>16
end)

addHook("PostThinkFrame",function()
    local p = consoleplayer
    if gamestate != GS_LEVEL or not p or not p.mo or not p.mo.valid or base == nil then return end
    local mo,t = p.mo,leveltime
    if t < 1 or t > TICS then return end
    print(string.format("32X stock trace %s %s %d %d %d %d %d %d %d %d %d %d %d %d %d %d",
        G_BuildMapName(gamemap),mo.skin,t,mo.x,mo.y,mo.z,mo.momx,mo.momy,mo.momz,
        mo.angle>>16,mo.state,mo.height,p.pflags,p.rings,p.score,p.powers[pw_flashing]))
    if t == TICS then
        print("32X stock "..G_BuildMapName(gamemap).." "..mo.skin.." traced "..TICS)
    end
end)
