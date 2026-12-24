-- A 2D section sets MF2_TWOD on the player alone. The rings still spawn
-- as regular 3D objects, even though the player cannot follow them in Y.
local rings,plane = {}
addHook("MobjSpawn",function(ring)
    rings[#rings+1] = ring
end,MT_FLINGRING)

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    if leveltime == 8 then
        plane = p.mo.y
        p.mo.flags2 = $|MF2_TWOD
        p.rings = 8
        P_DamageMobj(p.mo,nil,nil,1)
    elseif leveltime == 18 then
        local missing = 8
        for _,ring in ipairs(rings) do
            if ring.valid and ring.target == p.mo and ring.y == plane and not ring.momy then
                missing = $-1
            end
        end
        print("32X ringplane failures = "..missing)
    end
end)

-- A ring can be picked up even during the hidden half of its blink.
-- The same object now draws the sparkle, which must be visible.
local collected
addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    if leveltime == 70 then
        for _,ring in ipairs(rings) do
            if ring.valid and ring.health then ring.fuse = 3*TICRATE-1 end
        end
    elseif leveltime > 70 and not collected then
        for _,ring in ipairs(rings) do
            if not ring.valid or not ring.health or not (ring.flags2 & MF2_DONTDRAW) then continue end
            local before = p.rings
            P_TouchSpecialThing(ring,p.mo,false)
            if p.rings > before then collected = ring end
            break
        end
    end
    if leveltime == 76 then
        local visible = collected and collected.valid and not collected.health
            and not (collected.flags2 & MF2_DONTDRAW)
        print("32X ring sparkle failures = "..(visible and "0" or "1"))
    end
end)
