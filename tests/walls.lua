-- Load before the packs. tools/check_game.py loads MAPX1 and MAPX4 once
-- for each run below, in order. Each run picks a character and drives it
-- with real input at a breakable wall: Greenflower 1's line 562, whose
-- sector 54 opens from 512 down to 384, or Techno Hill 1's line 2770,
-- whose ledge strip, sector 285, opens from 704 down to 576.
local F = FRACUNIT
local SOUTH = ANGLE_270
-- {map, skin, action, whether the wall must open}
local runs = {
    {"MAPX1","sonic","walk",false},
    {"MAPX1","sonic","jump",false},
    {"MAPX1","sonic","roll",true},
    {"MAPX1","tails","walk",false},
    {"MAPX1","knuckles","walk",true},
    {"MAPX1","knuckles","glide",true},
    {"MAPX1","knuckles","climb",false},
    {"MAPX4","knuckles","ledge",true},
    {"MAPX1","amy","hammer",true},
    {"MAPX1","fang","walk",false},
    {"MAPX4","fang","bounce",true},
    {"MAPX1","sonic32x","walk",false},
    {"MAPX1","sonic32x","jump",false},
    {"MAPX1","sonic32x","roll",true},
}
local START,END = 10,100
local run,failed = 0,0
local function check(ok,what)
    if not ok then
        failed = $+1
        print("32X FAIL walls "..what)
    end
end
local function sector()
    return G_BuildMapName(gamemap) == "MAPX1" and lines[562].backsector or sectors[285]
end
local function opened()
    local sec = sector()
    return sec.floorheight == (#sec == 54 and 384 or 576)*F
end

addHook("MapLoad",function()
    if titlemapinaction or not consoleplayer then return end
    run = $+1
    local r,p = runs[run],consoleplayer
    if not r then return end
    check(G_BuildMapName(gamemap) == r[1],"run "..run.." map")
    R_SetPlayerSkin(p,r[2])
end)

-- {first tic, last tic, forward, buttons} after START, by action.
local inputs = {
    walk = {{0,70,50,0}},
    jump = {{0,70,50,0},{1,3,50,BT_JUMP}},
    roll = {{0,70,50,0},{2,3,50,BT_SPIN}},
    glide = {{0,70,50,0},{1,2,50,BT_JUMP},{7,40,50,BT_JUMP}},
    climb = {{1,40,50,BT_JUMP}},
    ledge = {{0,20,50,0},{41,90,-50,0}},
    hammer = {{0,70,50,0},{51,52,50,BT_SPIN}},
    -- Fang's bounce ends when Jump is released.
    bounce = {{1,2,0,BT_JUMP},{9,90,0,BT_JUMP}},
}
addHook("PreThinkFrame",function()
    local r,p = runs[run],consoleplayer
    if not (r and p and p.mo and p.mo.valid) or gamestate != GS_LEVEL then return end
    local mo,t = p.mo,leveltime-START
    if t == 0 then
        local x,y,z,momy = 2752,6640,384,0
        if r[3] == "roll" then momy = -16
        elseif r[3] == "glide" or r[3] == "jump" then y,momy = 6680,-8
        elseif r[3] == "climb" then y,z = 6600,800
        elseif r[1] == "MAPX4" then x,y,z = -4160,608,704 end
        P_SetOrigin(mo,x*F,y*F,z*F)
        mo.momx,mo.momy,mo.momz = 0,momy*F,0
        mo.angle = SOUTH
        if r[3] == "climb" then
            p.pflags = $|PF_JUMPED
            mo.state = S_PLAY_JUMP
        end
    end
    local fwd,buttons = 0,0
    for _,s in ipairs(inputs[r[3]]) do
        if t >= s[1] and t <= s[2] then fwd,buttons = s[3],buttons|s[4] end
    end
    if t < 0 then fwd = 0 end
    p.cmd.forwardmove,p.cmd.sidemove,p.cmd.buttons = fwd,0,buttons
    p.cmd.angleturn = SOUTH>>16
end)

addHook("ThinkFrame",function()
    local r,p = runs[run],consoleplayer
    if not (r and p and p.mo and p.mo.valid) then return end
    local mo,t = p.mo,leveltime-START
    local what = r[2].." "..r[3]
    if t == 0 then check(not opened(),what.." closed at the start") end
    -- Amy walks into the wall before her hammer opens it.
    if r[3] == "hammer" and t == 50 then
        check(not opened() and mo.y > 6464*F and P_IsObjectOnGround(mo),what.." walking first")
    end
    -- Knuckles drops off the ledge across the line without opening it,
    -- then walks back into it from below.
    if r[3] == "ledge" and t == 40 then
        check(not opened() and mo.z == 576*F and mo.y < 576*F,what.." dropping off")
    end
    if r[3] == "climb" and t == 30 then
        check(p.climbing and not opened(),what.." onto the wall above the opening")
    end
    if t == END then
        check(opened() == r[4],what..(r[4] and " opens" or " stays closed"))
        if r[1] == "MAPX1" then
            check((mo.y < 6464*F) == r[4],what.." position "..mo.y/F)
        end
        print("32X walls "..r[2].." "..r[3]..(opened() and " open" or " closed"))
        if run == #runs then print("32X walls failures = "..failed) end
    end
end)
