-- Check the level-select pictures and the added level-title glyphs, which srb32x/hud.lua draws.
-- The special stages need a pack built with --engine (README, Rebuild).
local checked = false
hud.add(function(v)
    if checked then return end
    checked = true
    local failed = 0
    local function fail(what)
        print("32X FAIL "..what)
        failed = $+1
    end
    local slots = {"X1","X2","X3","X4","X5","X6","X7","Y0","Y1","Y2","Y3","Y4","Y5"}
    for _,slot in ipairs(slots) do
        local name = "MAP"..slot.."P"
        if not v.patchExists(name) then
            fail("no thumbnail "..name)
        else
            local pic = v.cachePatch(name)
            if pic.width != 160 or pic.height != 100 then
                fail(name.." is "..pic.width.."x"..pic.height)
            end
        end
    end
    -- Cartridge letters are 20 rows with their shadow. SRB2's own are not.
    for _,char in ipairs({"1","2","3","4","5","6","?","A"}) do
        local pic = v.cachePatch(string.format("X32F%03d",char:byte()))
        if pic.height != 20 then fail("title glyph "..char.." height "..pic.height) end
    end
    local width = x32level.titleWidth
    if width(v,"Special Stage 1",true) != width(v,"Special Stage",true)+16+16 then
        fail("title width")
    end
    print("32X thumbnails "..#slots.." failures = "..failed)
end,"game")
