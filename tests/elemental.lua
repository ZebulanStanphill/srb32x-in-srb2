-- Real Spin presses on MAP01 and MAPX1, separately and with all packs.
-- Both starts have flat ground here.
local F = FRACUNIT
local skins = {"sonic","tails","knuckles","amy","fang","metalsonic"}
local run,failures,fires = 0,0,0
local enemy,box,impact,before,landed,hit,popped,pose

addHook("MapLoad",function()
    if titlemapinaction or not consoleplayer then return end
    run = $+1
    R_SetPlayerSkin(consoleplayer,skins[run])
    enemy,box,impact,before,landed,hit,popped,pose = nil
    fires = 0
end)

local function check(ok,msg)
    if ok then return end
    failures = $+1
    print("32X FAIL elemental "..leveltime.." "..msg)
end

local function reset(p,shield)
    P_ResetPlayer(p)
    P_SetOrigin(p.mo,-48*F,-272*F,0)
    p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
    P_SwitchShield(p,shield)
end

local function target(mo,kind)
    local obj = P_SpawnMobj(mo.x,mo.y,0,kind)
    obj.flags = $|MF_NOTHINK|MF_NOGRAVITY
    return obj
end

addHook("MobjSpawn",function() fires = $+1 end,MT_SPINFIRE)
addHook("TouchSpecial",function(obj,mo)
    if obj == enemy and mo.player == consoleplayer then impact = mo.momz end
end,MT_BLUECRAWLA)
addHook("MobjThinker",function(mo)
    if mo.player == consoleplayer then before = mo.momz end
end,MT_PLAYER)

addHook("PreThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo then return end
    local cmd = p.cmd
    cmd.forwardmove,cmd.sidemove,cmd.angleturn,cmd.buttons = 0,0,0,0
    if t >= 10 and t < 25 then cmd.forwardmove = 35 end
    if (t >= 10 and t < 25) or (t >= 52 and t < 67) or (t >= 122 and t < 137) then
        cmd.buttons = BT_JUMP
    elseif t == 25 or (t >= 67 and t < 80) or t == 83 or t == 137 then
        cmd.buttons = BT_SPIN
    end
    if t >= 150 and t <= 162 and run == 1 then cmd.buttons = BT_SPIN end
    if run == 2 and gamemap != 1 then
        if t >= 152 and t < 158 then cmd.buttons = BT_JUMP end
        if t == 158 then cmd.buttons = BT_SPIN end
    end
    if t >= 170 and t <= 185 then cmd.buttons = BT_JUMP end
    if t == 186 then cmd.buttons = BT_SPIN end
    if t == 187 then P_SwitchShield(p,SH_FORCE|1) end
    if t == 67 then enemy = target(p.mo,MT_BLUECRAWLA) end
    if t == 83 then box = target(p.mo,MT_RING_BOX) end
end)

addHook("PostThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo then return end
    local mo = p.mo
    if t == 8 then
        reset(p,SH_ELEMENTAL)
    elseif t == 25 then
        check(mo.z > 50*F and (mo.momx or mo.momy),"jump with horizontal motion")
    elseif t == 26 then
        check(not mo.momx and not mo.momy and mo.momz <= -24*F,"vertical dive "..mo.momz)
        for orb in mobjs.iterate() do
            if orb.type == MT_ELEMENTAL_ORB and orb.target == mo and orb.tracer
            and orb.tracer.state == S_ELEMF9 then
                pose = true
                if gamemap != 1 then check(orb.frame == 4,"campaign descent frame") end
            end
        end
        check(pose,"stomp animation")
    elseif t > 26 and t <= 44 then
        if P_IsObjectOnGround(mo) then landed = true end
        if landed then
            check(not mo.momz and P_IsObjectOnGround(mo),"floor bounce")
            if gamemap == 1 then
                check(fires == 8,"expected one ring of eight flames, got "..fires)
            else
                check(not fires,"campaign landing fire")
            end
        else
            check(not fires,"fire before landing")
        end
        if t == 44 then check(landed,"never landed") end
    elseif t == 50 then
        -- Clear the lingering fire before placing a Crawla under the player.
        for flame in mobjs.iterate() do
            if flame.type == MT_SPINFIRE and flame.target == mo then P_RemoveMobj(flame) end
        end
        fires = 0
        reset(p,SH_ELEMENTAL)
    elseif enemy and not hit and impact then
        hit = true
        check(not enemy.valid or not enemy.health,"Crawla survived")
        check(impact <= -24*F and abs(mo.momz+impact) <= F/2,"enemy reversal "..impact.." -> "..mo.momz)
    elseif t == 83 then
        check(hit and mo.momz > 0,"holding Spin repeated the stomp or missed the enemy")
        if p.charflags & SF_NOJUMPDAMAGE then
            check(p.pflags & PF_NOJUMPDAMAGE,"jump still damages after rebound")
        end
    elseif t == 84 then
        check(mo.momz <= -24*F,"fresh Spin after rebound")
    elseif box and not popped and (not box.valid or not box.health) then
        popped = true
        check(before <= -24*F and abs(mo.momz+before) <= F/2,"monitor reversal "..before.." -> "..mo.momz)
    elseif t == 120 then
        check(popped,"monitor survived")
        check(not fires,"fire on enemy or monitor rebound")
        reset(p,SH_BUBBLEWRAP)
    elseif t == 138 then
        check(p.pflags & PF_SHIELDABILITY and mo.momz < 0,"Bubble Shield lost its stomp")
    elseif t == 149 and run == 1 then
        reset(p,SH_ELEMENTAL)
        mo.momy = 12*F
        fires = 0
    elseif t == 161 and run == 1 then
        check(p.pflags & PF_SPINNING and fires,"rolling fire setup")
        local trail = false
        for flame in mobjs.iterate() do
            if flame.type == MT_SPINFIRE and flame.target == mo then trail = true break end
        end
        check(trail == (gamemap == 1),"rolling fire on wrong map")
    elseif t == 149 and run == 2 and gamemap != 1 then
        -- Jump and stomp on the bottom of MAPX1's deep pool.
        reset(p,SH_ELEMENTAL)
        P_SetOrigin(mo,8936*F,6808*F,568*F)
        P_SetOrigin(mo,mo.x,mo.y,mo.floorz)
    elseif t == 159 and run == 2 and gamemap != 1 then
        check(mo.eflags & MFE_UNDERWATER and mo.momz <= -24*F,"underwater dive")
    elseif t == 164 and run == 2 and gamemap != 1 then
        check(P_IsObjectOnGround(mo) and not mo.momz and not fires,"underwater landing")
    elseif t == 168 then
        reset(p,SH_ELEMENTAL)
    elseif t == 187 then
        check(mo.momz < 0 and p.pflags & PF_JUMPED and not (p.pflags & PF_NOJUMPDAMAGE),
            "interrupted stomp setup")
    elseif t == 188 then
        -- A shield monitor can award its power during the descent.
        check(p.pflags & PF_JUMPED and p.powers[pw_shield] == (SH_FORCE|1),"shield swap in midair")
        check((p.pflags & PF_NOJUMPDAMAGE != 0) == (p.charflags & SF_NOJUMPDAMAGE != 0),
            "jump damage after interrupted stomp")
        print("32X elemental "..mo.skin.." failures = "..failures)
    end
end)
