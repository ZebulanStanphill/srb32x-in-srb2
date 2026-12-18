-- Load BEFORE the pack on MAPX1 with sound on. Charge and steer a spindash,
-- then skid, on the flat start patch. Expected values come from SRB32X
-- p_user.c P_DoSpinDash (736-855) and P_MovePlayer (1316-1317, 1609-1623),
-- and the dust puffs' states (info.c:463-466, 753-756).
local F = FRACUNIT
local HZ = 30
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL dash "..leveltime.." "..label)
    end
end

local X,Y = -48*F,-272*F
local TURN = 1<<25 -- 2.8125 degrees, sidemove << 9 at full deflection
local input = {}
local function hold(first,last,fwd,side,buttons)
    for t = first,last do input[t] = {fwd,side,buttons} end
end

-- Spindash: charge from tic 10, steer right for 35 tics, push forward for 35.
hold(10,29,0,0,BT_SPIN)
hold(30,64,0,50,BT_SPIN)
hold(65,69,0,0,BT_SPIN)
hold(70,104,50,0,BT_SPIN)
hold(105,109,0,0,BT_SPIN)
-- Skids: three runs up from rest on the pinned start patch.
local runs = {
    -- start, run tics, {forward, side} afterwards, expect a skid
    {130,70,{-50,0},true},   -- straight back at speed
    {230,15,{-50,0},false},  -- straight back below 12.5 units per tick
    {290,70,{0,50},false},   -- a right angle is not a reversal
    {390,70,{-50,50},true},  -- 135 degrees back
}
-- Landings: run, optionally curl with a real Spin, then drop 64 units.
-- p_user.c P_PlayerHitFloor (856-884) keeps a roll and its speed, but halves
-- unsteered motion when Sonic lands uncurled.
local drops = {{490,true},{570,false}}
for _,d in ipairs(drops) do
    hold(d[1]+1,d[1]+40,50,0,0)
    if d[2] then hold(d[1]+41,d[1]+43,0,0,BT_SPIN) end
end
for _,r in ipairs(runs) do
    hold(r[1]+1,r[1]+r[2],50,0,0)
    hold(r[1]+r[2]+1,r[1]+r[2]+25,r[3][1],r[3][2],0)
end

local revs,skids,dust,angle,start = {},{},{},nil,nil
local run

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local cmd,i = p.cmd,input[leveltime]
    cmd.angleturn = 16384
    cmd.forwardmove,cmd.sidemove,cmd.buttons = 0,0,0
    if i then cmd.forwardmove,cmd.sidemove,cmd.buttons = i[1],i[2],i[3] end
end)

-- Stop each sound as soon as it is seen so the next start is visible too.
local function started(mo,id,list)
    if S_SoundPlaying(mo,id) then
        list[#list+1] = leveltime
        S_StopSoundByID(mo,id)
    end
end

-- 32X Sonic's puffs are SPR_DUST objects on the cartridge clock, never
-- SRB2's MT_SPINDUST (info.c:463-466, 753-756).
local charge,puffs = {},{}
addHook("MobjSpawn",function(mo)
    check(false,"SRB2 spindash dust")
end,MT_SPINDUST)
addHook("MobjSpawn",function(mo)
    if run then dust[#dust+1] = leveltime end
    if leveltime >= 10 and leveltime < 110 then charge[leveltime] = (charge[leveltime] or 0)+1 end
    puffs[mo] = {born=leveltime,frame=0,run=run}
end,MT_DUST)
addHook("MobjRemoved",function(mo)
    local f = puffs[mo]
    if not f then return end
    puffs[mo] = nil
    -- A puff lasts 13 cartridge ticks and shows all four frames.
    local age = (leveltime-f.born)*HZ/TICRATE
    check(age >= 12 and age <= 14 and f.frame == 3,"puff lasted "..age.." ticks, last frame "..f.frame)
end,MT_DUST)

addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t,skin = p.mo,leveltime,skins["sonic32x"]
    for puff,f in pairs(puffs) do
        if puff.valid then f.frame = max(f.frame,puff.frame & FF_FRAMEMASK) end
    end
    started(mo,skin.soundsid[SKSSPNDSH],revs)
    started(mo,skin.soundsid[SKSSKID],skids)
    check(mo.state != S_PLAY_SKID,"SRB2 skid pose")
    for i,d in ipairs(drops) do
        local lift = d[1]+45
        if t > lift and t <= lift+40 and not d.landed then
            local speed = R_PointToDist2(0,0,mo.momx,mo.momy)
            if P_IsObjectOnGround(mo) then
                d.landed = true
                local s0 = d.air or 0
                if d[2] then
                    check(p.pflags & PF_SPINNING and mo.state == S_PLAY_ROLL,"roll lost on landing")
                    check(speed > 7*s0/8,"rolling landing speed "..speed.." from "..s0)
                else
                    check(abs(2*speed-s0) < s0/8,"uncurled landing speed "..speed.." from "..s0)
                end
                if i == #drops then print("32X dash failures = "..failures) end
            else
                d.air = speed
            end
        elseif t == lift+41 and not d.landed then
            check(false,"drop "..i.." never landed")
            if i == #drops then print("32X dash failures = "..failures) end
        end
    end
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start then return end
    local mo,t = p.mo,leveltime
    if t == 7 then
        P_SetOrigin(mo,X,Y,0)
    elseif not start and t < 20 and p.pflags & PF_STARTDASH then
        start = t
    elseif t == 29 or t == 64 or t == 104 then
        check(start,"no charge")
        if t == 29 then angle = mo.angle
        elseif t == 64 then
            -- Any 35 tics hold exactly 30 cartridge ticks of Right.
            check(abs(mo.angle-angle+30*TURN) <= 30*64,"steer right "..(mo.angle-angle).." expected "..(-30*TURN))
            angle = mo.angle
        else
            check(mo.angle == angle,"Forward turned the charge")
        end
    elseif t == 111 then
        -- Launch along the steered heading at the full 60-unit charge.
        local speed = R_PointToDist2(0,0,mo.momx,mo.momy)
        local heading = R_PointToAngle2(0,0,mo.momx,mo.momy)
        check(p.pflags & PF_SPINNING and not (p.pflags & PF_STARTDASH),"release")
        check(abs(speed-60*F*HZ/TICRATE) < F,"launch speed "..speed)
        check(abs(heading-angle) < ANG1,"launch heading")
        -- The charge sound, then one rev each time dashSpeed reaches a
        -- multiple of ten (6*dashSpeed/60 changes), six in all by tick 59.
        check(#revs == 7,"rev count "..#revs)
        -- p_user.c:827-852: two puffs on each cartridge tick of the
        -- charge but every eighth.
        for t = (start or 10)+1,108 do
            local tick = t*HZ/TICRATE
            local want = (tick != (t-1)*HZ/TICRATE and tick & 7 != 0) and 2 or 0
            if (charge[t] or 0) != want then
                check(false,"charge dust "..(charge[t] or 0).." at "..t..", expected "..want)
                break
            end
        end
        for i = 2,#revs do
            local tick = (revs[i]-(start or 0))*HZ/TICRATE
            check(tick >= (i-1)*10-2 and tick <= (i-1)*10,"rev "..(i-1).." at cart tick "..tick)
        end
    end
    for i,r in ipairs(runs) do
        local reverse = r[1]+r[2]
        if t == r[1] then
            P_ResetPlayer(p)
            mo.momx,mo.momy,mo.momz = 0,0,0
            mo.x32move = nil
            run,skids,dust = i,{},{}
        elseif t == reverse then
            local speed = p.speed*TICRATE/HZ
            -- Only the short run stays under the skid threshold.
            check((speed >= 25*F/2) == (r[2] > 20),"run "..i.." speed "..speed)
        elseif t == reverse+25 then
            if r[4] then
                -- One skid: sfx_s3k_36 once and dust on the odd ticks of the
                -- 15-tick skidTime, seven puffs (p_user.c:1609-1623).
                check(#skids == 1 and skids[1] <= reverse+2,"run "..i.." skid sounds "..#skids)
                check(#dust == 7,"run "..i.." dust "..#dust)
                if #dust == 7 then
                    local span = (dust[7]-dust[1])*HZ/TICRATE
                    check(span >= 11 and span <= 13,"dust spread "..span)
                end
            else
                check(not #skids and not #dust,"run "..i.." skidded")
            end
            run = nil
        end
    end
    for _,d in ipairs(drops) do
        if t == d[1] then
            P_ResetPlayer(p)
            mo.momx,mo.momy,mo.momz = 0,0,0
            mo.x32move = nil
        elseif t == d[1]+45 then
            check(((p.pflags & PF_SPINNING) != 0) == d[2],"curl before the drop")
            check(mo.momx or mo.momy,"no speed before the drop")
            P_MoveOrigin(mo,X,Y,64*F)
        end
    end
    if t >= 130 then P_MoveOrigin(mo,X,Y,P_IsObjectOnGround(mo) and 0 or mo.z) end
end)
