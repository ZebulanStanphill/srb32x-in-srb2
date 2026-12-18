-- MAPX1 with sound on. Drop into the Greenflower pool at (8936, 6808) and
-- check the air timer, the countdown and drowning against SRB32X p_user.c
-- P_CheckUnderwaterAndSpaceTimer (UNDERWATERTICS = 30 seconds), and the
-- bubbles of the dive and of his breath.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL drown "..leveltime.." "..label)
    end
end

local air,skip,numbers,drowned,seen,mark,sunk = nil,nil,{},nil,{}
local digits = {S_FIVE1,S_FOUR1,S_THREE1,S_TWO1,S_ONE1,S_ZERO1}
local entered,fresh,splash,breaths,ticks = nil,{},nil,0,0

addHook("MapLoad",function() fresh = {} end)
for _,kind in ipairs({MT_SMALLBUBBLE,MT_MEDIUMBUBBLE}) do
    addHook("MobjSpawn",function(b) fresh[#fresh+1] = b end,kind)
end

-- Sort the bubbles of the last tic, before anything moves. P_MobjCheckWater
-- (p_mobj.c:863-938) spills D_abs(momz>>16) of them, at most 8, only when
-- he goes under falling: one in eight medium (P_Random() < 32), each
-- prandom<<13 to either side in X and Y and prandom<<14 above his feet,
-- sinking at momz>>4. Coming out spills none. Each 30 Hz tick under water
-- P_MovePlayer (p_user.c:1547-1556) breathes a small bubble 1 in 16, else a
-- medium one 1 in 96, at FixedDiv(48, 5/4) above his feet while he stands
-- or falls (p_user.c:1482-1487). The pool's own spawner is far away.
local BREATH = FixedDiv(48*F,5*(F/4))
addHook("PreThinkFrame",function()
    local p = consoleplayer
    local mo = p and p.mo
    if not mo or gamemap != spstage_start then return end
    local t = leveltime-1
    local ran = t*30/TICRATE != (t-1)*30/TICRATE
    local breathed = 0
    for _,b in ipairs(fresh) do
        if not b.valid then continue end
        local dx,dy,dz = b.x-mo.x,b.y-mo.y,b.z-mo.z
        if abs(dx) > 64*F or abs(dy) > 64*F or p.playerstate != PST_LIVE then continue end
        if not dx and not dy and dz == BREATH then
            breathed = $+1
            check(ran,"breath bubble on a skipped tic")
        elseif entered == t then
            splash = $ or {}
            splash[#splash+1] = b
            check(abs(dx) <= 255*F/8 and dx % (F/8) == 0 and abs(dy) <= 255*F/8 and dy % (F/8) == 0
                and dz >= 0 and dz <= 255*F/4 and dz % (F/4) == 0,
                "dive bubble offset "..dx.." "..dy.." "..dz)
            check(b.momz == splash[1].momz and b.momz <= -F/2,"dive bubble sinking "..b.momz)
        else
            check(false,"stray bubble "..b.type.." at "..dx.." "..dy.." "..dz)
        end
    end
    fresh = {}
    check(breathed <= 1,breathed.." breath bubbles in one tick")
    breaths = $+breathed
    if entered and t > entered and mo.eflags & MFE_UNDERWATER and p.playerstate == PST_LIVE and ran then
        ticks = $+1
    end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t == 7 then
        -- 160 units above the water: falling 12 units a tick when he goes in.
        P_SetOrigin(mo,8936*F,6808*F,(568+160)*F)
        mo.momx,mo.momy,mo.momz = 0,0,0
        return
    end
    if not entered then
        if not (mo.eflags & MFE_UNDERWATER) then
            check(t < 60,"never reached the water")
            return
        end
        entered = t
    end
    if t == entered+2 then
        check(splash and #splash == 8,"dive bubbles "..(splash and #splash or 0)..", expected 8")
    end
    t = $-entered+10
    if t == 10 then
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
            drowned,sunk = t,mo.z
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
        -- About 7 in 100 ticks breathe. Allow a wide margin.
        check(breaths*100 >= ticks*3 and breaths*100 <= ticks*12,
            breaths.." breath bubbles in "..ticks.." ticks")
    elseif drowned and t == drowned+36 then
        -- p_inter.c:498-499 floats him up at 1/8 a tick, then p_user.c:389-390
        -- pulls GRAVITY/2/3 a tick: 69 units down after 30 ticks. SRB2 sinks
        -- him at 1/2 a tic from rest (p_mobj.c:8222-8223), 315 units.
        local drop = (sunk-mo.z)/F
        check(drop >= 60 and drop <= 80,"sank "..drop.." units in 35 tics")
        print("32X drown failures = "..failures)
    end
end)
