-- MAPX1 with sound on. Sink in the Greenflower pool at (8936, 6808) and
-- check the air timer, the countdown and drowning against SRB32X p_user.c
-- P_CheckUnderwaterAndSpaceTimer (UNDERWATERTICS = 30 seconds).
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL drown "..leveltime.." "..label)
    end
end

local air,skip,numbers,drowned,seen,mark = nil,nil,{},nil,{}
local digits = {S_FIVE1,S_FOUR1,S_THREE1,S_TWO1,S_ONE1,S_ZERO1}

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t == 7 then
        P_SetOrigin(mo,8936*F,6808*F,352*F)
        mo.momx,mo.momy,mo.momz = 0,0,0
    elseif t == 10 then
        check(mo.eflags & MFE_UNDERWATER,"not underwater")
        check(underwatertics == 30*TICRATE,"30-second air supply")
        air = p.powers[pw_underwater]
        check(air > underwatertics-5 and air <= underwatertics+1,"air on entry "..air)
    elseif t == 40 then
        check(p.powers[pw_underwater] == air-30,"air counts down once per tic")
        -- Skip ahead to just before the 12-second warning.
        p.powers[pw_underwater] = 12*TICRATE+3
        skip = t
    elseif skip and not drowned then
        if p.powers[pw_underwater] == 12*TICRATE+1 then mark = t end
        for mo2 in mobjs.iterate() do
            if mo2.type == MT_DROWNNUMBERS and not seen[mo2] then
                seen[mo2] = true
                numbers[#numbers+1] = {t,mo2.state}
            end
        end
        if p.playerstate == PST_DEAD then
            drowned = t
            check(mo.state == S_PLAY_DRWN,"drowning state")
            check(mark,"no 12-second mark")
            mark = $ or 0
            -- Numbers 5..0 at 11, 9, 7, 5, 3 and 1 seconds left, then the
            -- timer runs out with one tic left (p_user.c:1722-1748).
            check(#numbers == 6,"countdown numbers "..#numbers)
            for i,n in ipairs(numbers) do
                -- SRB2 checks the timer before its decrement, the cartridge after.
                local due = mark+TICRATE+(i-1)*2*TICRATE
                check(n[1] == due or n[1] == due+1,"number "..i.." at "..n[1]-mark)
                check(n[2] == digits[i],"number "..i.." digit")
            end
            check(numbers[6] and drowned == numbers[6][1]+TICRATE-1,"drowned at "..drowned-mark)
        elseif t > skip+13*TICRATE then
            check(false,"never drowned")
            drowned = t
        end
    elseif drowned and t == drowned+1 then
        -- 32X Sonic's drowning call is the cartridge's sample.
        check(S_SoundPlaying(mo,sfx_x323b) and not S_SoundPlaying(mo,sfx_drown),"drowning sound")
        print("32X drown failures = "..failures)
    end
end)
