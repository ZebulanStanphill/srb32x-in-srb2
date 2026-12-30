-- Step into each real exit sector. Signposts can stand outside the
-- trigger area, and P_SetupSignExit can run after the sign's thinker.
-- The sign rises on cartridge ticks. smooth.lua draws it where its arc was
-- one SRB2 tic earlier, so it is drawn rising or falling on every tic.
local exits = {
    MAPX1={11392,1056,1376}, MAPX2={-8448,-9216,2800},
    MAPX4={21200,-8576,2240}, MAPX5={-320,-8768,1792}, MAPX7={7168,15400,5392}
}
local frames = {1,2,1|FF_HORIZONTALFLIP,3,1,2,1|FF_HORIZONTALFLIP}
local map,sign,start,highest,last,drawn,spawn
-- Exercise a skin script that replaces the sign state on its first tic.
freeslot("S_TESTSIGN")
states[S_TESTSIGN] = {sprite=SPR_PLAY, frame=SPR2_SIGN|FF_PAPERSPRITE, tics=-1, var2=29}
addHook("MobjThinker",function(mo)
    if mo.state == S_PLAY_SIGN and mo.skin == "tails" then mo.state = S_TESTSIGN end
end,MT_OVERLAY)
addHook("MapLoad",function()
    map,sign,start,highest,last,drawn = G_BuildMapName(gamemap),nil,nil,0,nil,nil
    if not exits[map] then return end
    if map == "MAPX2" and consoleplayer.mo.skin == "sonic" then
        R_SetPlayerSkin(consoleplayer,"tails")
        consoleplayer.skincolor = SKINCOLOR_ORANGE
    end
    for mo in mobjs.iterate() do
        if mo.type == MT_SIGN then sign = mo break end
    end
    if not sign then print("32X FAIL no sign "..map) end
end)
local function checkFace(mo,p)
    local board = mo.tracer
    local face = board and board.tracer
    if not board or not (board.flags2 & MF2_DONTDRAW) then print("32X FAIL native board") end
    if mo.frame != 5 then
        if mo.color != SKINCOLOR_NONE or (face and not (face.flags2 & MF2_DONTDRAW)) then
            print("32X FAIL extra sign portrait or tint "..leveltime)
        end
        return
    end
    local skin = skins[p.skin]
    local color = p.skincolor == skin.prefcolor and skin.prefoppositecolor
        or (p.skincolor and skincolors[p.skincolor].invcolor) or SKINCOLOR_NONE
    if mo.color != color or mo.color != board.color then print("32X FAIL sign color "..leveltime) end
    if not face or face.flags2 & MF2_DONTDRAW or face.frame & FF_PAPERSPRITE
    or face.skin != p.mo.skin or face.color != p.skincolor or face.sprite2 != SPR2_SIGN
    or face.x != mo.x or face.y != mo.y or face.z != mo.z+29*FRACUNIT
    or (face.skin == "tails" and face.state != S_TESTSIGN) then
        print("32X FAIL sign portrait "..leveltime)
    end
end
addHook("PostThinkFrame",function()
    if not sign or not sign.valid or not consoleplayer then return end
    local p,mo = consoleplayer,sign
    if leveltime == 7 then
        spawn = {p.mo.x,p.mo.y,p.mo.z}
        local x,y,z = unpack(exits[map])
        P_SetOrigin(p.mo,x*FRACUNIT,y*FRACUNIT,z*FRACUNIT)
    end
    -- A respawn can clear the sign's target during the spin.
    if leveltime == 25 then mo.target = nil end
    if leveltime < 3 or leveltime > 83 then return end
    if mo.sprite != SPR_XIGN then print("32X FAIL sign sprite "..leveltime) end
    checkFace(mo,p)
    if leveltime == 81 then
        -- Still inside the exit sector, the player immediately spins it again.
        if mo.frame != 1 or mo.z != mo.floorz or mo.x32start != leveltime then print("32X FAIL sign restart") end
        P_SetOrigin(p.mo,unpack(spawn))
        mo.state = S_SIGN
        return
    elseif leveltime == 82 then
        if mo.frame != 0 or mo.x32face != nil or mo.x32start != nil then print("32X FAIL sign reset") end
        -- A script can stop a sign directly, even with no player color.
        if p.mo.skin == "sonic" then
            p.skincolor = SKINCOLOR_NONE
            mo.target,mo.state = p.mo,S_SIGNSTOP
        end
        return
    elseif leveltime == 83 then
        if p.mo.skin == "sonic" and mo.frame != 5 then print("32X FAIL stopped sign") end
        return
    end
    if mo.state != S_SIGN and start == nil then start = leveltime end
    if start != nil then
        local step = (leveltime-start)*30/TICRATE
        local height = max(0,step*(49-step)*FRACUNIT/4)
        local frame = step >= 49 and 3 or frames[step%7+1]
        if frame == 3 then
            if p.mo.skin == "sonic32x" then frame = 4
            elseif skins[p.skin].sprites[SPR2_SIGN].numframes > 0 then frame = 5 end
        end
        -- The game height, kept in x32shown while the sign is drawn lower.
        local z = mo.x32shown and mo.x32shown[3] or mo.z
        if mo.frame != frame or z-mo.floorz != height then
            print("32X FAIL sign step "..step.." "..map)
        end
        -- On a cartridge tick it is drawn 35-q 35ths of the step back from
        -- there, q = 30*(age-1)%35, and exactly there between them.
        local age = leveltime-start
        local back = step != (age-1)*30/TICRATE and TICRATE-30*(age-1)%TICRATE or 0
        local was = last or z
        if mo.z != z-(z-was)*back/TICRATE then
            print("32X FAIL sign drawn "..age.." "..map)
        end
        -- Only the apex, where ticks 24 and 25 share a height, may stand.
        if last and step > 0 and step < 49 and height != (step-1)*(50-step)*FRACUNIT/4
        and mo.z == drawn then
            print("32X FAIL sign stood still "..age.." "..map)
        end
        last,drawn = z,mo.z
        highest = max($,z-mo.floorz)
    end
    if leveltime == 80 then
        if not p.exiting or highest != 150*FRACUNIT or mo.state != S_SIGNSTOP then
            print("32X FAIL sign exit "..map)
        end
        print("32X sign "..map.." peak "..highest/FRACUNIT.." final "..mo.frame.." "..p.mo.skin)
        mo.state = S_SIGN
    end
end)
