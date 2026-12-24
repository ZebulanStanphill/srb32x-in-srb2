-- The cartridge has no shrinking or inverted gravity. In these cases
-- P_DoBubbleBreath already places a scaled bubble at the player's mouth.
local F = FRACUNIT
local fresh,failures,normal,flipped = {},0,0,0
local function check(ok,label)
    if ok then return end
    failures = $+1
    print("32X FAIL breath "..leveltime.." "..label)
end

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    local mo = p.mo
    if leveltime == 8 then
        P_SetScale(mo,F/2,true)
        mo.destscale = F/2
        P_SetOrigin(mo,8936*F,6900*F,352*F)
        mo.momx,mo.momy,mo.momz = 0,0,0
    elseif leveltime >= 210 then
        -- Hold him in the pool against reversed gravity at normal size.
        if leveltime == 210 then
            P_SetScale(mo,F,true)
            mo.destscale = F
            mo.flags2 = $|MF2_OBJECTFLIP
        end
        P_SetOrigin(mo,8936*F,6900*F,352*F)
        mo.momz = 0
    end
end)

for _,kind in ipairs({MT_SMALLBUBBLE,MT_MEDIUMBUBBLE}) do
    addHook("MobjSpawn",function(b)
        local p = consoleplayer
        local mo = p and p.mo
        if not mo or b.x != mo.x or b.y != mo.y or leveltime < 12 then return end
        local z = FixedDiv(mo.height,5*(F/4))
        if P_MobjFlip(mo) < 0 then z = mo.height-z end
        fresh[#fresh+1] = {bubble=b,offset=b.z-mo.z,expected=z}
    end,kind)
end

addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    for _,e in ipairs(fresh) do
        local b = e.bubble
        if not b.valid then continue end
        check(e.offset == e.expected,"wrong breath height "..e.offset)
        check(b.scale == p.mo.scale,"wrong scale "..b.scale)
        if P_MobjFlip(p.mo) < 0 then flipped = $+1 else normal = $+1 end
    end
    fresh = {}
    if leveltime == 415 then
        check(normal > 0 and flipped > 0,"missing breath bubbles")
        print("32X breath failures = "..failures)
    end
end)
