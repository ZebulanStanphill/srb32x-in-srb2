-- Run after the pack on X1, X4, X7 and Y0 with +wait 135 per map.
-- Read the final pose on every tic for longer than the 92-tick flower
-- cycle. Lowercase letters denote the horizontally mirrored patch.
local sequences = {
    MAPX1 = {
        [300]={"XING",2,"ABCDEFGfedcb"}, [312]={"XOKE",2,"ABCDEFedGH"},
        [800]={"XWR1",4,"ABCBAbcb"}, [802]={"XWR3",4,"ABCDBEabcdbe"},
        [801]={"XWR2",2,("A"):rep(15).."BCDEFGHI"..("J"):rep(15).."IHGFEDCB"}
    },
    MAPX4 = {
        [900]={"XHZP",4,"ABCDEFGH"}, [902]={"XWR5",3,"ABCDEFGHIJ"},
        [903]={"XWR6",3,"ABCDEFGHIJ"}
    },
    MAPX7 = {[1101]={"XLAM",2,"ABCD",FF_FULLBRIGHT}},
    MAPY0 = {[1706]={"XPHR",1,"A"}}
}
-- The monitors show the pack's private copies of SRB2's TV sprites.
for kind,sprite in pairs({[400]="XVRI",[402]="XVAT",[403]="XVFO",[404]="XVAR",
    [405]="XVWW",[406]="XVEL",[407]="XVSS",[408]="XVIV",[409]="XV1U"}) do
    sequences.MAPX1[kind] = {sprite,1,"A",0,true}
end

local map,expected,sample,failed
local function fail(kind,reason)
    if not failed then print("32X FAIL "..map.." "..kind.." tic "..leveltime.." "..reason) end
    failed = $+1
end
addHook("MapChange",function() expected = nil end)
addHook("MapLoad",function()
    map = G_BuildMapName(gamemap)
    expected,sample,failed = sequences[map],{},0
    if not expected then return end
    for mt in mapthings.iterate do
        if expected[mt.type] and not sample[mt.type] then sample[mt.type] = mt.mobj end
    end
end)
addHook("PostThinkFrame",function()
    if not expected or leveltime < 2 or leveltime > 120 then return end
    -- MobjThinker runs before SRB2 increments leveltime.
    local t = (leveltime-1)*30/TICRATE
    for kind,spec in pairs(expected) do
        local mo = sample[kind]
        if not mo or not mo.valid then fail(kind,"missing") continue end
        local sprite = spec[5] and t%6 >= 4 and "XSTV" or spec[1]
        local code = spec[3]:byte((t/spec[2])%#spec[3]+1)
        local frame = (code&31)-1 | (spec[4] or 0)
        if code >= 97 then frame = $|FF_HORIZONTALFLIP end
        if sprnames[mo.sprite] != sprite or mo.frame != frame or mo.flags2 & MF2_DONTDRAW then
            fail(kind,"expected "..sprite.." "..frame.." got "..sprnames[mo.sprite].." "..mo.frame)
        end
    end
    if leveltime == 120 then print("32X animation "..map.." failures = "..failed) end
end)
