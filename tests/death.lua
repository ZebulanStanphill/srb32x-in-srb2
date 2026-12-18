-- Load BEFORE the pack. MAPX1 then MAPX7 in one session.
-- MAPX1: touch the real starpost at (-32, 3440), die on a Crawla with no
-- rings, respawn there, survive a ceiling that leaves rolling room, then get
-- crushed by a lower one. MAPX7: fall into a converted instant-death pit.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL death "..G_BuildMapName(gamemap).." "..leveltime.." "..label)
    end
end

local stage,walk,lives,post,crawla,roof,pit,died = 0,false
local deaths = 0
local toss

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo then return end
    local cmd = p.cmd
    cmd.forwardmove,cmd.sidemove,cmd.buttons,cmd.angleturn = 0,0,0,0
    if walk then cmd.angleturn,cmd.forwardmove = 16384,50 end
end)

-- A point inside a sector with SRB2's death pit special (cartridge special 6).
local function findPit()
    for sec in sectors.iterate do
        if sec.special & 15 != 7 or sec.ceilingheight-sec.floorheight < 256*F then continue end
        local x,y,n = 0,0,0
        for i = 0,#sec.lines-1 do
            x,y,n = x+sec.lines[i].v1.x/F,y+sec.lines[i].v1.y/F,n+1
        end
        x,y = x/n*F,y/n*F
        if R_PointInSubsector(x,y).sector == sec then return sec,x,y end
    end
end

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL then return end
    local mo,t,map = p.mo,leveltime,G_BuildMapName(gamemap)
    if toss and not toss.done then
        if p.playerstate != PST_DEAD or mo.z < toss.z then
            -- p_inter.c:496-497 tosses him at 14 units a tick and
            -- p_user.c:385-393 pulls GRAVITY/2 a tick: a 203-unit rise over
            -- 28 ticks, 33 tics. SRB2's own toss peaks near 150 after 21.
            toss.done = true
            local rise,time = (toss.top-toss.z)/F,toss.at-toss.t
            print("32X death toss "..rise.." in "..time)
            check(rise >= 195 and rise <= 220 and time >= 31 and time <= 35,
                "death toss "..rise.." units in "..time.." tics")
        elseif mo.z > toss.top then
            toss.top,toss.at = mo.z,t
        end
    end
    if p.playerstate == PST_DEAD and not died then
        died = t
        deaths = $+1
        if not toss then toss = {z=mo.z,t=t,top=mo.z,at=t} end
        -- One life per death. SRB2 removes it at once; the cartridge
        -- after two seconds (p_user.c:1651-1657). Check both after respawn.
        check(mo.health == 0,"corpse health")
    end
    if map == "MAPX1" then
        if stage == 0 and t == 7 then
            lives = p.lives
            P_SetOrigin(mo,-32*F,3300*F,352*F)
            mo.angle,walk,stage = ANGLE_90,true,1
        elseif stage == 1 then
            for star in mobjs.iterate() do
                if star.type == MT_STARPOST and star.x == -32*F and star.y == 3440*F then post = star end
            end
            if p.starpostnum then
                check(p.starpostnum == 1 and post and post.state != S_STARPOST_IDLE,"starpost activation")
                p.rings,stage = 0,2
                crawla = P_SpawnMobj(mo.x,mo.y+150*F,mo.z,MT_BLUECRAWLA)
                crawla.flags = $|MF_NOTHINK
            elseif t > 60 then
                check(false,"starpost not reached") stage = 9
            end
        elseif stage == 2 then
            if died then
                walk,stage = false,3
                -- P_DamageMobj with no rings and no shield kills (p_inter.c:715-718).
                check(not p.rings and lives-p.lives <= 1,"zero-ring hit kills")
            elseif t > 90 then check(false,"no zero-ring death") stage = 9 end
        elseif stage == 3 and p.playerstate == PST_LIVE then
            -- Respawn at the checkpoint with rings reset (p_inter.c:31-54).
            check(p.lives == lives-1,"one life lost "..p.lives)
            check(mo.x == p.starpostx*F and mo.y == p.starposty*F and abs(mo.z-352*F) < F
                and p.starpostnum == 1 and not p.rings,"respawn at starpost")
            died,stage = nil,4
            roof = mo.subsector.sector
        elseif stage == 4 and t == p.starposttime+10 then
            -- Rolling fits under a 40-unit roof; the cartridge rolls instead of
            -- crushing (P_ThingHeightClip with the 31-unit spin height).
            p.rings = 10
            roof.ceilingheight = mo.z+40*F
            check(mo.health and not died and p.pflags & PF_SPINNING and mo.height == 31*F,
                "survive a 40-unit gap")
            stage = 5
        elseif stage == 5 and t == p.starposttime+14 then
            check(mo.health and not died and mo.height == 31*F,"still rolling")
            -- Too low even for a roll: instant death regardless of rings
            -- (p_change.c:88-98 passes 10000 damage).
            roof.ceilingheight = mo.z+24*F
            check(p.playerstate == PST_DEAD,"crushed with rings")
            local spill = 0
            for ring in mobjs.iterate() do
                if ring.type == MT_FLINGRING then spill = $+1 end
            end
            check(spill == 0,"crush scattered rings")
            stage = 6
        elseif stage == 6 and p.playerstate == PST_LIVE then
            check(p.lives == lives-2 and mo.x == p.starpostx*F,"second respawn")
            print("32X death MAPX1 deaths "..deaths)
            died,stage = nil,7
        end
    elseif map == "MAPX7" then
        if stage < 10 and t == 3 then
            lives,died,stage = p.lives,nil,10
            local x,y
            pit,x,y = findPit()
            check(pit,"no death pit")
            if not pit then return end
            P_SetOrigin(mo,x,y,pit.floorheight+64*F)
            mo.momx,mo.momy,mo.momz = 0,0,0
        elseif stage == 10 then
            if died then
                check(mo.z <= pit.floorheight+F and lives-p.lives <= 1,"pit death on landing")
                stage = 11
            elseif t > 60 then check(false,"no pit death") stage = 12 end
        elseif stage == 11 and p.playerstate == PST_LIVE then
            check(p.lives == lives-1 and not p.starpostnum,"pit respawn")
            print("32X death MAPX7 deaths "..deaths)
            print("32X death failures = "..failures)
            stage = 12
        end
    end
end)
