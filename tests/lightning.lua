-- Run MAPX7 with +wait 1400. Stand still and watch for strikes. p_tick.c
-- P_Weather brightens the sky for three ticks per strike: distant steps 9,
-- 19, 9 with the Genesis planes shadowed, close steps 15, 31, 15 without
-- shadow. The fourth tick restores the sky. Close strikes light the sky
-- sectors fully, distant ones halfway (P_SpawnLightningStrike), and
-- T_LightningFade then takes 6 per tick, starting with the strike's tick.
-- The steps use cartridge light levels, and every sky sector shows the
-- SRB2 level for its colormap row (x32light).
local F = FRACUNIT
local failed, sky, base, stepped, prev, normal = 0
local strikes, watch = {close=0, distant=0}
local seen = {close={}, distant={}}
local function fail(msg) failed = $+1 print("32X FAIL "..msg) end

addHook("MapChange",function() sky = nil end)
addHook("MapLoad",function()
    sky, watch, prev = nil, nil, nil
    if not mapheaderinfo[gamemap].x32lightning then return end
    for sec in sectors.iterate do
        if sec.ceilingpic == "F_SKY1" then
            -- BLUA treats a cartridge light of 0 as false.
            if x32stormlight(sec) == nil then fail("sky sector "..#sec.." has no storm light") end
            if not sky then sky, base = sec, x32stormlight(sec) end
        end
    end
    if sky and sky.lightlevel != x32light(base) then
        fail("sky light "..sky.lightlevel.." for cartridge "..base)
    end
end)
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if p then p.cmd.forwardmove, p.cmd.sidemove, p.cmd.buttons = 0,0,0 end
end)
-- Load after the pack: world.lua's strike runs first in ThinkFrame.
addHook("ThinkFrame",function()
    stepped = leveltime*30/TICRATE != (leveltime-1)*30/TICRATE
end)
addHook("PostThinkFrame",function()
    if sky and sky.lightlevel != x32light(x32stormlight(sky)) then
        fail("sky light "..sky.lightlevel.." for cartridge "..x32stormlight(sky))
    end
    if not sky or leveltime < 140 then
        prev = sky and x32stormlight(sky)
        -- Know the normal sky for a strike on the first watched tic.
        if sky and prev == base then normal = levelskynum end
        return
    end
    local light = x32stormlight(sky)
    if stepped then
        if light != max(base,prev-6) then
            -- A new strike, possibly during an earlier one.
            local kind = light == 249 and "close" or "distant"
            if kind == "distant" and light != max(base,((255+prev)>>1)-6) then
                fail("distant light "..light.." after "..prev)
            end
            watch = watch and {kind=kind, normal=watch.normal, ids={}} or {kind=kind, normal=nil, ids={}}
        end
        if watch then
            table.insert(watch.ids, levelskynum)
            if #watch.ids == 4 then
                local a,b,c,d = unpack(watch.ids)
                local n = watch.normal
                if a == n or b == a or c != a or d != n then
                    fail(string.format("%s flash %d %d %d %d, normal %d",watch.kind,a,b,c,d,n or -1))
                end
                local key = a..","..b
                seen[watch.kind][key] = true
                strikes[watch.kind] = $+1
                watch = nil
            end
        end
    end
    if not watch then normal = levelskynum end
    if watch and watch.normal == nil then watch.normal = normal end
    prev = light
    if leveltime == 1390 then
        local count = 0
        for kind,keys in pairs(seen) do
            for key in pairs(keys) do
                count = $+1
                if seen[kind == "close" and "distant" or "close"][key] then fail("shared flash "..key) end
            end
        end
        if count > 2 then fail("flash sets vary with a still camera") end
        if strikes.close+strikes.distant == 0 then fail("no strikes") end
        print(string.format("32X lightning close %d distant %d failures = %d",
            strikes.close, strikes.distant, failed))
    end
end)
