-- Load after the packs on the first campaign map, or with the character
-- pack alone on SRB2's Greenflower 1. Kill 16 Crawlas in one tic from
-- the air. The cartridge's P_KillMobj (p_inter.c:520-546) pays 100, 200,
-- 500, then 1000 for every later enemy of a chain: 13800 points. SRB2
-- (p_inter.c:2609-2624) pays 10000 from the fifteenth: 31800 points.
-- Only 32X Sonic takes the cartridge's cap.
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL chaincap "..leveltime.." "..label)
    end
end
local done
addHook("MapLoad",function() done = nil end)
addHook("ThinkFrame",function()
    local p = consoleplayer
    if done or not p or not p.mo or gamemap != spstage_start or leveltime < 10 then return end
    done = true
    local mo = p.mo
    local cart = mo.skin == "sonic32x"
    P_SetOrigin(mo,mo.x,mo.y,mo.z+256*FRACUNIT)
    p.scoreadd = 0
    local before = p.score
    for i = 1,16 do
        local foe = P_SpawnMobj(mo.x+(i*64+128)*FRACUNIT,mo.y,mo.floorz,MT_BLUECRAWLA)
        P_KillMobj(foe,mo,mo)
    end
    local paid = p.score-before
    check(paid == (cart and 13800 or 31800),"chain of 16 paid "..paid)
    print("32X chaincap "..mo.skin.." paid "..paid.." failures = "..failures)
end)
