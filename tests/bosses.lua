-- Run MAPX3 then MAPX6, with +wait 595 on each.
local beams, firing, goop, pogo, pop
local boss, frames, jets, pain, fire
local spark,opened,animals,blasts
addHook("MobjThinker",function(mo)
    if mo.sprite == SPR_XFRT then spark = true end
end,MT_THOK)
addHook("MapLoad",function()
    spark,opened,animals,blasts = false,nil,{},{}
    boss,frames,jets,pain,fire = nil,{},{},0,nil
    beams, firing, goop, pogo, pop = 0,false,0,false,false
end)
-- The cartridge switches to the post-boss song at once (p_enemy.c:843-844).
local postboss, bossSong
addHook("MusicChange",function(old,new)
    if gamestate == GS_LEVEL and not postboss
    and new:upper() == mapheaderinfo[gamemap].muspostbossname:upper() then postboss = leveltime end
end)
addHook("MapLoad",function() postboss,bossSong = nil,nil end)
addHook("MobjSpawn",function() goop = $+1 end,MT_GOOP)
addHook("MobjSpawn",function(mo)
    if not fire then fire = mo end
end,MT_EGGMOBILE_FIRE)
addHook("ThinkFrame",function()
    if not consoleplayer or not consoleplayer.mo then return end
    local song = S_MusicName():upper()
    if leveltime == 5 then bossSong = song end
    if postboss and leveltime == postboss then
        -- SRB2 would keep the boss song for a 1.5-second fade (p_enemy.c:3804).
        if song != mapheaderinfo[gamemap].muspostbossname:upper() then print("32X FAIL post-boss music cut "..song) end
    end
    if leveltime == 495 then
        if not postboss then print("32X FAIL no post-boss music") end
        print("32X boss music "..G_BuildMapName(gamemap).." "..tostring(bossSong).." then "..song)
    end
    if leveltime == 4 then
        -- An invulnerable player would also deal unscheduled contact damage.
        consoleplayer.mo.flags = $|MF_NOCLIPTHING
    elseif leveltime == 490 then
        consoleplayer.mo.flags = $ & ~MF_NOCLIPTHING
    end
    for mo in mobjs.iterate() do
        if mo.type == MT_EGGMOBILE or mo.type == MT_EGGMOBILE2 then boss = mo end
        if leveltime == 355 and mo.type == MT_EGGMOBILE then
            P_KillMobj(mo,consoleplayer.mo,consoleplayer.mo)
        elseif mo.type == MT_EGGMOBILE then
            if leveltime == 8 then
                P_SetOrigin(consoleplayer.mo,mo.x-160*FRACUNIT,mo.y,mo.floorz)
                mo.health = 3
                mo.movecount,mo.x32.cooldown = 0,0
            elseif leveltime == 300 then
                P_DamageMobj(mo,consoleplayer.mo,consoleplayer.mo,1)
                if mo.health != 2 then print("32X FAIL Eggmobile damage") end
            end
            local st = states[mo.state]
            local laser = st.var1 == MT_LASER and (st.var2 & 65535) == 3
            if laser and not firing then beams = $+1 end
            firing = laser
            if leveltime == 350 then
                if beams != 3 then print("32X FAIL center beams") end
                print("32X Eggmobile center beams "..beams)
            end
        elseif mo.type == MT_EGGMOBILE2 then
            -- Exercise real damage and recovery through both phases.
            if leveltime >= 10 and leveltime <= 150 and (leveltime-10)%35 == 0
            or leveltime == 185 or leveltime == 270 or leveltime == 355 then
                local hp = mo.health
                P_DamageMobj(mo,consoleplayer.mo,consoleplayer.mo,1)
                if mo.valid and mo.health != hp-1 then print("32X FAIL Egg Slimer hit "..leveltime) end
                if not mo.valid then continue end
            end
            if mo.state == S_EGGMOBILE2_POGO4 and mo.momz > 0 then pogo = true end
            if leveltime == 350 then
                if not goop or not pogo then print("32X FAIL Egg Slimer") end
                print("32X Egg Slimer goop "..goop.." pogo "..tostring(pogo))
            end
        end
    end
    if leveltime > 495 and not opened and consoleplayer.exiting then opened = leveltime end
    -- p_base.c plays the pop from the capsule itself.
    if leveltime > 495 and not pop then
        for mo in mobjs.iterate() do
            if S_SoundPlaying(mo,x32level.sound(sfx_pop)) then pop = true break end
        end
    end
    if leveltime == 495 then
        local first = gamemap == spstage_start+2
        for _,frame in ipairs(first and {1,4,7,9,12,15,17,18,19,20,21} or {0,1,2,3,5,6}) do
            if not frames[frame] then print("32X FAIL missing boss frame "..frame) end
        end
        if not spark then print("32X FAIL missing flee spark") end
        if not (jets[0] and jets[MF2_DONTDRAW]) then print("32X FAIL exhaust blink") end
        if pain != (first and 1 or 7) then print("32X FAIL boss pain count "..pain) end
        if first and not (frames.fire and frames.extinguished) then print("32X FAIL laser fire") end
        for sec in sectors.iterate do
            if sec.tag != 255 then continue end
            local height = gamemap == spstage_start+2 and 112 or 280
            if sec.floorheight != height*FRACUNIT or sec.floorpic != "XF106" then
                print("32X FAIL capsule height")
            end
            P_SetOrigin(consoleplayer.mo,0,0,sec.floorheight+10*FRACUNIT)
            break
        end
    elseif leveltime == 520 then
        if not pop then print("32X FAIL capsule pop") end
        if not consoleplayer.exiting then print("32X FAIL capsule exit") end
        print("32X capsule exit "..consoleplayer.exiting)
    end
end)

-- Check completed frames, including the tic on which damage was applied.
addHook("PostThinkFrame",function()
    if not boss or not boss.valid then return end
    local first = boss.type == MT_EGGMOBILE
    if boss.sprite != (first and SPR_XGGM or SPR_XGGN) then print("32X FAIL native boss art") end
    local frame = boss.frame & FF_FRAMEMASK
    frames[frame] = true
    if leveltime >= 4 and leveltime <= 9 and boss.tracer then
        jets[boss.tracer.flags2 & MF2_DONTDRAW] = true
    end
    if boss.state == S_EGGMOBILE_ROFL then
        local expected = (boss.tics <= 4 and boss.tics > 2) and 18 or 17
        if boss.tics > 34 or frame != expected then print("32X FAIL laugh cadence") end
    end
    if boss.state == S_EGGMOBILE_PAIN or boss.state == S_EGGMOBILE2_PAIN then
        if boss.tics == 24 and not boss.x32testhurt then pain = $+1 end
        boss.x32testhurt = true
    else
        boss.x32testhurt = false
        if boss.state != S_EGGMOBILE_PAIN2 and boss.flags2 & MF2_FRET then
            print("32X FAIL lingering boss flash")
        end
    end
    if fire and fire.valid and fire.state == S_LASERFLAME5 then
        frames.fire = true
        if fire.tics > 2 or fire.frame & FF_FRAMEMASK != 3 then print("32X FAIL lingering fire") end
    elseif frames.fire and not fire.valid then
        frames.extinguished = true
    end
end)

-- Follow the whole two-second release, not just the switch and exit.
local species = {[MT_FLICKY_01]=SPR_FL01,[MT_FLICKY_02]=SPR_FL02,
    [MT_FLICKY_03]=SPR_FL03,[MT_FLICKY_12]=SPR_FL12}
for kind in pairs(species) do
    addHook("MobjSpawn",function(mo)
        if opened then
            animals[#animals+1] = {mo=mo,x=mo.x,y=mo.y,time=leveltime-opened}
        end
    end,kind)
end
addHook("MobjSpawn",function(mo)
    -- A fleeing boss also scatters explosions within its own radius.
    if boss and boss.valid and R_PointToDist2(boss.x,boss.y,mo.x,mo.y) <= 2*boss.radius then return end
    if opened then blasts[#blasts+1] = {x=mo.x,y=mo.y,time=leveltime-opened} end
end,MT_EXPLODE)
addHook("PostThinkFrame",function()
    if not opened or leveltime <= opened then return end
    for _,a in ipairs(animals) do
        local mo = a.mo
        if not mo.valid or x32level.sprite(mo) != species[mo.type] or mo.flags2 & MF2_DONTDRAW
        or mo.target != consoleplayer.mo or mo.frame & FF_FRAMEMASK > 3 then
            print("32X FAIL missing or hidden Flicky")
            return
        end
        if mo.z >= mo.floorz and mo.z+mo.height <= mo.ceilingz then a.visible = true end
        -- A hop aimed at Sonic may be blocked sideways by the button.
        if mo.momz > 0 and mo.frame & FF_FRAMEMASK then a.hopped = true end
        if mo.x != a.x or mo.y != a.y then a.moved = true end
    end
    if leveltime != 584 then return end
    assert(#animals == 16 and #blasts == 16,"incomplete capsule release")
    local moved = 0
    for i,a in ipairs(animals) do
        local b = blasts[i]
        local tick = min(60,i*4-1)
        assert(a.time == (tick*TICRATE+29)/30 and b.time == a.time,"release timing")
        assert(a.x == -b.x and a.y == -b.y,"opposite explosion")
        if a.moved then moved = $+1 end
        assert(a.visible and (i > 9 or a.hopped),"Flicky never emerged or hopped "..i)
    end
    assert(moved,"no animals moved toward Sonic")
    print("32X capsule "..G_BuildMapName(gamemap).." animals 16 explosions 16")
end)

-- smooth.lua keeps both bosses, the Egg Mobile's flames and the released
-- Flickies at their cartridge game positions, stored in x32shown while it
-- draws them elsewhere. On a cartridge tick it draws a mover 35-q 35ths of
-- the step back, q = 30*(t-1)%35 for the tic t its thinker saw, where the
-- cartridge path was one SRB2 tic earlier, and exactly at the game
-- position on the skipped tic, so anything drawn short of it on the tick
-- before is drawn moving. The exhaust is drawn with the boss's own offset.
local SMOOTH = {[MT_EGGMOBILE]=true,[MT_EGGMOBILE2]=true,[MT_EGGMOBILE_FIRE]=true,
    [MT_FLICKY_01]=true,[MT_FLICKY_02]=true,[MT_FLICKY_03]=true,[MT_FLICKY_12]=true}
local trail,moving = {},0
addHook("MapLoad",function() trail,moving = {},0 end)
local function offset(mo)
    local g = mo.x32shown
    if not g then return 0,0,0 end
    return mo.x-g[1],mo.y-g[2],mo.z-g[3]
end
addHook("PostThinkFrame",function()
    local t = leveltime-1
    local ran = t*30/TICRATE != (t-1)*30/TICRATE
    for mo in mobjs.iterate() do
        if mo.type == MT_JETFUME1 and mo.target and mo.target.valid then
            local x,y,z = offset(mo)
            local bx,by,bz = offset(mo.target)
            if x != bx or y != by or z != bz then print("32X FAIL exhaust drawn apart from the boss "..leveltime) end
        end
        if not SMOOTH[mo.type] then continue end
        local x,y,z = mo.x,mo.y,mo.z
        local g = mo.x32shown
        if g then x,y,z = g[1],g[2],g[3] end
        local old = trail[mo]
        if old then
            local dx,dy,dz = x-old[1],y-old[2],z-old[3]
            local back = ran and TICRATE-30*(t-1)%TICRATE or 0
            -- SRB2's max takes two arguments. The fleeing Egg Mobile rises
            -- straight onto its fly point's high floor as it arrives.
            if max(max(abs(dx),abs(dy)),abs(dz)) > 256*FRACUNIT then back = 0 end
            if mo.x != x-dx*back/TICRATE or mo.y != y-dy*back/TICRATE
            or mo.z != z-dz*back/TICRATE and mo.z != mo.floorz then
                print("32X FAIL type "..mo.type.." drawn off the line between its cartridge positions "..leveltime)
            end
            -- Drawn short of its game position, it must catch up now.
            if not ran and (old[4] != old[1] or old[5] != old[2] or old[6] != old[3]) then
                if mo.x == old[4] and mo.y == old[5] and mo.z == old[6] then
                    print("32X FAIL type "..mo.type.." drawn standing on a skipped tic "..leveltime)
                end
                moving = $+1
            end
            trail[mo] = {x,y,z,mo.x,mo.y,mo.z}
        else
            trail[mo] = {x,y,z,mo.x,mo.y,mo.z}
        end
    end
    if leveltime == 590 and moving < 20 then print("32X FAIL drawn moving on "..moving.." skipped tics") end
end)
