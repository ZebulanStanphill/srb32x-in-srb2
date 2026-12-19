-- Load BEFORE the pack on MAPX7 with +wait 120. Castle Eggman 1's springs
-- against the cartridge.
--
-- Its springs are MF_STATIC (info.c:3150-3303), which P_MobjThinker never
-- moves (p_base.c:1027-1041). The two yellow diagonal springs at y 3792
-- hang 352 units above the floor and must stay there.
--
-- Then home into the red diagonal spring at (14400,8400). P_LookForTarget
-- only searches within 512 units (p_user.c:993-1039), but a shielded Egg
-- Guard across the map once overflowed the approximate distance and won
-- the lock, flinging Sonic away. On contact P_DoSpring puts him on the
-- spring and launches him along its angle at 32 units a tick on both axes
-- (p_inter.c:81-92, 140-144).
local F = FRACUNIT
local HZ = 30
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL springs "..leveltime.." "..label)
    end
end

local floating, target, start, press, contact, done
local function near(mo,x,y) return mo.x == x*F and mo.y == y*F end

addHook("MapLoad",function()
    floating, target, start, press, contact, done = {}, nil, nil, nil, nil, nil
    if gamemap != spstage_start+6 then return end
    for mo in mobjs.iterate() do
        if mo.type == MT_YELLOWDIAG and (near(mo,6304,3792) or near(mo,7456,3792)) then
            floating[#floating+1] = mo
        elseif mo.type == MT_REDDIAG and near(mo,14400,8400) then
            target = mo
        end
    end
end)

addHook("PreThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or not start then return end
    p.cmd.forwardmove,p.cmd.sidemove = 0,0
    p.cmd.buttons = leveltime == press and BT_JUMP or 0
    p.cmd.angleturn = ANGLE_180>>16
end)

addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamemap != spstage_start+6 or done then return end
    local mo,t = p.mo,leveltime
    if t == 10 then
        check(#floating == 2,"found "..#floating.." floating diagonal springs")
        check(target != nil,"no red diagonal spring at (14400,8400)")
        if not target then done = true return end
        -- 96 units east of the spring and 40 above it, curled and facing it.
        P_SetOrigin(mo,target.x+96*F,target.y,target.z+target.height+40*F)
        mo.momx,mo.momy,mo.momz = 0,0,0
        mo.angle,p.drawangle = ANGLE_180,ANGLE_180
        p.pflags = ($ & ~(PF_THOKKED|PF_SPINNING|PF_STARTJUMP))|PF_JUMPED
        mo.state = S_PLAY_JUMP
        mo.height = P_GetPlayerSpinHeight(p)
        start, press = t, t+2
    elseif start and t == press+1 then
        check(p.homing and mo.tracer == target and not mo.x32lock,"homing did not lock onto the spring")
    elseif start and not contact and t > press then
        check(R_PointToDist2(mo.x,mo.y,target.x,target.y) < 160*F,"flung "
            ..R_PointToDist2(mo.x,mo.y,target.x,target.y)/F.." units from the spring")
        if mo.momz > 0 then
            contact = t
            local launch = 32*F*HZ/TICRATE
            check(mo.x == target.x and mo.y == target.y,"not placed on the spring")
            check(abs(mo.momx) < F/100 and abs(mo.momy-launch) < F/100
                and abs(mo.momz-launch) < F/100,string.format("launch %d,%d,%d, expected 0,%d,%d",
                mo.momx,mo.momy,mo.momz,launch,launch))
        elseif t > press+20 then
            check(false,"never reached the spring")
            contact = t
        end
    end
    if contact and t == contact+5 then
        -- The converted acts still brake a red diagonal spring on the
        -- next cartridge step. Castle Eggman's relay depends on this.
        local speed = P_AproxDistance(mo.momx,mo.momy)*TICRATE/HZ
        check(abs(speed-30*F) < F/16,"campaign spring cap "..speed)
    end
    if t == 100 then
        for _,spring in ipairs(floating) do
            check(spring.z == 1584*F,"diagonal spring at x "..spring.x/F.." fell to "..spring.z/F)
        end
        check(contact != nil,"no contact")
        print("32X springs failures = "..failures)
        done = true
    end
end)
