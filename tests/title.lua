-- Append the title section of world.lua, starting at "-- The 32X title".
-- Exercise the same HUD both at full cadence and with dropped draws.
local leveltime, menuactive = 0,false
local titleDraw,titleSong,titleStart,syncFlash = false,nil,0,false
local musicPos = 0
local function S_GetMusicPosition() return musicPos end
local function CV_FindVar() return {value=1} end
local patches,fade,color
local view = {
    drawFill = function() patches.black = true end,
    cachePatch = function(name) return name end,
    draw = function(x,y,name) patches[name] = true end,
    fadeScreen = function(c,f) color,fade = c,f end,
    RandomKey = function() return 127 end,
    RandomRange = function(a,b) return b end,
}
-- The HUD draws only on its own title map. Present the credits map as it.
local mapName = G_BuildMapName
local function G_BuildMapName(map)
    local name = mapName(map)
    return name == "MAPXC" and "MAPXT" or name
end
local function checkTitle(draw)
    addHook("MapLoad",function()
        if mapName(gamemap) != "MAPXC" then return end
        local function render(time)
            patches,fade,color,leveltime = {},0,nil,time
            draw(view)
        end
        local function tick(t)
            render(53+(t*TICRATE+19)/20)
        end
        for i=0,52 do
            render(i)
            assert(patches.black and patches.X32TITLE and patches.X32RING)
            local vbl = i*60/TICRATE
            if vbl < 20 then assert(color == 31 and fade == 10-2*(vbl/4))
            elseif vbl >= 74 then assert(color == 0 and fade == 2*((vbl-70)/4))
            else assert(fade == 0) end
        end
        -- The music waits through the wipe. A slow mixer can still be
        -- behind the map clock at the 1.517 s percussion cue.
        titleSong = {}
        render(50)
        assert(patches.black and fade == 10)
        titleSong,titleStart,syncFlash = nil,2,true
        musicPos = 1448
        render(55)
        assert(patches.black and fade == 8)
        musicPos = 1504
        render(57)
        assert(not patches.black and fade == 10)
        musicPos = 0
        render(63)
        assert(not patches.black and fade == 8)
        for _,pos in ipairs({0,8500}) do
            titleStart,syncFlash,musicPos = 0,true,pos
            render(53)
            assert(not patches.black and fade == 10)
        end
        local small = 0
        for t=0,359 do
            tick(t)
            assert(patches.X32TITLE and not patches.X32RING and not patches.black)
            if t%3 then small = $+1 end
            assert(patches["M_HAND"..((small/2)%5+1)])
            assert(patches["TAILWAG"..((small/2)%6+1)])
            assert(patches["X32C"..((t+61)%64)])
            if t < 15 then assert(color == 0 and fade == 10-2*(t/3))
            elseif t >= 355 then assert(color == 31 and fade == 2*(t-354))
            else assert(fade == 0) end
        end
        -- Replay only a few draws. Even if every odd tick is skipped,
        -- the first fist and three blinks must finish on schedule.
        render(0)
        tick(12)
        assert(patches.KFIST2)
        tick(12)
        assert(patches.KFIST2)
        for frame=3,7 do
            tick(8+2*frame)
            assert(patches["KFIST"..frame])
        end
        tick(24)
        assert(patches.KFIST1)
        tick(52)
        assert(patches.TBLINK2)
        tick(54)
        assert(patches.TBLINK1)
        tick(154)
        assert(patches.KBLINK2)
        tick(156)
        assert(patches.KBLINK1)
        tick(222)
        assert(patches.SBLINK2)
        tick(224)
        assert(patches.SBLINK3)
        menuactive = true
        tick(359)
        assert(fade == 0)
        print("32X title animation passed")
    end)
end
local hud = {add=checkTitle}
