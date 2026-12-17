-- Run through MAPX1..MAPX7 with +wait 100 between maps. Count the placed
-- enemies and watch every live one move. The cartridge thinks at 30 Hz,
-- so SRB2 runs six of every seven tics: leveltime*30/TICRATE gives the
-- cartridge tick. No game position or frame may change on a skipped tic.
-- smooth.lua draws each mover where its cartridge path was one SRB2 tic
-- earlier, so the drawn position moves on every tic: 35-q 35ths of the
-- step back from the game position, q = 30*(t-1)%35 for the tic t that
-- the thinkers saw, and exactly at it on a skipped tic.
local F = FRACUNIT
local expected = {
    MAPX1 = {[100]=66,[101]=1,[102]=2},
    MAPX2 = {[100]=58,[101]=21,[102]=13},
    MAPX3 = {[200]=1},
    MAPX4 = {[101]=1,[103]=21,[104]=3,[122]=34},
    MAPX5 = {[103]=16,[104]=11,[108]=4,[110]=1,[122]=32},
    MAPX6 = {[201]=1},
    MAPX7 = {[117]=36,[118]=4,[119]=18,[1107]=8}
}
-- Actors that must move on some cartridge ticks during the first 90 tics:
-- the fish jump on their own and Egg Slimer circles from the start.
local movers = {MAPX1={[102]=true}, MAPX2={[102]=true}, MAPX6={[201]=true}}
local art = {
    [100]=SPR_XOSS, [101]=SPR_XPOS, [102]=SPR_XISH, [103]=SPR_XUZZ,
    [104]=SPR_XBUZ, [108]=SPR_XETN, [110]=SPR_XRET, [117]=SPR_XRCH,
    [118]=SPR_XBFS, [119]=SPR_XPSH, [122]=SPR_XSHL,
    [200]=SPR_XGGM, [201]=SPR_XGGN
}
-- p_enemy.c A_Boss2Chase turns the axis by ANG45/15 per tick around the
-- MT_AXIS at (0,-448), 256 units out: a chord of 2*256*sin(1.5 degrees).
-- The fine sine table quantizes each step to 68 or 69 of its 8192 angles.
local CHORD = 2*256*sin(ANGLE_45/30)
local function check(ok, what)
    if not ok then print("32X FAIL "..G_BuildMapName(gamemap).." "..leveltime.." "..what) end
end
local function cart(t) return t*30/TICRATE end
-- The game position, which smooth.lua keeps in x32shown while it draws
-- the actor elsewhere.
local function game(mo)
    local g = mo.x32shown
    if g then return g[1],g[2],g[3] end
    return mo.x,mo.y,mo.z
end
local last, moved, drawn
addHook("MapLoad",function() last,moved,drawn = {},{},{} end)
addHook("PostThinkFrame",function()
    local name = G_BuildMapName(gamemap)
    if not expected[name] or not last or leveltime < 2 then return end
    -- The thinkers that just ran saw leveltime-1.
    local ran = cart(leveltime-1) != cart(leveltime-2)
    local census = leveltime == 8 or leveltime == 90
    local counts, total = {},0
    for mo in mobjs.iterate() do
        local id = mo.info.doomednum
        if census and (mo.type == MT_SMALLGRABCHAIN or mo.type == MT_BIGGRABCHAIN) then
            counts[1107] = ($ or 0)+1
        end
        if not art[id] then continue end
        if census then
            counts[id] = ($ or 0)+1
            total = $+1
            check(mo.sprite == art[id], "sprite "..id)
            if id == 119 then
                check(mo.tracer and mo.tracer.sprite == SPR_XSHI, "guard shield")
            elseif id == 201 then
                local r = R_PointToDist2(mo.x,mo.y,0,-448*F)
                check(abs(r-256*F) < F, "Egg Slimer orbit")
            end
        end
        if mo.health <= 0 then last[mo],drawn[mo] = nil,nil continue end
        local gx,gy,gz = game(mo)
        local now = {x=gx, y=gy, z=gz, frame=mo.frame & FF_FRAMEMASK,
            angle=mo.angle}
        local old = last[mo]
        if old then
            local same = now.x == old.x and now.y == old.y and now.z == old.z
                and now.frame == old.frame and now.angle == old.angle
            local dx,dy,dz = gx-old.x,gy-old.y,gz-old.z
            if not ran then
                check(same, "changed on a skipped tic "..id)
                check(mo.x == gx and mo.y == gy and mo.z == gz, "drawn off its cartridge position "..id)
            else
                if not same then moved[id] = true end
                -- A jump of more than 256 units is a teleport, drawn as is.
                local back = TICRATE-30*(leveltime-2)%TICRATE
                if max(abs(dx),abs(dy),abs(dz)) > 256*F then back = 0 end
                check(mo.x == gx-dx*back/TICRATE and mo.y == gy-dy*back/TICRATE
                    and (mo.z == gz-dz*back/TICRATE or mo.z == mo.floorz),
                    "drawn off the line between its cartridge positions "..id)
            end
            if id == 201 and ran and leveltime > 5 and mo.health > 3
            and mo.state == S_EGGMOBILE2_STND then
                local chord = R_PointToDist2(old.x,old.y,now.x,now.y)
                check(abs(chord-CHORD) < F/4, "Egg Slimer orbit step "..chord)
            end
        end
        -- Egg Slimer must be drawn 30/35 of an orbit step further along on
        -- every tic, the skipped one included, except as it turns around.
        local seen = drawn[mo]
        if id == 201 and seen and leveltime > 8 and mo.health > 3
        and mo.state == S_EGGMOBILE2_STND and seen.state == S_EGGMOBILE2_STND then
            local turned = mo.x32.direction != seen.direction or seen.turned
            local step = R_PointToDist2(seen.x,seen.y,mo.x,mo.y)
            check(turned or abs(step-CHORD*30/TICRATE) < F/2, "Egg Slimer drawn step "..step)
        end
        drawn[mo] = {x=mo.x, y=mo.y, state=mo.state, direction=mo.x32 and mo.x32.direction,
            turned=seen and mo.x32 and seen.direction != mo.x32.direction}
        last[mo] = now
    end
    if not census then return end
    for id,n in pairs(expected[name]) do check(counts[id] == n,"placement count "..id) end
    if leveltime == 90 then
        for id in pairs(movers[name] or {}) do check(moved[id], "never moved "..id) end
    end
    print("32X census "..name.." "..leveltime.." "..total)
end)
