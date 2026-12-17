-- Run X1 then X2. The test starts each jump on real level geometry.
local F = FRACUNIT
local hits, failed
addHook("MapLoad",function() hits,failed = 0,0 end)
local function check(ok,what)
    if not ok then
        failed = $+1
        print("32X FAIL "..what)
    end
end

-- Jumping out of the cave pool spills no bubbles: P_MobjCheckWater
-- spawns them only going in (p_mobj.c:863-938). Only breath bubbles, at
-- his feet's X and Y, come from him (p_user.c:1547-1556).
local fresh = {}
for _,kind in ipairs({MT_SMALLBUBBLE,MT_MEDIUMBUBBLE}) do
    addHook("MobjSpawn",function(b) fresh[#fresh+1] = b end,kind)
end
addHook("PreThinkFrame",function()
    local mo = consoleplayer and consoleplayer.mo
    if mo and gamemap == spstage_start+1 and leveltime > 20 and leveltime <= 62 then
        for _,b in ipairs(fresh) do
            if b.valid and R_PointToDist2(b.x,b.y,mo.x,mo.y) < 64*F
            and (b.x != mo.x or b.y != mo.y) then
                check(false,"bubble leaving the cave pool at "..(b.x-mo.x).." "..(b.y-mo.y))
            end
        end
    end
    fresh = {}
end)

addHook("PreThinkFrame",function()
    if not consoleplayer or gamemap != spstage_start+1 then return end
    local cmd = consoleplayer.cmd
    -- Keep pushing sideways through the three-spring relay.
    if leveltime >= 87 then cmd.angleturn,cmd.forwardmove = 0,50 end
    if leveltime >= 20 and leveltime < 61 then
        cmd.buttons,cmd.angleturn,cmd.forwardmove = BT_JUMP,16384,50
    end
end)

addHook("ThinkFrame",function()
    local mo = consoleplayer and consoleplayer.mo
    if not mo or not mo.valid then return end
    local t = leveltime
    if gamemap == spstage_start then
        if t == 7 then
            P_SetOrigin(mo,2752*F,6496*F,384*F)
            mo.player.pflags = $|PF_SPINNING
            mo.state,mo.momy = S_PLAY_ROLL,-22*F
        elseif t == 14 then
            check(lines[562].backsector.floorheight == 384*F and mo.y < 6464*F,"GFZ1 wall")
            local expected = {[300]=SPR_XING,[312]=SPR_XOKE,[501]=SPR_XIGN,
                [502]=SPR_XTPT,[800]=SPR_XWR1,[801]=SPR_XWR2,[802]=SPR_XWR3,
                [804]=SPR_XUS1,[805]=SPR_XUS2,[550]=SPR_XPRY,[555]=SPR_XYSR}
            for mt in mapthings.iterate do
                if not expected[mt.type] then continue end
                check(mt.mobj and mt.mobj.sprite == expected[mt.type],"sprite "..mt.type)
                expected[mt.type] = nil
            end
            for id in pairs(expected) do check(false,"missing "..id) end
            print("32X GFZ1 failures = "..failed)
        end
        return
    end
    if gamemap != spstage_start+1 then return end
    if t == 10 then
        P_SetOrigin(mo,-1216*F,220*F,392*F)
    elseif t == 19 then
        check(mo.eflags & MFE_UNDERWATER and mo.watertop == 448*F,"cave pool")
    elseif t == 59 then
        check(mo.z == 543*F and mo.y > 400*F and P_IsObjectOnGround(mo),"token ledge")
    elseif t == 70 then
        P_SetOrigin(mo,-2900*F,-9600*F,928*F)
        mo.momx,mo.momy,mo.momz = 0,0,0
    elseif t == 77 then
        check(mo.eflags & MFE_UNDERWATER and mo.watertop == 1024*F,"lake floor")
        local found = false
        for pool in mo.subsector.sector.ffloors() do
            if pool.fofflags & FOF_SWIMMABLE then
                found = true
                check(pool.alpha == 255 and not (pool.fofflags & FOF_TRANSLUCENT),"opaque lake")
            end
        end
        check(found,"lake volume")
    elseif t == 84 then
        check(camera.z+camera.height/2 < mo.watertop,"submerged chase camera")
    elseif t == 85 then
        P_SetOrigin(mo,2464*F,2720*F,1410*F)
        mo.momz = -4*F
    elseif t > 85 and mo.eflags & MFE_SPRUNG then
        hits = $+1
        local points = {{2464,2720},{2464,3264},{2848,2848}}
        check(points[hits] and mo.x/F == points[hits][1] and mo.y/F == points[hits][2],
            "spring order "..hits)
    elseif t == 180 then
        check(hits == 3,"three diagonal launches")
        print("32X GFZ2 failures = "..failed)
    end
end)
