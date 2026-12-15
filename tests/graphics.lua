-- Load each campaign and special map and let the initial actors settle.
-- Check the actual selected sprite, including scenery omitted from thinkers.
local expected = {
    [200]="XGGM", [201]="XGGN", [300]="XING", [312]="XOKE", [501]="XIGN", [502]="XTPT",
    [550]="XPRY", [551]="XPRR", [555]="XYSR", [556]="XRSR",
    [558]="XSWY", [559]="XSWR", [800]="XWR1", [801]="XWR2",
    [802]="XWR3", [804]="XUS1", [805]="XUS2", [900]="XHZP",
    [902]="XWR5", [903]="XWR6", [904]="XHZT", [1101]="XLAM",
    [1102]="XSTA", [1103]="XWR4", [1117]="XANR", [1706]="XPHR"
}
addHook("PostThinkFrame",function()
    if leveltime != 12 or G_BuildMapName(gamemap) == "MAPXT" then return end
    local failed,checked = 0,0
    local name = G_BuildMapName(gamemap)
    local function fail(what)
        if not failed then print("32X FAIL "..name.." "..what) end
        failed = $+1
    end
    for mt in mapthings.iterate do
        local sprite = expected[mt.type]
        if not sprite then continue end
        local mo = mt.mobj
        if not mo or not mo.valid then
            fail("missing type "..mt.type)
        elseif sprnames[mo.sprite] != sprite then
            fail("expected "..sprite.." got "..sprnames[mo.sprite])
        end
        checked = $+1
    end
    for mo in mobjs.iterate() do
        if mo.type == MT_THZTREEBRANCH or mo.type == MT_CEZBANNER1 then
            fail("duplicate scenery")
        end
    end
    if not checked then fail("no matching objects") end
    print("32X art "..name.." checked "..checked.." failures = "..failed)
end)
