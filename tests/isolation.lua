-- Load before the packs, or alone. tools/check_game.py runs this script on
-- SRB2's own Greenflower 1, Techno Hill 1 and Deep Sea 1 with both packs,
-- with each pack alone and with none, and requires every session to print
-- the same lines as the one without packs. Each map runs the same input
-- for EXIT tics, then SRB2's own results and its next map. On every tic
-- the script prints a checksum of every object's type, state, sprite,
-- frame, position and flags, the players, the music and which HUD items
-- are enabled. For each map it prints SRB2's object, state and sound
-- tables and any added sound heard. The last map skips to SRB2's own credits,
-- where Enter must not skip to the evaluation screen.
local MAPS = {1,4,7}
local EXIT = 210
local HUD = {"stagetitle","textspectator","crosshair","powerups","score","time","rings","lives",
    "input","weaponrings","powerstones","teamscores","nightslink","nightsdrill","nightsrings",
    "nightsscore","nightstime","nightsrecords","rankings","coopemeralds","tokens","tabemblems",
    "intermissiontally","intermissiontitletext","intermissionmessages","intermissionemeralds"}
-- The last of SRB2 2.2.15's own entries in info.h and sounds.h.
local LAST_TYPE,LAST_STATE,LAST_SOUND = MT_OLDK,S_OLDK_DIE2,sfx_kc6e
local MOBJINFO = {"doomednum","spawnstate","spawnhealth","seestate","seesound","reactiontime",
    "attacksound","painstate","painchance","painsound","meleestate","missilestate","deathstate",
    "xdeathstate","deathsound","speed","radius","height","dispoffset","mass","damage",
    "activesound","flags","raisestate"}
local STATES = {"sprite","frame","tics","var1","var2","nextstate"}
local SOUNDS = {"name","singular","priority","flags","caption"}

-- A two-sum checksum, since Lua offers no hash of its own.
local a,b
local function mix(value)
    local kind = type(value)
    if kind == "string" then
        for i = 1,#value do mix(value:byte(i)) end
        return
    elseif kind == "boolean" then value = value and 1 or 2
    elseif kind != "number" then value = kind == "nil" and 3 or 4 end
    a = (a+(value & 65535))%65521
    b = (b+a)%65521
    a = (a+(value >> 16))%65521
    b = (b+a)%65521
end
local function sum() return string.format("%04x%04x",b,a) end

local function tables()
    a,b = 1,0
    for i = 0,LAST_TYPE do
        local info = mobjinfo[i]
        for _,field in ipairs(MOBJINFO) do mix(info[field]) end
    end
    local types = sum()
    a,b = 1,0
    for i = 0,LAST_STATE do
        local st = states[i]
        for _,field in ipairs(STATES) do mix(st[field]) end
        local action = st.action
        mix(type(action) == "string" and action or type(action))
    end
    local frames = sum()
    a,b = 1,0
    for i = 1,LAST_SOUND do
        local info = sfxinfo[i]
        for _,field in ipairs(SOUNDS) do mix(info[field]) end
    end
    return types.." "..frames.." "..sum()
end

local function huds()
    local mask = ""
    for _,item in ipairs(HUD) do mask = mask..(hud.enabled(item) and "1" or "0") end
    return mask
end

-- Sounds the packs add, such as the cartridge's copies, must not play.
-- S_IdPlaying covers sounds without an origin, such as the tally's. Which
-- of SRB2's own sounds it sees depends on real time, since a channel is
-- only freed when the mixer finishes, so those are not compared.
local heard,name = {},nil
local function listen()
    for i = LAST_SOUND+1,#sfxinfo-1 do
        if S_IdPlaying(i) then heard[sfxinfo[i].name or tostring(i)] = true end
    end
end
local index
local function report()
    local list = {}
    for sound in pairs(heard) do list[#list+1] = sound end
    table.sort(list)
    if index then print("32X isolation "..name.." added sounds "..table.concat(list,",")) end
    heard = {}
end

addHook("MapLoad",function(map)
    report()
    name = G_BuildMapName(map)
    index = nil
    for i,m in ipairs(MAPS) do
        if m == map then index = i end
    end
    if index then print("32X isolation "..name.." tables "..tables()) end
end)

addHook("PreThinkFrame",function()
    listen()
    local p = consoleplayer
    if gamestate != GS_LEVEL or not index or not p or not p.mo then return end
    local t = leveltime
    p.cmd.forwardmove = t >= 35 and 50 or 0
    p.cmd.sidemove = (t/70)%2 == 1 and 20 or 0
    p.cmd.buttons = (t%40 < 10 and t >= 35) and BT_JUMP or 0
    p.cmd.angleturn = (ANGLE_90*((t/105)%4)+ANGLE_45)>>16
    if t == 150 then COM_BufInsertText(p,"screenshot") end
end)

addHook("PostThinkFrame",function()
    listen()
    local p = consoleplayer
    if gamestate != GS_LEVEL or not index or not p or not p.mo then return end
    a,b = 1,0
    for mo in mobjs.iterate() do
        mix(mo.type) mix(mo.state) mix(mo.sprite) mix(mo.frame) mix(mo.tics)
        mix(mo.x) mix(mo.y) mix(mo.z) mix(mo.momx) mix(mo.momy) mix(mo.momz)
        mix(mo.angle) mix(mo.flags) mix(mo.flags2) mix(mo.eflags) mix(mo.health)
        mix(mo.color) mix(mo.skin) mix(mo.sprite2) mix(mo.scale)
        mix(mo.renderflags) mix(mo.blendmode) mix(mo.frame) mix(mo.dispoffset)
    end
    mix(p.rings) mix(p.score) mix(p.lives) mix(p.pflags) mix(p.panim) mix(p.powers[pw_underwater])
    print(string.format("32X isolation %s level %d %s %s %s",name,leveltime,sum(),
        tostring(S_MusicName()),huds()))
    if leveltime == EXIT then
        print("32X isolation "..name.." tables "..tables())
        -- SRB2's own results and its next map, or its credits.
        if MAPS[index+1] then
            G_SetCustomExitVars(MAPS[index+1])
        else
            G_SetCustomExitVars(1102,1)
            local file = io.openlocal("keys.txt","w")
            file:write("3000 enter 3000 enter end\n")
            file:close()
        end
        G_ExitLevel()
    end
end)

local inter = 0
addHook("IntermissionThinker",function()
    listen()
    if not index then return end
    inter = $+1
    print(string.format("32X isolation %s results %d %s %s",name,inter,tostring(S_MusicName()),huds()))
    if inter == 60 then COM_BufInsertText(consoleplayer,"screenshot") end
end)
addHook("MapChange",function() inter = 0 end)

-- tools/preload.c presses Enter twice in SRB2's credits. Neither press may
-- leave them, since no clear is recorded (f_finale.c F_CreditResponder).
local presses = 0
addHook("KeyDown",function(key)
    if key.name != "enter" then return end
    presses = $+1
    print("32X isolation enter "..presses.." in state "..gamestate.." credits "..tostring(gamestate == GS_CREDITS))
    if presses == 2 then
        report()
        print("32X isolation finished")
        COM_BufInsertText(nil,"quit")
    end
end)
