-- Load BEFORE the pack on MAPX1. Walk 32X Sonic into a real Crawla again
-- and again and check ring loss, the pain hop, invulnerability and shields
-- against SRB32X p_inter.c P_DamageMobj and p_user.c P_PlayerRingBurst.
local F = FRACUNIT
local HZ = 30
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL damage "..leveltime.." "..label)
    end
end

local X,Y = -48*F,-272*F
local crawla,other
local phase,hit,landed,peak,touched,collected,held = 0
local walking = false
local rings = {}

-- Put Sonic 70 units short of the Crawla, offset 30 units to the side so a
-- knock-back away from the hazard would differ from one against his motion.
local function approach(p)
    local mo = p.mo
    -- Clear earlier spills so Sonic cannot pick them up on the way.
    for ring in mobjs.iterate() do
        if ring.type == MT_FLINGRING then P_RemoveMobj(ring) end
    end
    P_ResetPlayer(p)
    P_SetOrigin(mo,crawla.x-30*F,crawla.y-90*F,0)
    mo.momx,mo.momy,mo.momz = 0,0,0
    mo.angle = ANGLE_90
    walking,hit,landed,peak = true,nil,nil,0
end

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd = p.cmd
    cmd.forwardmove,cmd.sidemove,cmd.buttons,cmd.angleturn = 0,0,0,0
    if walking then cmd.angleturn,cmd.forwardmove = 16384,50 end
end)

local function flung()
    local list = {}
    for mo in mobjs.iterate() do
        if mo.type == MT_FLINGRING and not rings[mo] then list[#list+1] = mo end
    end
    return list
end

local function spilled(count,seconds)
    local list = flung()
    check(#list == count,"spilled "..#list.." rings, expected "..count)
    for _,ring in ipairs(list) do
        rings[ring] = true
        -- tests/momentum.lua checks how fast the rings travel.
        -- Lifetime (8-lossCount)*TICRATE, lossCount += 2 per hit (p_user.c:195,222).
        check(ring.fuse <= seconds*TICRATE and ring.fuse >= seconds*TICRATE-2,
            "ring lifetime "..ring.fuse.." expected "..seconds.."s")
    end
end

-- p_inter.c:598-616 P_DoPlayerPain lifts Sonic one fixed-point bit and
-- sets 6.9 units of upward momentum. p_user.c:368-382 P_PlayerZMovement
-- moves by it and then takes half a unit off, every 30 Hz tick, until he
-- reaches the floor. Sample that path after the given number of 35ths of
-- a cartridge tick (each SRB2 tic is 30 of them), from the start of the
-- tic of the hit, and give the apex too.
-- Under water P_DoPlayerPain hops 4 units per tick (p_inter.c:604-605),
-- and P_PlayerZMovement takes GRAVITY/2/3 off each tick (p_user.c:412-413).
local PAIN, GRAVITY = 452198, F/2
local DEEP, DEEPGRAVITY = 4*F, F/2/3
local function hop(units,v0,g)
    v0,g = v0 or PAIN,g or GRAVITY
    local z,v = 1,v0
    for i=1,units/35 do
        z,v = $+v,$-g
        if z <= 0 then return 0 end
    end
    return max(0,z+v*(units%35)/35)
end
local function top(v0,g)
    local z,v = 1,v0
    while v > 0 do z,v = $+v,$-g end
    return z
end
local apex = top(PAIN,GRAVITY)
-- The Greenflower pool's floor at (8936, 6900) is 352 units up, its water
-- 216 deep.
local POOL = {x=8936*F,y=6900*F,z=352*F}

-- Returns true on the tick the hit lands.
local function onHit(p,mo,t)
    if hit or not P_PlayerInPain(p) then return false end
    hit,walking = t,false
    return true
end

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t == 7 then
        crawla = P_SpawnMobj(X+30*F,Y+120*F,0,MT_BLUECRAWLA)
        crawla.flags = $|MF_NOTHINK
        p.rings = 10
        approach(p)
        phase = 1
        return
    end
    if phase == 1 then
        if onHit(p,mo,t) then
            check(p.rings == 0 and mo.health,"10 rings lost, still alive")
            check(p.powers[pw_flashing] == flashingtics,"flashing starts at 3 seconds")
            return
        end
        if not hit then
            check(t < 60,"never reached the Crawla")
            return
        end
        if t == hit+1 then
            -- P_DoPlayerPain: six units per 30 Hz tick against Sonic's own
            -- +Y motion (p_inter.c:609-611), not away from the Crawla.
            check(abs(mo.momx) < 2 and abs(mo.momy+6*F*HZ/TICRATE) < 2,
                "knock-back "..mo.momx.." "..mo.momy)
            spilled(10,8)
        end
        peak = max(peak,mo.z)
        -- Follow the whole cartridge hop from the first tic after the hit.
        -- The tic that straddles the apex shows the apex itself.
        local units = (t-hit+1)*HZ
        local want = hop(units)
        local apexUnits = 35*((PAIN+GRAVITY-1)/GRAVITY)
        if not landed and not (units-HZ < apexUnits and units > apexUnits) then
            check(abs(mo.z-want) <= 2,"hop height "..(t-hit).." tics after the hit "
                ..mo.z.." expected "..want)
        end
        if P_PlayerInPain(p) then
            -- Flashing holds until the pain state ends (p_mobj.c:200-204).
            check(p.powers[pw_flashing] == flashingtics,"flashing during hop")
        elseif not landed then
            landed = t
            -- 14 rising steps total 51.1 units, and he lands 29 cartridge
            -- ticks after the hit, in the first tic the path reaches the floor.
            check(abs(peak-apex) <= 2,"hop apex "..peak.." expected "..apex)
            local down = hit
            while hop((down-hit+1)*HZ) > 0 do down = $+1 end
            check(landed == down,"hop airtime "..(landed-hit).." expected "..(down-hit))
            check(P_IsObjectOnGround(mo) and p.powers[pw_flashing] == flashingtics-1,
                "flashing counts down after landing")
            local ring = P_SpawnMobj(mo.x,mo.y,mo.z,MT_RING)
            ring.flags = $|MF_NOGRAVITY
        elseif not collected and p.rings > 0 then
            collected = t
            -- No pickups for the first quarter of FLASHINGTICS (p_inter.c:58).
            check(t-landed >= 25 and t-landed <= 28,"pickup delay "..(t-landed))
        end
        if landed and t == landed+30 then
            approach(p)
            hit,phase,touched,held = nil,2,false,p.rings
        end
        return
    end
    if phase == 2 then
        -- Touch the Crawla while flashing. Nothing happens.
        check(collected,"ring never collected")
        if not touched and abs(mo.x-crawla.x) < mo.radius+crawla.radius
        and abs(mo.y-crawla.y) < mo.radius+crawla.radius then touched = t end
        if touched and t > touched+10 then walking = false end
        check(not P_PlayerInPain(p) and p.rings >= held and p.powers[pw_flashing],
            "damaged while flashing")
        if p.powers[pw_flashing] == 1 then
            check(touched,"no contact while flashing")
            p.rings = 3
            approach(p)
            phase = 3
        end
        return
    end
    -- The underwater hop, sampled like the first one.
    if phase == 8 then
        if onHit(p,mo,t) then
            check(mo.eflags & MFE_UNDERWATER and p.rings == 0,"underwater hit "..p.rings)
            return
        end
        if not hit then
            check(t < 1000,"no underwater hit")
            return
        end
        if t == hit+1 then
            check(abs(mo.momx) < 2 and abs(mo.momy+6*F*HZ/TICRATE) < 2,
                "underwater knock-back "..mo.momx.." "..mo.momy)
        end
        local z = mo.z-POOL.z
        peak = max(peak,z)
        local units = (t-hit+1)*HZ
        local want = hop(units,DEEP,DEEPGRAVITY)
        local apexUnits = 35*((DEEP+DEEPGRAVITY-1)/DEEPGRAVITY)
        if not landed and not (units-HZ < apexUnits and units > apexUnits) then
            check(abs(z-want) <= 2,"underwater hop height "..(t-hit).." tics after the hit "
                ..z.." expected "..want)
        end
        if not P_PlayerInPain(p) and not landed then
            landed = t
            local deep = top(DEEP,DEEPGRAVITY)
            check(abs(peak-deep) <= 2,"underwater hop apex "..peak.." expected "..deep)
            local down = hit
            while hop((down-hit+1)*HZ,DEEP,DEEPGRAVITY) > 0 do down = $+1 end
            check(landed == down,"underwater hop airtime "..(landed-hit).." expected "..(down-hit))
            print("32X damage failures = "..failures)
            phase = -1
        end
        return
    end
    -- Later hits: a collected ring resets the loss count, then each hit
    -- takes another two seconds off (p_inter.c:211, p_user.c:222).
    if phase >= 3 then
        if onHit(p,mo,t) then
            check(p.powers[pw_flashing] == flashingtics,"flashing "..phase)
            if phase == 3 then
                check(p.rings == 0,"hit 2 rings")
            elseif phase == 4 then
                check(p.rings == 0,"hit 3 rings")
            elseif phase == 5 then
                check(p.powers[pw_shield] == SH_FORCE and p.rings == 5,"Force loses one hit")
            elseif phase == 6 then
                check(p.powers[pw_shield] == SH_NONE and p.rings == 5,"Force breaks")
            elseif phase == 7 then
                -- P_ShieldDamage detonates Armageddon (p_inter.c:655-658).
                check(p.powers[pw_shield] == SH_NONE and p.rings == 5,"Armageddon breaks")
                check(not (crawla.valid and crawla.health) and not (other.valid and other.health),
                    "Armageddon blast")
            end
            return
        end
        if not hit then
            check(t < 1000,"no hit in phase "..phase)
            if phase >= 5 then check(p.rings == 5,"rings "..p.rings) end
            return
        end
        if t == hit+1 then
            if phase == 3 then spilled(3,8)
            elseif phase == 4 then spilled(3,6)
            else spilled(0,8) end
        end
        if not P_PlayerInPain(p) and P_IsObjectOnGround(mo) then
            phase = $+1
            -- The first cycle already timed the flashing.
            p.powers[pw_flashing] = 0
            if phase == 4 then p.rings = 3
            elseif phase == 5 then P_SwitchShield(p,SH_FORCE|1) p.rings = 5
            elseif phase == 6 then
            elseif phase == 7 then
                P_SwitchShield(p,SH_ARMAGEDDON)
                other = P_SpawnMobj(crawla.x+400*F,crawla.y,0,MT_BLUECRAWLA)
                other.flags = $|MF_NOTHINK
            elseif phase == 8 then
                -- Walk into a Crawla on the pool floor.
                crawla = P_SpawnMobj(POOL.x,POOL.y,POOL.z,MT_BLUECRAWLA)
                crawla.flags = $|MF_NOTHINK
                p.rings = 5
                approach(p)
                P_SetOrigin(mo,mo.x,mo.y,POOL.z)
                return
            else
                print("32X damage failures = "..failures)
                phase = -1
                return
            end
            approach(p)
        end
    end
end)
