-- Load BEFORE the pack on MAPX1. Collect real rings at 99, 199 and 299
-- and home in on a real 1-up monitor. SRB32X p_user.c P_GivePlayerRings
-- awards a life on reaching 100 and 200 rings, never a third, and
-- p_enemy.c A_AwardBox adds one life for the 1-up icon. Passing 50,000
-- points earns nothing during play (p_user.c:708-719).
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL lives "..leveltime.." "..label)
    end
end

local lives,ring,box,jumps
local steps = {
    -- tick, rings before the pickup, lives gained
    {10,99,1}, {20,199,1}, {30,299,0}, {40,49,0}
}
local step = 0

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd = p.cmd
    cmd.forwardmove,cmd.sidemove,cmd.buttons,cmd.angleturn = 0,0,0,0
    if jumps and (leveltime == jumps or leveltime == jumps+8) then cmd.buttons = BT_JUMP end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t < 60 then P_MoveOrigin(mo,-48*F,-272*F,mo.z) end
    if t == 7 then lives = p.lives end
    local s = steps[step+1]
    if t == 48 then
        lives = p.lives
        p.score = 49950
        P_AddPlayerScore(p,100)
    elseif t == 51 then
        check(p.score == 50050 and p.lives == lives,"50,000 points: "..p.score.." lives "..p.lives-lives)
    end
    if s and t == s[1] then
        step = $+1
        p.rings = s[2]
        lives = p.lives
        ring = P_SpawnMobj(mo.x,mo.y,mo.z,MT_RING)
    elseif step > 0 and t == steps[step][1]+3 then
        local prev = steps[step]
        check(not ring.valid or not ring.health,"ring "..step.." not collected")
        check(p.rings == prev[2]+1,"ring count "..p.rings)
        check(p.lives == lives+prev[3],"lives at "..p.rings.." rings: "..p.lives-lives)
        if prev[3] then check(p.powers[pw_extralife],"no 1-up jingle") end
    elseif t == 60 then
        local prev = steps[step]
        check(p.lives == lives+prev[3],"lives at "..p.rings.." rings")
        lives = p.lives
        box = P_SpawnMobj(mo.x,mo.y+160*F,mo.floorz,MT_1UP_BOX)
        jumps = 62
    elseif box and t > 62 and t < 140 and p.lives > lives then
        -- The icon awards the life after it rises out of the broken box.
        check(not box.health and p.lives == lives+1,"1-up monitor")
        print("32X lives failures = "..failures)
        box = nil
    elseif box and t == 140 then
        check(false,"1-up monitor gave no life")
        print("32X lives failures = "..failures)
    end
end)
