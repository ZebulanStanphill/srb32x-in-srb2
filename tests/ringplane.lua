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
