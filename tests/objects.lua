-- Load after the add-on on MAPX1. Allow 110 tics for all five shields,
-- a Force hit, an Elemental slam, springs, a checkpoint, reward icons and pickup sparkles.
local cases = {
    {4,SH_FORCE|1,"XFOR",0,4},
    {15,SH_FORCE,"XFOR",4,4},
    {25,SH_ELEMENTAL,"XELE",0,4},
    {35,SH_ARMAGEDDON,"XARM",0,8},
    {49,SH_ATTRACT,"XMAG",0,7},
    {61,SH_WHIRLWIND,"XWND",0,4},
    {75,SH_ELEMENTAL,"XELE",4,1}
}
local failed,index,seen = 0,0,{}
local function check(pass,msg)
    if pass then return end
    if not failed then print("32X FAIL "..leveltime.." "..msg) end
    failed = $+1
end
local spring,post,ring,stop,spark
local icons = {}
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
        spring = P_SpawnMobjFromMobj(p.mo,0,0,128*FRACUNIT,MT_YELLOWSPRING)
        spring.state = S_YELLOWSPRING2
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
        spark = P_SpawnMobjFromMobj(p.mo,0,0,0,MT_SPARK)
        spark.state = S_SPRK3
    end
end)

addHook("PostThinkFrame",function()
    if gamemap != spstage_start or not index or leveltime > 100 then return end
    if leveltime <= 76 then
        local step = cases[index]
        for mo in mobjs.iterate() do
            if mo.type == MT_OVERLAY and mo.target and mo.target.flags2 & MF2_SHIELD then
                check(mo.flags2 & MF2_DONTDRAW,"extra shield overlay")
            elseif mo.flags2 & MF2_SHIELD and mo.target == consoleplayer.mo then
                check(sprnames[mo.sprite] == step[3],"wrong orb")
                check(mo.dispoffset < mo.target.dispoffset,"orb in front")
                check(mo.frame >= step[4] and mo.frame < step[4]+step[5],"wrong frame "..mo.frame)
                seen[index] = ($ or 0)|(1<<mo.frame)
            end
        end
    end
    if leveltime >= 7 and leveltime < 48 then
        check(spring.sprite == SPR_XPRY and not spring.frame,"spring transition")
        check(post.sprite == SPR_XTPT and (post.frame & FF_FRAMEMASK) <= 9,"checkpoint transition")
    end
    if leveltime == 81 then
        check(sprnames[stop.sprite] == "XFOR" and stop.frame == 8,"Force stop")
    end
    if leveltime >= 81 and leveltime <= 97 then
        for i,icon in ipairs(icons) do
            check(icon.valid and icon.sprite == states[mobjinfo[rewards[i]].spawnstate].sprite
                and icon.frame == 2,"reward icon "..i)
        end
        check(ring.valid and ring.sprite == SPR_SPRK and ring.frame <= 8,"ring pickup")
        check(spark.valid and spark.frame == (leveltime-81)/2,"pickup sparkle")
    end
    if leveltime == 100 then
        for i,step in ipairs(cases) do
            check(seen[i] == ((1<<step[5])-1)<<step[4],"incomplete cycle "..i)
        end
        print("32X objects failures = "..failed)
    end
end)
