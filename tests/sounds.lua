-- Run once with +skin sonic and once with +skin sonic32x, with sound on.
-- He sinks into the Greenflower pool on MAPX1, or into the first deep water
-- elsewhere (SRB2's own Greenflower 1 in the -vanilla case), so SRB2's own
-- air countdown plays the warning and the countdown number.
local F = FRACUNIT
local slots = {{SKSJUMP,sfx_jump},{SKSSPIN,sfx_spin},{SKSSPNDSH,sfx_spndsh},
               {SKSSKID,sfx_skid},{SKSGASP,sfx_gasp},{SKSTHOK,sfx_thok},{SKSZOOM,sfx_zoom}}
-- The level pack is absent in the -vanilla run on MAP01.
local level = rawget(_G,"x32level")
local second
local failed = 0
local function check(ok,label)
    if not ok then
        failed = $+1
        print("32X FAIL "..label)
    end
end
local function water()
    if G_BuildMapName(gamemap) == "MAPX1" then return 8936*F,6808*F,352*F end
    -- Step 24 units in from the middle of one of the water sector's lines.
    for sec in sectors.iterate do
        for rover in sec.ffloors() do
            if rover.flags & FOF_EXISTS and rover.flags & FOF_SWIMMABLE and rover.bottomheight <= sec.floorheight
            and rover.topheight-sec.floorheight >= 128*F and sec.ceilingheight-sec.floorheight >= 128*F then
                for i = 0,#sec.lines-1 do
                    local line = sec.lines[i]
                    local length = R_PointToDist2(0,0,line.dx,line.dy)
                    local nx,ny = FixedDiv(line.dy,length)*24,-FixedDiv(line.dx,length)*24
                    for side = -1,1,2 do
                        local x,y = (line.v1.x+line.v2.x)/2+side*nx,(line.v1.y+line.v2.y)/2+side*ny
                        if R_PointInSubsector(x,y).sector == sec then return x,y,sec.floorheight end
                    end
                end
            end
        end
    end
end
addHook("ThinkFrame",function()
    local p = consoleplayer
    local mo = p and p.mo
    if not mo then return end
    local t, custom = leveltime, mo.skin == "sonic32x"
    if t == 6 then
        for _,pair in ipairs(slots) do
            local index,base = pair[1],pair[2]
            if skins["sonic"].soundsid[index] != base or skins["sonic32x"].soundsid[index] == base then
                check(false,"character sound slot "..index)
            end
        end
        -- On a 32X map, SRB2's ring sound started by number from an object
        -- plays the cartridge's private copy by the end of the tic, and
        -- objects name the copies (separate.lua).
        S_StartSound(mo,sfx_itemup)
        if level then
            -- The replacement pass may stop only after it has handled
            -- every origin, including two playing the same effect.
            second = P_SpawnMobj(mo.x,mo.y,mo.z,MT_THOK)
            S_StartSound(mo,sfx_pop)
            S_StartSound(second,sfx_pop)
            S_StartSound(second,sfx_bkpoof)
            S_StartSound(second,sfx_chchng)
            S_StartSound(second,sfx_shldls)
            S_StartSound(second,sfx_s3k43)
            S_StartSound(second,sfx_wdjump)
            S_StartSound(second,sfx_ngskid)
        end
        check(not (level and (mobjinfo[MT_YELLOWSPRING].painsound != sfx_x32b1
            or mobjinfo[MT_RING].deathsound != sfx_x3233 or mobjinfo[MT_EXTRALARGEBUBBLE].deathsound != sfx_gasp)),
            "object sounds on a 32X map")
    elseif t == 7 then
        check(not (level and (not S_SoundPlaying(mo,sfx_x3233) or S_SoundPlaying(mo,sfx_itemup))),
            "ring sound routing")
        if level then
            check(second.valid and S_SoundPlaying(mo,sfx_x323d) and S_SoundPlaying(second,sfx_x323d)
                and not S_SoundPlaying(mo,sfx_pop) and not S_SoundPlaying(second,sfx_pop),
                "simultaneous sound routing")
            for _,pair in ipairs({{sfx_bkpoof,sfx_x324e,"armageddon"},
                                  {sfx_chchng,sfx_x32b0,"chchng"},
                                  {sfx_shldls,sfx_x32shl,"shield loss"},
                                  {sfx_s3k43,sfx_x32elm,"elemental stomp"},
                                  {sfx_wdjump,sfx_x32wnd,"whirlwind jump"},
                                  {sfx_ngskid,sfx_x32frc,"force stop"}}) do
                check(S_SoundPlaying(second,pair[2]) and not S_SoundPlaying(second,pair[1]),
                      pair[3].." routing")
            end
        end
        local x,y,z = water()
        P_SetOrigin(mo,x,y,z)
    elseif t == 9 then
        if level then
            check(S_SoundPlaying(mo,sfx_x326c) and not S_SoundPlaying(mo,sfx_splish),
                  "water entry splash routing")
        else
            check(S_SoundPlaying(mo,sfx_splish),"vanilla water entry splash")
        end
    elseif t == 12 then
        check(mo.eflags & MFE_UNDERWATER,"not underwater")
        -- SRB2 rings the air warning when it checks 25*TICRATE+1, on tic 15.
        p.powers[pw_underwater] = 25*TICRATE+3
    elseif t == 15 then
        -- The cartridge's sfx_s3k_a9 for 32X Sonic everywhere and for other
        -- characters on converted maps; SRB2's sfx_wtrdng for others elsewhere.
        check(p.powers[pw_underwater] == 25*TICRATE,"air after the warning "..p.powers[pw_underwater])
        if custom then
            check(S_IdPlaying(sfx_x32air) and not S_IdPlaying(sfx_wtrdng),"air warning")
        elseif level then
            check(S_IdPlaying(sfx_x32a9) and not S_IdPlaying(sfx_wtrdng),"campaign air warning")
        else
            check(S_IdPlaying(sfx_wtrdng) and not S_IdPlaying(sfx_x32air),"vanilla air warning")
        end
        -- The first countdown number comes when SRB2 checks 11*TICRATE+1, on tic 18.
        p.powers[pw_underwater] = 11*TICRATE+3
    elseif t == 19 then
        -- SRB2 plays sfx_dwnind from him. player.lua redirects it for 32X Sonic
        -- everywhere, and separate.lua redirects it for others on 32X maps.
        if custom then
            check(S_SoundPlaying(mo,sfx_x32dwn) and not S_SoundPlaying(mo,sfx_dwnind),"countdown routing")
        elseif level then
            check(S_SoundPlaying(mo,sfx_x32cnt) and not S_SoundPlaying(mo,sfx_dwnind),"campaign countdown routing")
        else
            check(S_SoundPlaying(mo,sfx_dwnind) and not S_SoundPlaying(mo,sfx_x32dwn),"vanilla countdown routing")
        end
        print("32X sounds checked "..mo.skin.." failures = "..failed)
    end
end)
