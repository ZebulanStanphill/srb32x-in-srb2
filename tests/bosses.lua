-- Run MAPX3 then MAPX6, with +wait 535 on each.
local beams, firing, goop, pogo, pop
addHook("MapLoad",function()
    beams, firing, goop, pogo, pop = 0,false,0,false,false
end)
addHook("MobjSpawn",function() goop = $+1 end,MT_GOOP)
addHook("ThinkFrame",function()
    if not consoleplayer or not consoleplayer.mo then return end
    if leveltime == 4 then consoleplayer.powers[pw_invulnerability] = 500 end
    for mo in mobjs.iterate() do
        if leveltime == 355 and mo.type == MT_EGGMOBILE then
            P_KillMobj(mo,consoleplayer.mo,consoleplayer.mo)
        elseif mo.type == MT_EGGMOBILE then
            if leveltime == 8 then
                P_SetOrigin(consoleplayer.mo,mo.x-160*FRACUNIT,mo.y,mo.floorz)
                mo.health = 3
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
