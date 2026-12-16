-- Run without cheats or +map. SRB2 then keeps gamedata writes enabled,
-- and the runner checks that the session wrote the pack's own srb32x.dat
-- (MainCfg GameData) instead of the stock gamedata.dat.
addHook("MapLoad",function()
    if gamemap == titlemap then print("32X savedata title "..G_BuildMapName(gamemap)) end
end)
