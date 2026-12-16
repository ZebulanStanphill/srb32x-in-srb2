-- Prepend to srb32x/credits.lua for a disposable MAPXC test. Keep these
-- mock globals local to this file so the real credits run alongside it.
local leveltime, emeralds, fade
local calls = {}
local view = {
    drawFill = function() end,
    fadeScreen = function(color,amount)
        assert(color == 31)
        fade = amount
    end,
    cachePatch = function(name) return name end,
    draw = function(x,y,name) calls[#calls+1] = {x,y,name} end,
}
local function checkCredits(draw)
    addHook("MapLoad",function()
        if G_BuildMapName(gamemap) != "MAPXC" then return end
        local function render(tic)
            leveltime = (tic*TICRATE+29)/30
            calls,fade = {},0
            draw(view)
        end
        emeralds = 0
        -- F_Ticker starts a page at 240 and changes it after zero.
        local on = {10,8,8,8,6,6,6,4,4,4,2,2,2}
        local off = {4,4,4,6,6,6,8,8,8,10,10,10}
        for page=1,8 do
            for i=0,240 do
                render((page-1)*241+i)
                assert(calls[1][3] == "X32CR"..page)
                assert(fade == (on[i+1] or off[i-228] or 0))
            end
        end
        render(8*241+6)
        assert(fade == 10)
        -- Include SRB2's extra emerald bit. It must never affect a card.
        for mask=0,127 do
            emeralds = mask
            for phase=0,1 do
                render(7*241+73+phase)
                assert(#calls == 7)
                assert(calls[1][3] == (mask%64 == 63 and "X32CR9" or "X32CR8"))
                local bits = mask
                for i=1,6 do
                    local c = calls[i+1]
                    local frame = 0
                    if bits%2 then frame = 2-phase end
                    assert(c[1] == 36+32*i and c[2] == 60)
                    assert(c[3] == "X32E"..i..frame)
                    bits = $/2
                end
            end
        end
        print("32X emerald masks passed")
    end)
end

local hud = {add=checkCredits}
local function addHook() end
