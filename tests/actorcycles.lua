-- Run X1, X5 and X7 with +wait 170, 265 and 245. Track one placed
-- instance of each actor from target acquisition through its last frame.
local plans = {
    MAPX1 = {finish=145,[MT_BLUECRAWLA]={SPR_XOSS,3,4},[MT_REDCRAWLA]={SPR_XPOS,3,1},
        [MT_GFZFISH]={SPR_XISH,2}},
    MAPX5 = {finish=250,[MT_GOLDBUZZ]={SPR_XUZZ,2,2},[MT_REDBUZZ]={SPR_XBUZ,2,2},
        [MT_SPRINGSHELL]={SPR_XSHL,2,4},[MT_TURRET]={SPR_XRET,1}},
    MAPX7 = {finish=225,[MT_EGGGUARD]={SPR_XPSH,10},[MT_FACESTABBER]={SPR_XBFS,3},
        [MT_ROBOHOOD]={SPR_XRCH,3}}
}
local plan,actors,shield,shots,bursts,arrow
local function check(ok,msg)
    if not ok then print("32X FAIL "..G_BuildMapName(gamemap).." "..msg) end
end
addHook("MapChange",function() plan = nil end)
local spark
addHook("MobjThinker",function(mo)
    if mo.sprite == SPR_XFRT then spark = true end
end,MT_THOK)
addHook("MapLoad",function()
    spark = false
    plan = plans[G_BuildMapName(gamemap)]
    actors,shield,shots,bursts,arrow = {},nil,{},0,nil
    if not plan then return end
    for mo in mobjs.iterate() do
        if plan[mo.type] and not actors[mo.type] then
            actors[mo.type] = {mo=mo,seen={},blast={}}
        end
    end
    for kind in pairs(plan) do
        if kind != "finish" then check(actors[kind],"missing actor "..kind) end
    end
end)
-- Include delayed releases such as the Facestabber explosion.
for _,kind in ipairs({MT_FLICKY_01,MT_FLICKY_02,MT_FLICKY_03,MT_FLICKY_12}) do
    addHook("MobjSpawn",function(mo)
        if not plan then return end
        for _,r in pairs(actors) do
            local bot = r.mo
            if bot.valid and bot.x == mo.x and bot.y == mo.y and not bot.health then
                check(not r.animal and mo.z == bot.z+bot.height/2,"Flicky origin")
                r.animal = mo
                break
            end
        end
    end,kind)
end
-- The shooter sets target after spawning the arrow. Other archers can
-- still be firing when the selected one's arrow has already landed.
addHook("MobjThinker",function(mo)
    if plan == plans.MAPX7 and not arrow and mo.target == actors[MT_ROBOHOOD].mo then
        arrow = mo
    end
end,MT_ARROW)
addHook("MobjSpawn",function()
    if plan == plans.MAPX5 then shots[#shots+1] = leveltime*30/TICRATE end
end,MT_TURRETLASER)
addHook("MobjSpawn",function()
    if plan == plans.MAPX5 and leveltime >= 230 then bursts = $+1 end
end,MT_EXPLODE)
addHook("ThinkFrame",function()
    if not plan or not consoleplayer or not consoleplayer.mo then return end
    local p = consoleplayer.mo
    if leveltime == 4 then p.flags = $|MF_NOCLIPTHING end
    for kind,r in pairs(actors) do
        local mo = r.mo
        if not mo.valid or mo.health <= 0 or leveltime < 5 then continue end
        -- Keep the target assigned while the player is out of sight.
        mo.target = p
        if kind == MT_TURRET then
            if leveltime == 6 then P_SetOrigin(p,mo.x+128*FRACUNIT,mo.y,mo.z) end
            if leveltime == 230 then P_KillMobj(mo) end
        elseif kind == MT_EGGGUARD and leveltime == 55 then
            shield = mo.tracer
            P_KillMobj(shield,p,p)
        elseif kind == MT_FACESTABBER and leveltime == 20 then
            mo.x32.phase,mo.x32.rev = "rev",4
        elseif kind == MT_FACESTABBER and leveltime == 55 then
            P_DamageMobj(mo,p,p,1)
        elseif kind == MT_ROBOHOOD and leveltime == 10 then
            P_SetOrigin(p,mo.x,mo.y,mo.z)
        elseif kind == MT_ROBOHOOD and leveltime == 48 then
            P_SetOrigin(p,mo.x+512*FRACUNIT,mo.y,mo.z)
        elseif kind == MT_ROBOHOOD then
            -- Allow for its randomized wake-up, jump, cooldown and windup.
            if leveltime == 160 then
                check(arrow,"archer never fired")
                P_KillMobj(mo,p,p)
            end
        elseif leveltime == 115 then
            P_KillMobj(mo,p,p)
        end
    end
end)
addHook("PostThinkFrame",function()
    if not plan or leveltime < 3 then return end
    if arrow and arrow.valid then
        check(arrow.state == S_ARROW and arrow.frame & FF_FRAMEMASK == 0,"arrow frames")
    end
    if shield and shield.valid then
        check(shield.sprite == SPR_XSHI and not (shield.flags2 & MF2_DONTDRAW),"broken shield art")
    end
    for kind,r in pairs(actors) do
        local mo,def = r.mo,plan[kind]
        if mo.valid then
            local f = mo.frame & FF_FRAMEMASK
            if mo.health > 0 then
                check(mo.sprite == def[1] and f < def[2],"live art "..kind)
                r.seen[f] = true
                if def[3] and f != r.frame then
                    if leveltime >= 30 then
                        if r.tick then check(mo.x32.age-r.tick == def[3],"frame period "..kind) end
                        r.tick = mo.x32.age
                    end
                    r.frame = f
                end
                if kind == MT_FACESTABBER and leveltime == 100 then
                    check(mo.health == 1 and not (mo.flags2 & MF2_FRET),"Facestabber recovery")
                end
            elseif mo.sprite == SPR_BOM1 then
                r.blast[f] = true
            else
                check(kind == MT_FACESTABBER and (mo.sprite == SPR_XBFS or mo.sprite == SPR_NULL),
                    "death art "..kind)
            end
        end
        if leveltime == plan.finish then
            if kind != MT_TURRET then
                local animal = r.animal
                check(animal and animal.valid and animal.target == consoleplayer.mo
                    and not (animal.flags2 & MF2_DONTDRAW),"missing Flicky "..kind)
            end
            for f=0,def[2]-1 do check(r.seen[f],"missing pose "..kind.."/"..f) end
            for f=0,5 do check(r.blast[f],"missing explosion "..kind.."/"..f) end
        end
    end
    if leveltime != plan.finish then return end
    if plan == plans.MAPX5 then
        check(#shots == 14,"turret shot count "..#shots)
        for i=2,#shots do check(shots[i]-shots[i-1] == 8,"turret shot spacing") end
        check(bursts == 8,"turret burst count "..bursts)
    elseif plan == plans.MAPX7 then
        check(arrow and not arrow.valid,"arrow impact")
        check(spark,"Facestabber death sparks")
    end
    print("32X cycles "..G_BuildMapName(gamemap))
end)
