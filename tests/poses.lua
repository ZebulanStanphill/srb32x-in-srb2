-- Keep a flat stretch of ground under Sonic while driving real transitions.
local F = FRACUNIT
local failed,count = 0,0
local function expect(mo,sprite,frame)
    count = $+1
    if mo.sprite2 == sprite and (mo.frame&FF_FRAMEMASK) == frame then return end
    if failed < 4 then
        print("32X FAIL pose "..leveltime.." expected "..sprite.."/"..frame
            .." got "..mo.sprite2.."/"..(mo.frame&FF_FRAMEMASK))
    end
    failed = $+1
end
addHook("PreThinkFrame",function()
    local p,t = consoleplayer,leveltime
    if not p or not p.mo then return end
    local cmd = p.cmd
    cmd.buttons,cmd.forwardmove,cmd.sidemove,cmd.angleturn = 0,0,0,0
    if t >= 165 and t < 201 then cmd.buttons = BT_SPIN
    elseif t >= 245 and t < 301 then cmd.buttons = BT_JUMP
    elseif t >= 310 then cmd.forwardmove = 50 end
    if t == 242 then
        P_ResetPlayer(p)
        p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
        p.mo.state = S_PLAY_STND
    end
end)
-- G_WriteGhostTic records Record Attack ghosts after ThinkFrame, before
-- PostThinkFrame (p_tick.c:865-874), so the pose must be set by then.
local ghost
addHook("ThinkFrame",function()
    if not consoleplayer or not consoleplayer.mo then return end
    local mo = consoleplayer.mo
    P_MoveOrigin(mo,-48*F,-272*F,mo.z)
    ghost = {mo.sprite2,mo.frame&FF_FRAMEMASK}
end)
addHook("PostThinkFrame",function()
    if not consoleplayer or not consoleplayer.mo then return end
    local mo,t = consoleplayer.mo,leveltime
    if ghost and (ghost[1] != mo.sprite2 or ghost[2] != (mo.frame&FF_FRAMEMASK)) then
        if failed < 4 then
            print("32X FAIL pose "..t.." ghost recorded "..ghost[1].."/"..ghost[2]
                .." shown "..mo.sprite2.."/"..(mo.frame&FF_FRAMEMASK))
        end
        failed = $+1
    end
    if t >= 2 and t < 166 then
        local age = (t-1)*30/TICRATE
        if age < 105 then expect(mo,SPR2_STND,0)
        else expect(mo,SPR2_WAIT,((age-105)/8)%2) end
    elseif t >= 166 and t < 203 then
        expect(mo,SPR2_SPIN,((t-166)*30/TICRATE)%4)
    elseif t >= 203 and t < 225 then
        expect(mo,SPR2_ROLL,((t-203)*30/TICRATE)%5)
    elseif t >= 246 and t < 300 then
        expect(mo,SPR2_ROLL,(((t-246)*30/TICRATE+1)/2)%5)
    elseif t >= 312 and t < 379 then
        -- First frame of each step in the eight-frame walk as Sonic
        -- accelerates through the 4, 10 and 20 unit speed bands.
        local changes = {312,317,322,325,329,332,336,338,340,343,345,347,350,352,354,357,
            359,361,364,365,366,367,368,370,371,372,373,374,375,377,378}
        local i = 1
        while changes[i+1] and t >= changes[i+1] do i = $+1 end
        expect(mo,SPR2_WALK,(i-1)%8)
    elseif t >= 379 and t < 435 then
        expect(mo,SPR2_RUN,(((t-312)*30/TICRATE-57)/2)%4)
    elseif t == 435 then
        print("32X poses "..count.." failures = "..failed)
    end
end)
