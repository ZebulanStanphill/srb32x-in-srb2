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
-- 60 Hz frames between F_Ticker's first count on each card and its first
-- count on the next, read from cardTimer in PicoDrive (CONTRIBUTING.md).
-- Pages 8 through 10 are the added port, track-arrangement, and artwork
-- credits, each timed like the opening card.
local durations = {482,723,567,723,604,603,731,482,482,482,482}
local function checkCredits(draw)
    addHook("MapLoad",function()
        if G_BuildMapName(gamemap) != "MAPXC" then return end
        local function render(tic)
            leveltime = tic
            calls,fade = {},0
            draw(view)
        end
        emeralds = 0
        -- Each card fades in through rows 10 (the first card starts at 9)
        -- to 6 and out through 7 to 10, three counts a row (f_main.c).
        local entry = {10,8,6,4,2}
        local exit = {4,6,8,10}
        local start = 0
        for page=1,#durations do
            local first = (start*TICRATE+59)/60
            local last = ((start+durations[page])*TICRATE+59)/60-1
            local counts = page == 1 and 240 or 241
            local steps,lengths = {},{}
            for tic=first,last do
                render(tic)
                assert(calls[1][3] == "X32CR"..page, "page "..page.." at "..tic)
                if page >= 8 and page <= 10 then assert(#calls == 1, "emeralds on added credit") end
                if fade != steps[#steps] then
                    steps[#steps+1],lengths[#steps+1] = fade,0
                end
                lengths[#steps] = $+1
            end
            if first > 0 then
                render(first-1)
                assert(calls[1][3] == "X32CR"..(page-1))
            end
            local expected = {}
            for i=(page == 1 and 2 or 1),5 do expected[#expected+1] = entry[i] end
            expected[#expected+1] = 0
            for _,shade in ipairs(exit) do expected[#expected+1] = shade end
            assert(#steps == #expected, "page "..page.." fade steps "..#steps)
            for i,shade in ipairs(expected) do
                assert(steps[i] == shade, "page "..page.." step "..i)
                -- Three counts a row, one for the first black row and 216
                -- unshaded, at the card's own count rate, within two tics.
                local n = 3
                if page > 1 and i == 1 then n = 1 end
                if shade == 0 then n = 216 end
                local diff = lengths[i]*counts*60-n*durations[page]*TICRATE
                assert(abs(diff) < 2*counts*60, "page "..page.." step "..i.." lasts "..lengths[i])
            end
            start = $+durations[page]
        end
        -- About 106 seconds in all, then black until SRB2's credits.
        assert(start == 6361)
        render(start*TICRATE/60+6)
        assert(fade == 10 and calls[1][3] == "X32CR11")
        -- Include SRB2's extra emerald bit. It must never affect a card.
        -- The lit gems flash between rows on alternate counts.
        local seen = {}
        local base = (5879*TICRATE+59)/60
        for mask=0,127 do
            emeralds = mask
            for tic=base,base+3 do
                render(tic)
                assert(#calls == 7)
                assert(calls[1][3] == (mask%64 == 63 and "X32CR12" or "X32CR11"))
                local bits,lit = mask,nil
                for i=1,6 do
                    local c = calls[i+1]
                    assert(c[1] == 36+32*i and c[2] == 60)
                    local frame = tonumber(c[3]:sub(-1))
                    assert(c[3]:sub(1,5) == "X32E"..i)
                    if bits%2 then
                        assert(frame != 0 and (lit == nil or frame == lit))
                        lit = frame
                    else
                        assert(frame == 0)
                    end
                    bits = $/2
                end
                if lit then seen[lit] = true end
            end
        end
        assert(seen[1] and seen[2])
        print("32X emerald masks passed")
    end)
end

local hud = {add=checkCredits}
local function addHook() end
