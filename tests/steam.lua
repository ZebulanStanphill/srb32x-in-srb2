-- Stand on the middle steam vent in Techno Hill Act 1 without a replay.
local F = FRACUNIT
local peak, launch, first, bursts, start = 0,nil,0,0,nil
local failures = 0
local stock, small, twod

local function check(ok, label)
    if not ok then
        print("32X FAIL "..label)
        failures = $+1
    end
end

addHook("ThinkFrame",function()
    if gamestate != GS_LEVEL or G_BuildMapName(gamemap) != "MAPX4" then return end
    local mo,t = consoleplayer.mo,leveltime
    if t == 3 then
        P_SetOrigin(mo,160*F,5184*F,576*F)
    elseif t > 3 and t <= 110 then
        if not launch and mo.momz > 0 then
            launch = t
            check(mo.z == 576*F+20*F*30/TICRATE,"first steam launch step")
        end
        peak = max(peak,mo.z)
        for jet in mobjs.iterate() do
            if jet.type != MT_STEAM or jet.x != 160*F or jet.y != 5184*F then continue end
            local tick = t*30/TICRATE
            if jet.frame == 0 and not (jet.flags2 & MF2_DONTDRAW) and tick-first > 2 then
                if bursts then check(tick-first == 29,"steam period") end
                bursts,first = bursts+1,tick
                start = $ or tick
            end
            -- Cartridge S_STEAM1-S_STEAM8: seven two-tic frames, then 15 hidden tics.
            if start then
                local phase = (tick-start)%29
                if phase < 14 then
                    check(jet.frame == phase/2 and not (jet.flags2 & MF2_DONTDRAW),
                        "steam frame "..jet.frame.." at phase "..phase)
                else
                    check(jet.flags2 & MF2_DONTDRAW,"visible steam at phase "..phase)
                end
            end
        end
        if t == 110 then
            check(launch and launch >= 26 and launch <= 28,"steam startup")
            check(bursts == 3,"steam burst count")
            -- 40 ascending steps of 20, 19.5, ... 0.5 map units.
            check(peak == (576+410)*F,"steam apex")
        end
    end
    -- Compare three more bursts on the same vent, while SRB2 handles
    -- movement. Keep the first launch step separate from gravity.
    if t == 110 or t == 145 or t == 180 then
        local p = consoleplayer
        P_ResetPlayer(p)
        if t == 110 then R_SetPlayerSkin(p,"sonic") end
        if t == 145 then R_SetPlayerSkin(p,"sonic32x") end
        mo.destscale = t == 180 and F or F/2
        P_SetScale(mo,mo.destscale,true)
        if t == 180 then mo.flags2 = $|MF2_TWOD end
        P_SetOrigin(mo,160*F,5184*F,576*F)
        mo.momx,mo.momy,mo.momz = 0,0,0
    elseif t > 110 and mo.momz > 0 then
        local step = mo.z-576*F
        if t < 145 then stock = $ or step
        elseif t < 180 then small = $ or step
        else twod = $ or step end
    end
    if t == 210 then
        check(stock == FixedMul(mobjinfo[MT_STEAM].mass,FixedSqrt(F/2)), "stock steam "..tostring(stock))
        check(small == stock, "half-size steam "..tostring(small))
        check(twod == mobjinfo[MT_STEAM].mass, "2D steam "..tostring(twod))
        print("32X steam failures = "..failures)
    end
end)
