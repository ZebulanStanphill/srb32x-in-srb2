-- Type 60 takes its endpoints from neighbors of a separate control
-- sector. The cartridge can move the floor without moving the ceiling.
local F = FRACUNIT
local lifts = {}
addHook("MapLoad",function()
    lifts = {}
    for _,spec in ipairs(platforms[G_BuildMapName(gamemap)] or {}) do
        local id,low,high,speed,delay,up = unpack(spec)
        local sec = sectors[id]
        lifts[#lifts+1] = {sector=sec, low=low*F, high=high*F, speed=speed*F/8,
            delay=delay, up=up, start=sec.floorheight}
    end
end)
-- Clients joining from a net save skip MapLoad.
addHook("NetVars",function(net) lifts = net(lifts) end)

addHook("ThinkFrame",function()
    if leveltime*30/TICRATE == (leveltime-1)*30/TICRATE then return end
    for _,lift in ipairs(lifts) do
        if lift.delay then lift.delay = $-1 continue end
        local sec = lift.sector
        local here = sec.floorheight
        local dest = lift.up and lift.high or lift.low
        local left = abs(dest-here)
        local edge = min(abs(here-lift.start),left)
        local speed = FixedMul(lift.speed,min(F,edge/25+F/4))
        local height = here + (lift.up and 1 or -1)*min(left,speed)
        sec.floorheight = height
        if left < speed then
            lift.start, lift.up = dest,not lift.up
        end
    end
end)
