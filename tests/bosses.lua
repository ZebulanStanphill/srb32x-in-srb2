-- Run MAPX3 then MAPX6, with +wait 535 on each.
local beams, firing, goop, pogo, pop
local boss, frames, jets, pain, fire
local spark
addHook("MobjThinker",function(mo)
    if mo.sprite == SPR_XFRT then spark = true end
end,MT_THOK)
addHook("MapLoad",function()
    spark = false
    boss,frames,jets,pain,fire = nil,{},{},0,nil
    beams, firing, goop, pogo, pop = 0,false,0,false,false
end)
addHook("MobjSpawn",function() goop = $+1 end,MT_GOOP)
addHook("MobjSpawn",function(mo)
    if not fire then fire = mo end
end,MT_EGGMOBILE_FIRE)
addHook("ThinkFrame",function()
    if not consoleplayer or not consoleplayer.mo then return end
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
    if leveltime > 495 and S_SoundPlaying(consoleplayer.mo,sfx_pop) then pop = true end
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
