-- Load after the add-on on MAPX1. Allow 125 tics for all five shields,
-- a Force hit, an Elemental slam, springs, a checkpoint, reward icons and pickup sparkles.
-- The Force hit lands while the orb shows frame 2, partway through a cycle.
local cases = {
    {4,SH_FORCE|1,"XFOR",0,4},
    {16,SH_FORCE,"XFOR",4,4},
    {25,SH_ELEMENTAL,"XELE",0,4},
    {35,SH_ARMAGEDDON,"XARM",0,8},
    {49,SH_ATTRACT,"XMAG",0,7},
    {61,SH_WHIRLWIND,"XWND",0,4},
    {75,SH_ELEMENTAL,"XELE",4,1}
}
local failed,index,seen,orbs,force = 0,0,{},{},{}
local function check(pass,msg)
    if pass then return end
    if not failed then print("32X FAIL "..leveltime.." "..msg) end
    failed = $+1
end
local post,ring,stop,spark,splash,inv,dust,sphere,flash,ghost
local springs = {
    {MT_YELLOWSPRING,S_YELLOWSPRING2,SPR_XPRY}, {MT_REDSPRING,S_REDSPRING2,SPR_XPRR},
    {MT_YELLOWDIAG,S_YDIAG2,SPR_XYSR}, {MT_REDDIAG,S_RDIAG2,SPR_XRSR},
    {MT_YELLOWHORIZ,S_YHORIZ2,SPR_XSWY}, {MT_REDHORIZ,S_RHORIZ2,SPR_XSWR}
}
local icons,rise = {},{}
local rewards = {MT_RING_ICON,MT_ATTRACT_ICON,MT_FORCE_ICON,MT_ARMAGEDDON_ICON,
    MT_WHIRLWIND_ICON,MT_ELEMENTAL_ICON,MT_SNEAKERS_ICON,MT_INVULN_ICON,MT_1UP_ICON}
addHook("ThinkFrame",function()
    if gamemap != spstage_start or not consoleplayer then return end
    local p = consoleplayer
    local step = cases[index+1]
    if step and leveltime == step[1] then
        index = $+1
        if index == 2 then p.powers[pw_shield] = SH_FORCE
        else P_SwitchShield(p,step[2]) end
        if index == 7 then
            p.pflags = $|PF_SHIELDABILITY
            p.mo.momz = -FRACUNIT
        end
    end
    if leveltime == 6 then
        for i,spec in ipairs(springs) do
            local spring = P_SpawnMobjFromMobj(p.mo,i*48*FRACUNIT,0,128*FRACUNIT,spec[1])
            spring.state = spec[2]
            spec[4] = spring
        end
        splash = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_SPLISH)
        inv = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_IVSP)
        dust = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_SPINDUST)
        sphere = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_BLUESPHERE)
        P_KillMobj(sphere,p.mo,p.mo)
        flash = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_PARTICLE)
        flash.state = S_LASERFLASH
        ghost = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_GHOST)
        ghost.state = S_LASER
        post = P_SpawnMobjFromMobj(p.mo,0,0,128*FRACUNIT,MT_STARPOST)
        post.state = S_STARPOST_STARTSPIN
    end
    if leveltime == 80 then
        for i,kind in ipairs(rewards) do
            icons[i] = P_SpawnMobjFromMobj(p.mo,0,0,0,kind)
            icons[i].target = p.mo
        end
        ring = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_RING)
        P_KillMobj(ring,p.mo,p.mo)
        stop = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_GHOST)
        stop.state = S_FORC21
        stop.destscale,stop.momz,stop.fuse = stop.scale*2,FRACUNIT,10
        spark = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_SPARK)
        spark.state = S_SPRK3
    end
end)

addHook("PostThinkFrame",function()
    if gamemap != spstage_start or not index or leveltime > 105 then return end
    if leveltime <= 76 then
        local step = cases[index]
        for mo in mobjs.iterate() do
            if mo.type == MT_OVERLAY and mo.target and mo.target.flags2 & MF2_SHIELD then
                check(mo.flags2 & MF2_DONTDRAW,"extra shield overlay")
            elseif mo.flags2 & MF2_SHIELD and mo.target == consoleplayer.mo then
                check(sprnames[mo.sprite] == step[3],"wrong orb")
                check(mo.dispoffset < mo.target.dispoffset,"orb in front")
                -- The cartridge's orb states start at their first frame and
                -- advance one frame per 30 Hz tick (info.c S_FORCA1..S_ARMA8).
                orbs[mo] = $ or leveltime
                local frame = mo.frame & FF_FRAMEMASK
                local tick = (leveltime-orbs[mo])*30/TICRATE
                local want = step[4]+tick%step[5]
                if mo.type == MT_FORCE_ORB then
                    -- S_FORCA1-4 are frames 0-3 and S_FORCB1-4 frames 4-7.
                    -- p_base.c:885-888 swaps A1 for B1 on a one-hit shield,
                    -- before the same tick's countdown moves on to B2.
                    local orb = force[mo] or {tick=0,state=0}
                    force[mo] = orb
                    while orb.tick < tick do
                        orb.tick = $+1
                        if not (consoleplayer.powers[pw_shield] & SH_FORCEHP)
                        and orb.state == 0 then orb.state = 4 end
                        if orb.state < 4 then orb.state = (orb.state+1)%4
                        else orb.state = 4+(orb.state-3)%4 end
                    end
                    want = orb.state
                end
                check(frame == want,"shield frame "..frame.." expected "..want)
                seen[index] = ($ or 0)|(1<<frame)
            end
        end
    end
    if leveltime >= 7 and leveltime < 48 then
        for i,spec in ipairs(springs) do
            local spring = spec[4]
            check(spring.valid and spring.sprite == spec[3] and not spring.frame,"spring "..i)
        end
        local t = (leveltime-7)*30/TICRATE
        local spin = {1,2,3,4,5,6,-5,-4,-3,-2,-1,0}
        local frame = spin[t%12+1]
        if t >= 23 then frame = ({7,8,9,8})[(t-23)%4+1] end
        if frame < 0 then frame = (-frame)|FF_HORIZONTALFLIP end
        check(post.sprite == SPR_XTPT and post.frame == frame,"checkpoint transition")
        if t < 18 then
            check(splash.valid and splash.frame == t/2,"splash")
        else check(not splash.valid,"lingering splash") end
        if t < 32 then check(inv.valid and inv.frame == t,"invulnerability sparkle")
        else check(not inv.valid,"lingering sparkle") end
        if t < 14 then check(dust.valid and dust.frame == ("00000011112233"):byte(t+1)-48,"dust")
        else check(not dust.valid or dust.flags2 & MF2_DONTDRAW,"lingering dust") end
        for _,mo in ipairs({sphere,flash,ghost}) do
            check(not mo.valid or mo.flags2 & MF2_DONTDRAW,"extra PC effect")
        end
    end
    if leveltime >= 81 and leveltime < 99 then
        check(stop.valid and sprnames[stop.sprite] == "XFOR" and stop.frame == 8
            and stop.destscale == stop.scale and not stop.momz,"Force stop")
    elseif leveltime == 99 then check(not stop.valid,"lingering Force stop") end
    if leveltime >= 81 and leveltime <= 97 then
        for i,icon in ipairs(icons) do
            check(icon.valid and x32level.sprite(icon) == states[mobjinfo[rewards[i]].spawnstate].sprite
                and icon.frame == 2,"reward icon "..i)
        end
    end
    -- p_base.c lifts an icon 4 units per cartridge tick until it is 62 above
    -- the floor. smooth.lua draws it 35-q 35ths of the step lower on that
    -- tic, q = 30*(t-1)%35, where its rise was one SRB2 tic earlier, and
    -- keeps its game height in x32shown.
    local icon = icons[1]
    if leveltime >= 81 and leveltime <= 97 and icon and icon.valid then
        local z = (icon.x32shown and icon.x32shown[3] or icon.z)-icon.floorz
        local was = rise.z
        if was != nil then
            local ran = leveltime*30/TICRATE != (leveltime-1)*30/TICRATE
            local want = (ran and was < 62*FRACUNIT) and was+4*FRACUNIT or was
            check(z == want,"icon height "..z.." expected "..want)
            local back = want != was and TICRATE-30*(leveltime-1)%TICRATE or 0
            check(icon.z-icon.floorz == z-(z-was)*back/TICRATE,"icon drawn height")
            if want != was then rise.n = ($ or 0)+1 end
        end
        rise.z = z
        if leveltime == 97 then
            check(z >= 62*FRACUNIT and (rise.n or 0) >= 12,"icon rose "..tostring(rise.n).." ticks to "..z)
        end
    end
    if leveltime >= 81 and leveltime <= 101 then
        local frame = (leveltime-81)*30/TICRATE/2
        check(ring.valid and x32level.sprite(ring) == SPR_SPRK and ring.frame == frame,"ring pickup")
        check(spark.valid and spark.frame == frame,"pickup sparkle")
    end
    if leveltime == 105 then
        check(not ring.valid and not spark.valid,"lingering pickup sparkle")
        for i,step in ipairs(cases) do
            local cycle = ((1<<step[5])-1)<<step[4]
            -- The weakened Force orb finishes its first cycle before it switches.
            if i == 2 then cycle = $|(1<<2)|(1<<3)|(1<<0) end
            check(seen[i] == cycle,"incomplete cycle "..i)
        end
        print("32X objects failures = "..failed)
    end
end)
