-- Load after the pack on MAPX1. P_CanPickupItem (p_inter.c:56-62) refuses
-- rings (p_inter.c:205) and the other pickups (417) while pw_flashing is
-- above (FLASHINGTICS/4)*3 = 66 of its 90 cartridge ticks. A hit sets 90,
-- which holds through the pain hop (p_user.c:1832-1833). It drops to 89
-- in the tick the pain state ends (p_mobj.c:200-204), then loses one per
-- tick. SRB2's 105-tic flash (refused above 78) can end the lockout a tic
-- sooner.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL pickups "..leveltime.." "..label)
    end
end
local hit,calm,got,done,refused
addHook("MapLoad",function() hit,calm,got,done,refused = nil,nil,nil,nil,0 end)
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start or done then return end
    local mo,t = p.mo,leveltime
    -- Pick the hit tic so that 26 tics after the hop hold only 22
    -- cartridge ticks: the cartridge then refuses a 27th tic.
    if not hit and t > 20 and t*6%7 == 1 and P_IsObjectOnGround(mo) then
        P_SwitchShield(p,SH_PITY)
        p.rings = 0
        P_DamageMobj(mo,nil,nil,1)
        check(P_PlayerInPain(p),"no pain")
        hit = t
        return
    end
    if not hit then return end
    if not calm then
        if P_PlayerInPain(p) then return end
        calm = t
    end
    local flash = 89-(t*30/TICRATE-calm*30/TICRATE)
    local ring = P_SpawnMobj(mo.x,mo.y,mo.z,MT_RING)
    local before = p.rings
    P_TouchSpecialThing(ring,mo,false)
    local taken = p.rings > before
    if ring.valid and not taken then P_RemoveMobj(ring) end
    check(taken == (flash <= 66),"ring "..(taken and "taken" or "refused").." at cartridge flash "..flash)
    if not taken then refused = $+1 end
    if taken then
        got = (got or 0)+1
        if got == 3 then
            check(refused >= 26,"lockout "..refused.." tics")
            print("32X pickups lockout "..refused.." tics failures = "..failures)
            done = true
        end
    end
end)
