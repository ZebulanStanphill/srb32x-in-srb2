-- Load after the pack on MAPX1, MAPX3, MAPX6 and MAPX7. Follow objects
-- that SRB2 would move with its own code through each cartridge tick and
-- compare them with SRB32X p_base.c P_MobjThinker: P_XYMovement moves by
-- twice the momentum (p_base.c:421), P_ZMovement moves by the vertical
-- momentum and then takes off GRAVITY/2 (p_base.c:546-559). The add-on
-- runs a cartridge tick on every SRB2 tic but one in seven.
local F = FRACUNIT
local GRAVITY = F/2
local failures,name
local function check(ok,label)
    if ok then return end
    failures = $+1
    print("32X FAIL physics "..name.." "..leveltime.." "..label)
end
local function fx(v)
    return (v < 0 and "-" or "")..string.format("%d.%04d",abs(v)/F,abs(v)%F*10000/F)
end
local function tick()
    return leveltime*30/TICRATE != (leveltime-1)*30/TICRATE
end
local function swim(x,y,z)
    for rover in R_PointInSubsector(x,y).sector.ffloors() do
        if rover.fofflags & FOF_EXISTS and rover.fofflags & FOF_SWIMMABLE
        and rover.bottomheight <= z then return rover.topheight end
    end
end
-- One cartridge step of an object with gravity and no special floor rule.
local function step(s, floorz)
    s.x,s.y = $+((2*s.momx) & ~7),$+((2*s.momy) & ~7)
    if s.z <= floorz then
        s.momx,s.momy = FixedMul(s.momx,0xd240),FixedMul(s.momy,0xd240)
    end
    if s.z != floorz or s.momz then
        s.z = $+s.momz
        if s.z <= floorz then
            s.z = floorz
            if s.momz < 0 then s.momz = 0 end
            s.landed = true
        else
            s.momz = $-GRAVITY
        end
    end
end
local function near(mo, s, what, xy)
    if xy != false then
        check(abs(mo.x-s.x) <= 2 and abs(mo.y-s.y) <= 2,what.." at "..fx(mo.x)..","..fx(mo.y)
            .." expected "..fx(s.x)..","..fx(s.y))
    end
    check(abs(mo.z-s.z) <= 2,what.." height "..fx(mo.z).." expected "..fx(s.z))
end

local spawned,state = {},{}
addHook("MapLoad",function()
    failures,name,spawned,state = 0,G_BuildMapName(gamemap),{},{}
end)
for _,kind in ipairs({MT_SMALLBUBBLE,MT_MEDIUMBUBBLE,MT_EXTRALARGEBUBBLE,MT_BOSSJUNK,MT_GOOP}) do
    addHook("MobjSpawn",function(mo)
        if name then spawned[#spawned+1] = {mo=mo,type=mo.type,x=mo.x,y=mo.y,z=mo.z,time=leveltime,cart=leveltime*30/TICRATE} end
    end,kind)
end

-- MAPX1: bubbles in the Greenflower pool by the spawner at (8640, 6016).
-- p_enemy.c:1151-1169 A_BubbleRise runs as each bubble state begins:
-- small and medium bubbles add 1/32 to their rise every tick and drift
-- half a unit at random, the extra-large one rises 1.2 once it grows, and
-- each leaves once its middle passes the surface.
local function bubbles()
    local p,t,s = consoleplayer,leveltime,state
    local mo = p.mo
    -- Note each tick the spawner enters a state that runs A_BubbleSpawn.
    local spawner = s.spawner
    if spawner and spawner.valid then
        if spawner.state != s.spawnerState and (spawner.state == S_BUBBLES1 or spawner.state == S_BUBBLES3) then
            s.chances = $ or {}
            s.chances[t] = true
        end
        s.spawnerState = spawner.state
    end
    if t == 3 then
        P_SetOrigin(mo,8936*F,6808*F,352*F)
        mo.momx,mo.momy,mo.momz = 0,0,0
        mo.flags = $|MF_NOCLIPTHING
        for spawner in mobjs.iterate() do
            if spawner.type == MT_BUBBLES and spawner.x == 8640*F then
                s.spawner,s.spawnerState = spawner,spawner.state
            end
        end
        return
    end
    if t == 5 then
        local x,y,floor = mo.x,mo.y,mo.floorz
        s.x,s.y,s.floor = x,y,floor
        s.top = swim(x,y,floor)
        check(s.top == 568*F,"pool surface")
        local function bubble(kind,dx,dy,z)
            local b = P_SpawnMobj(x+dx*F,y+dy*F,z,kind)
            return {mo=b,z=z,x=b.x,y=b.y,ticks=0}
        end
        -- The pool sector spans 8800-9072 by 6736-6880.
        s.rise = bubble(MT_SMALLBUBBLE,-32,40,floor+16*F)
        s.surface = bubble(MT_SMALLBUBBLE,-32,-40,s.top-6*F)
        s.large = bubble(MT_EXTRALARGEBUBBLE,48,0,floor+16*F)
        s.splits = {}
        for i=1,8 do
            local m = bubble(MT_MEDIUMBUBBLE,32*((i-1)/2)-48,i&1 and -16 or 16,floor+F)
            m.mo.momz = -2*F
            s.splits[i] = m
        end
        s.first = #spawned+1
        return
    end
    if not s.rise then return end
    local cart = tick()
    for _,b in ipairs({s.rise,s.surface,s.large}) do
        if b.done then continue end
        if cart then b.ticks = $+1 end
        local k = b.ticks
        if not b.mo.valid then
            -- The surface bubble leaves in the first tick its middle (2
            -- units up) passes the water, here 6 units above its start.
            check(b == s.surface and k == 17,"bubble removed after "..k.." ticks at "..fx(b.last or 0))
            b.done = true
            continue
        end
        local m = b.mo
        local want
        if m.type == MT_EXTRALARGEBUBBLE then
            -- S_LARGEBUBBLE1 waits 8 ticks before its first rise.
            want = b.z + max(0,k-8)*78643
        else
            want = b.z + k*(k-1)/2*(F/32)
        end
        check(m.z == want,"bubble "..m.type.." after "..k.." ticks at "..fx(m.z).." expected "..fx(want))
        local d = FixedHypot(m.x-b.x,m.y-b.y)
        if cart then
            -- A half-unit drift moves one unit per tick.
            check(d == 0 or abs(d-F) <= 64,"bubble drift step "..fx(d))
        else
            check(d == 0,"bubble moved between cartridge ticks")
        end
        b.x,b.y,b.last = m.x,m.y,m.z
        if b == s.surface then check(k < 17,"bubble lingered above the water")
        elseif k >= 40 then b.done = true end
    end
    -- p_base.c:505-523: a medium bubble reaching the floor splits into four
    -- small ones at up to 31/8, 63/8, 127/8 and 95/8 units, signed (+,+),
    -- (+,-), (-,+) and (-,-), moved twice like any other momentum.
    if not s.split and s.splits[1].mo.valid == false then
        s.split = true
        local ranges = {{32,1,1},{64,1,-1},{128,-1,1},{96,-1,-1}}
        local far = 0
        -- Each medium bubble hits the floor where it started, unmoved.
        for n,m in ipairs(s.splits) do
            local smalls = 0
            for i=s.first,#spawned do
                local e = spawned[i]
                if e.type != MT_SMALLBUBBLE or e.time != t or e.x != m.x or e.y != m.y or e.z != s.floor then continue end
                smalls = $+1
                local r = ranges[smalls] or ranges[1]
                for axis=1,2 do
                    -- BLUA treats 0 as false, so no and/or here.
                    local d = e.mo.y-e.y
                    if axis == 1 then d = e.mo.x-e.x end
                    local units = d*r[axis+1]
                    check(e.mo.valid and units >= 0 and units <= (r[1]-1)*F/4 and units % (F/4) == 0,
                        "medium "..n.." bubble "..smalls.." axis "..axis.." step "..fx(d))
                    if units > 4*F then far = $+1 end
                end
            end
            check(smalls == 4,"medium "..n.." split into "..smalls.." small bubbles")
        end
        check(far > 0,"no split bubble went beyond SRB2's 3.75 units")
        for _,m in ipairs(s.splits) do check(not m.mo.valid,"medium bubble did not split") end
    end
    -- p_enemy.c:1648-1680 A_BubbleSpawn runs on S_BUBBLES1 and S_BUBBLES3,
    -- seven ticks each. The extra-large bubble fills leveltime % 90 < 8.
    -- Otherwise P_Random picks a small, a medium or no bubble, so check
    -- each bubble against the spawner's states rather than a count.
    if t == 195 then
        local last,count,made,chances = nil,0,{},s.chances or {}
        for _,e in ipairs(spawned) do
            if not s.spawner or e.x != s.spawner.x or e.y != s.spawner.y or e.z != s.spawner.z+4*F then continue end
            count = $+1
            made[e.time] = e.type
            check(chances[e.time],"bubble outside A_BubbleSpawn at tick "..e.cart)
            check((e.type == MT_EXTRALARGEBUBBLE) == (e.cart%90 < 8),"bubble type "..e.type.." at tick "..e.cart)
            if last then check((e.cart-last)%14 == 0,"spawn interval "..(e.cart-last)) end
            last = e.cart
        end
        local actions = 0
        for time in pairs(chances) do
            actions = $+1
            if (time*30/TICRATE)%90 < 8 then
                check(made[time] == MT_EXTRALARGEBUBBLE,"no extra-large bubble at tick "..time*30/TICRATE)
            end
        end
        -- Each chance makes a bubble 158 times in 256, so all eleven
        -- come up empty about once in 40,000 seeds.
        check(actions == 11,"spawner acted "..actions.." times")
        check(count >= 1,"spawner made no bubbles")
        check(s.split and s.large.done and s.rise.done and s.surface.done,"bubble checks incomplete")
    end
end

-- MAPX3: p_enemy.c:937-958 P_SpawnBoss1Junk throws two pods 4 units
-- sideways and 4 up for TICRATE ticks. MT_BOSSJUNK is MF_NOCLIP.
local function junk()
    local p,t,s = consoleplayer,leveltime,state
    if t == 4 then p.mo.flags = $|MF_NOCLIPTHING end
    if t == 5 then
        for mo in mobjs.iterate() do
            if mo.type == MT_EGGMOBILE then P_KillMobj(mo,p.mo,p.mo) end
        end
        s.pods = {}
    end
    if not s.pods then return end
    for _,e in ipairs(spawned) do
        if e.type == MT_BOSSJUNK and not e.seen and e.mo.valid then
            e.seen = true
            local a = e.mo.angle + (e.mo.state == S_BOSSEGLZ1 and -ANGLE_90 or ANGLE_90)
            local sim = {x=e.x,y=e.y,z=e.z,momx=FixedMul(4*F,cos(a)),momy=FixedMul(4*F,sin(a)),momz=4*F}
            s.pods[#s.pods+1] = {mo=e.mo,sim=sim,ticks=0,x=e.x,y=e.y,z=e.z}
        end
    end
    local cart = tick()
    for _,pod in ipairs(s.pods) do
        if pod.done then continue end
        local mo = pod.mo
        -- New thinkers run in the tic they are spawned, a cartridge tick.
        if cart then
            pod.ticks = $+1
            if mo.valid then step(pod.sim,mo.floorz) end
        end
        if not mo.valid then
            check(pod.ticks == 30,"pod lasted "..pod.ticks.." ticks, expected 30")
            pod.done = true
            continue
        end
        check(not (mo.flags2 & MF2_DONTDRAW),"pod blinked")
        near(mo,pod.sim,"pod tick "..pod.ticks)
    end
    if t == 145 then
        check(#s.pods == 2,"pods "..#s.pods)
        for _,pod in ipairs(s.pods) do check(pod.done,"pod never left") end
    end
end

-- MAPX6: Egg Slimer's pinch phase, p_base.c:689-745 P_Boss2Thinker and
-- p_enemy.c:1486-1576 A_Boss2Pogo and A_Boss2PogoTarget.
local function slimer()
    local p,t,s = consoleplayer,leveltime,state
    local pmo = p.mo
    if t == 3 then
        pmo.flags = $|MF_NOCLIPTHING
        p.rings = 20
        for mo in mobjs.iterate() do
            if mo.type == MT_EGGMOBILE2 then s.boss = mo end
        end
        P_SetOrigin(pmo,s.boss.x+200*F,s.boss.y,s.boss.floorz)
        pmo.momx,pmo.momy,pmo.momz = 0,0,0
        return
    end
    local boss = s.boss
    if not boss then return end
    if t == 5 then
        boss.health = 4
        P_DamageMobj(boss,pmo,pmo,1)
        s.ticks,s.bounces,s.batches,s.goops = 0,{},{},{}
        -- Leave the goop from the orbit before the pinch phase.
        for _,e in ipairs(spawned) do e.seen = true end
        return
    end
    if t < 5 then return end
    local cart = tick()
    if cart then s.ticks = $+1 end
    -- New goop, sorted into one batch per cartridge tick.
    for _,e in ipairs(spawned) do
        if e.type == MT_GOOP and not e.seen and e.mo.valid then
            e.seen = true
            local batch = s.batches[#s.batches]
            if not batch or batch.time != e.time then
                batch = {time=e.time,count=0,z=e.z,boss=boss.valid and boss.z}
                s.batches[#s.batches+1] = batch
            end
            batch.count = $+1
            -- A_Boss2Pogo aims the eight goops 45 degrees apart at 3 units.
            local a = R_PointToAngle2(0,0,e.mo.momx,e.mo.momy)
            local aimed = false
            for k=0,7 do
                local c = FixedAngle(45*k*F)
                if e.mo.momx == 3*cos(c) and e.mo.momy == 3*sin(c) then aimed = true end
            end
            check(aimed,"goop thrust "..fx(e.mo.momx)..","..fx(e.mo.momy))
            -- Goop thinks in the tick Egg Slimer throws it, up at 4.
            check(e.mo.momz == 4*F-GRAVITY,"goop momz "..fx(e.mo.momz))
            if #s.batches == 1 then
                local g = {mo=e.mo,ticks=1,sim={x=e.x,y=e.y,z=e.z,momx=e.mo.momx,momy=e.mo.momy,momz=4*F}}
                step(g.sim,e.mo.floorz)
                g.fresh = true
                s.goops[#s.goops+1] = g
            end
        end
    end
    -- The first batch: thrown twice its momentum each tick, stopped dead
    -- where it lands (p_base.c:535-540), gone after 255 ticks.
    for _,g in ipairs(s.goops) do
        if g.done then continue end
        if g.fresh then g.fresh = nil
        elseif cart then
            g.ticks = $+1
            if g.mo.valid and not g.sim.landed then
                step(g.sim,g.mo.floorz)
                if g.sim.landed then g.sim.momx,g.sim.momy = 0,0 end
            end
        end
        if not g.mo.valid then
            check(g.ticks == 255 or g.touched == "hit" or g.touched == "late","goop lasted "..g.ticks.." ticks, expected 255")
            g.done = true
            continue
        end
        near(g.mo,g.sim,"goop tick "..g.ticks)
        if g.sim.landed then check(g.mo.frame & FF_FRAMEMASK == 2,"landed goop frame") end
    end
    if not boss.valid or boss.health <= 0 then
        if s.dead == nil then s.dead = t end
        -- p_inter.c:553-559: defeat clears every goop.
        if t == s.dead+2 then
            local left = 0
            for mo in mobjs.iterate() do if mo.type == MT_GOOP then left = $+1 end end
            check(left == 0,left.." goops outlived Egg Slimer")
        end
        return
    end
    local st = boss.state
    -- p_base.c:704-708: the last pain tick clears the flash and stops him.
    if s.last == S_EGGMOBILE2_PAIN and st != S_EGGMOBILE2_PAIN then
        check(st == S_EGGMOBILE2_STND and not (boss.flags2 & MF2_FRET)
            and not boss.momx and not boss.momy and not boss.momz,"pain ends standing still")
        s.stood = s.ticks
    end
    -- The next tick he starts falling and the one after that he sprays,
    -- because A_Boss2TakeDamage left reactiontime at 1.
    if s.stood and #s.batches == 1 and not s.sprayed then
        s.sprayed = true
        check(s.ticks == s.stood+2,"first spray "..(s.ticks-s.stood).." ticks after the pain")
        local b = s.batches[1]
        check(b.count == 8 and b.z == b.boss+108*F,"first spray "..b.count.." goops")
    end
    if st == S_EGGMOBILE2_POGO1 and s.last != S_EGGMOBILE2_POGO1 then s.landed = s.ticks end
    if st == S_EGGMOBILE2_POGO2 and s.last != S_EGGMOBILE2_POGO2 then
        -- POGO1 lasts four ticks from the tick that set it.
        check(s.landed and s.ticks-s.landed == 3,"bounce "..(s.landed and s.ticks-s.landed or "?").." ticks after landing")
        -- Players think first, so the boss saw this flash and distance.
        local dist = P_AproxDistance(boss.x-pmo.x,boss.y-pmo.y)
        local toward = R_PointToAngle2(boss.x,boss.y,pmo.x,pmo.y)
        local turn = boss.angle-toward
        local n = #s.bounces+1
        s.bounces[n] = {batches=#s.batches}
        local kind,momz,speed,heading
        if p.powers[pw_flashing] > TICRATE or boss.flags2 & MF2_FRET then
            -- Back off at wandering speed 2*8, turned by under 256 angle units.
            kind,momz,speed,heading = "retreat",9*F,16*F,boss.angle+ANGLE_180
            check(abs(turn) < 256,"retreat turned "..turn)
        elseif dist < 512*F then
            -- 11.25 up, at the distance over the airtime to the player's head.
            momz = 9*F+(9*F>>2)
            local zoffs = 24*F+(pmo.floorz-boss.floorz)
            local airtime = 2*FixedDiv(-momz-FixedSqrt(FixedMul(momz,momz)+zoffs),GRAVITY)
            kind,speed,heading = "near",-FixedDiv(dist,airtime),boss.angle
            check(turn == 0,"near bounce turned "..turn)
        else
            -- Wander 2*8 units within 63 whole degrees of the player.
            kind,momz,speed,heading = "wander",9*F,16*F,boss.angle
            check(abs(turn) <= 63*ANG1 and abs(turn) % ANG1 <= 1,"wander turned "..turn)
        end
        s[kind] = true
        check(boss.momz == momz,kind.." momz "..fx(boss.momz).." expected "..fx(momz))
        local mx,my = FixedMul(speed,cos(heading)),FixedMul(speed,sin(heading))
        check(abs(boss.momx-mx) <= 1 and abs(boss.momy-my) <= 1,kind.." thrust "..fx(boss.momx)..","..fx(boss.momy)
            .." expected "..fx(mx)..","..fx(my))
        -- p_base.c:421-428 splits moves over 30 units into equal steps.
        local mx,my = (2*boss.momx) & ~7,(2*boss.momy) & ~7
        local ux,uy,steps = mx,my,1
        while abs(ux) > 30*F or abs(uy) > 30*F do ux,uy,steps = $/2,$/2,steps*2 end
        s.moved = {x=boss.x,y=boss.y,ux=ux,uy=uy,steps=steps}
        if n == 2 then
            P_SetOrigin(pmo,boss.x-640*F,boss.y,boss.floorz)
            pmo.momx,pmo.momy,pmo.momz = 0,0,0
        end
    elseif s.moved and cart then
        -- The next tick moves twice the thrust unless a wall stops him.
        -- A blocked step stops him where the last good step left him.
        local m,ok = s.moved,false
        for k=0,m.steps do
            if boss.x == m.x+k*m.ux and boss.y == m.y+k*m.uy then ok = k == m.steps or (boss.momx == 0 and boss.momy == 0) end
        end
        check(ok,"pogo step to "..fx(boss.x)..","..fx(boss.y).." expected "..fx(m.x+m.steps*m.ux)..","..fx(m.y+m.steps*m.uy))
        s.moved = nil
    end
    -- One spray of eight per bounce, once he starts falling.
    for i,b in ipairs(s.bounces) do
        local nextb = s.bounces[i+1]
        if nextb and not b.checked then
            b.checked = true
            check(nextb.batches == b.batches+1 and s.batches[b.batches+1].count == 8,"spray after bounce "..i)
        end
    end
    -- p_inter.c:422-425: the goop is a pickup that hurts and vanishes on
    -- touch. P_CanPickupItem (p_inter.c:56-62) skips it while the flash is
    -- above (FLASHINGTICS/4)*3 = 66 of its 90 ticks; later in the flash it
    -- vanishes harmlessly. The flash holds at 90 through the pain hop
    -- (p_user.c:1832-1833), drops to 89 in the tick it ends (p_mobj.c:
    -- 200-204), then loses one per tick. Touch it during the hop, in the
    -- last refused tic and in the first allowed one.
    s.touches = $ or {}
    local function touch(kind,removed)
        for _,g in ipairs(s.goops) do
            if g.mo.valid and not g.touched then
                g.touched = kind
                local hurt = P_DamageMobj(pmo,g.mo,g.mo,1)
                check(hurt == (kind == "hit"),kind.." goop damage "..tostring(hurt))
                s.touches[#s.touches+1] = {g=g,at=t,removed=removed}
                s[kind] = true
                return
            end
        end
    end
    -- Pick the tic of the hit so that 26 tics after the hop hold only 22
    -- cartridge ticks: the lock then lasts 27 tics, SRB2's 26.
    if #s.bounces == 1 and not s.hit and t*6%7 == 1 then
        p.powers[pw_flashing] = 0
        touch("hit",true)
        check(P_PlayerInPain(p),"goop did not hurt")
    elseif s.hit and P_PlayerInPain(p) then
        if not s.locked then touch("locked",false) end
    elseif s.locked and not s.late then
        s.calm = $ or t
        local function flash(at) return 89-(at*30/TICRATE-s.calm*30/TICRATE) end
        if flash(t) > 66 and flash(t+1) <= 66 then
            touch("edge",false)
        elseif flash(t) <= 66 then
            check(s.edge == true,"no touch in the last refused tic")
            touch("late",true)
        end
    end
    for _,e in ipairs(s.touches) do
        if not e.checked and t >= e.at+2 then
            e.checked = true
            check(e.g.mo.valid != e.removed,e.g.touched.." goop "..(e.removed and "survived" or "vanished"))
        end
    end
    if t == 420 then
        check(s.near and s.retreat and s.wander,"bounces "..#s.bounces.." missed a branch")
        P_KillMobj(boss,pmo,pmo)
    end
    s.last = st
end

-- MAPX7: p_inter.c:370-384 shatters the Egg Guard's shield, which then
-- flies along its facing at 3 units and up at 4 for TICRATE/2 ticks.
-- The shatter comes before the tic's thinkers, as P_PlayerThink comes
-- before P_RunMobjBase (p_tick.c:366-382), and the shield's first tick is
-- the shatter's own.
local function shatter()
    local p,t,s = consoleplayer,leveltime,state
    local pmo = p.mo
    if t == 6 then
        local sh
        for mo in mobjs.iterate() do
            if mo.type == MT_EGGSHIELD then sh = mo break end
        end
        pmo.flags = $|MF_NOCLIPTHING
        P_SetOrigin(pmo,sh.x-FixedMul(96*F,cos(sh.angle)),sh.y-FixedMul(96*F,sin(sh.angle)),sh.z)
        pmo.momx,pmo.momy,pmo.momz = 0,0,0
        P_TouchSpecialThing(sh,pmo,false)
        check(sh.valid and sh.state == S_EGGSHIELDBREAK,"shield intact")
        s.shield = {mo=sh,ticks=0,last={x=sh.x,y=sh.y},sim={x=sh.x,y=sh.y,z=sh.z,
            momx=FixedMul(3*F,cos(sh.angle)),momy=FixedMul(3*F,sin(sh.angle)),momz=4*F}}
    end
end
local function shield()
    local e = state.shield
    if not e or e.done then return end
    if tick() then
        e.ticks = $+1
        if e.mo.valid then
            step(e.sim,e.mo.floorz)
            -- A blocked move stops dead (p_base.c:463).
            if e.mo.x == e.last.x and e.mo.y == e.last.y then
                e.sim.x,e.sim.y,e.sim.momx,e.sim.momy = e.last.x,e.last.y,0,0
            end
        end
    end
    if not e.mo.valid then
        check(e.ticks == 15,"shield lasted "..e.ticks.." ticks, expected 15")
        e.done = true
        return
    end
    near(e.mo,e.sim,"shield tick "..e.ticks)
    e.last = {x=e.mo.x,y=e.mo.y}
end

addHook("PreThinkFrame",function()
    if not name or not consoleplayer or not consoleplayer.mo then return end
    if gamemap == spstage_start+6 then shatter() end
end)
addHook("ThinkFrame",function()
    if not name or not consoleplayer or not consoleplayer.mo then return end
    if gamemap == spstage_start then bubbles()
    elseif gamemap == spstage_start+2 then junk()
    elseif gamemap == spstage_start+5 then slimer()
    elseif gamemap == spstage_start+6 then shield() end
end)
addHook("PostThinkFrame",function()
    if not name then return end
    if gamemap == spstage_start+6 and state.shield and state.shield.mo.valid then
        check(not (state.shield.mo.flags2 & MF2_DONTDRAW),"shield blinked")
    end
    if gamemap == spstage_start+5 then
        for mo in mobjs.iterate() do
            -- p_enemy.c:994-1000 A_BossDeath spawns no junk for Egg Slimer.
            if mo.type == MT_BOSSJUNK then check(false,"Egg Slimer junk") break end
        end
    end
    local ends = {[spstage_start]=196,[spstage_start+2]=146,[spstage_start+5]=430,[spstage_start+6]=40}
    if leveltime == ends[gamemap] then
        if gamemap == spstage_start+6 then check(state.shield and state.shield.done,"shield never left") end
        if gamemap == spstage_start+5 then check(state.dead and state.sprayed and state.late,"pinch phase incomplete") end
        print("32X physics "..name.." failures = "..failures)
    end
end)

-- smooth.lua keeps the bubbles, pods, goop, the shattered shield and Egg
-- Slimer at the game positions checked above, which it stores in x32shown
-- while it draws the object elsewhere. On a
-- cartridge tick it draws an object that moved 35-q 35ths of the step back,
-- q = 30*(t-1)%35 for the tic t its thinker saw, where the cartridge path
-- was one SRB2 tic earlier. On the skipped tic it draws it exactly at its
-- game position, so anything drawn short of it on the tick before is drawn
-- moving.
local SMOOTH = {[MT_SMALLBUBBLE]=true,[MT_MEDIUMBUBBLE]=true,[MT_EXTRALARGEBUBBLE]=true,
    [MT_BOSSJUNK]=true,[MT_GOOP]=true,[MT_EGGSHIELD]=true,[MT_EGGMOBILE2]=true}
local trail = {}
addHook("MapLoad",function() trail = {} end)
addHook("PostThinkFrame",function()
    if not name then return end
    local t = leveltime-1
    local ran = t*30/TICRATE != (t-1)*30/TICRATE
    for mo in mobjs.iterate() do
        if mo.type == MT_EGGSHIELD and mo.state != S_EGGSHIELDBREAK then
            if mo.target and mo.target.valid then
                check(mo.z == mo.target.z,"unbroken shield z "..mo.z.." off guard z "..mo.target.z)
            end
            continue
        end
        if not SMOOTH[mo.type] then continue end
        local x,y,z = mo.x,mo.y,mo.z
        local g = mo.x32shown
        if g then x,y,z = g[1],g[2],g[3] end
        local old = trail[mo]
        if old then
            local dx,dy,dz = x-old[1],y-old[2],z-old[3]
            local back = ran and TICRATE-30*(t-1)%TICRATE or 0
            if max(abs(dx),abs(dy),abs(dz)) > 256*FRACUNIT then back = 0 end
            check(mo.x == x-dx*back/TICRATE and mo.y == y-dy*back/TICRATE
                and (mo.z == z-dz*back/TICRATE or mo.z == mo.floorz),
                "type "..mo.type.." drawn off the line between its cartridge positions")
            -- Drawn short of its game position, it must catch up now.
            check(ran or old[4] == old[1] and old[5] == old[2] and old[6] == old[3]
                or mo.x != old[4] or mo.y != old[5] or mo.z != old[6],
                "type "..mo.type.." drawn standing on a skipped tic")
            trail[mo] = {x,y,z,mo.x,mo.y,mo.z}
        else
            trail[mo] = {x,y,z,mo.x,mo.y,mo.z}
        end
    end
end)
