-- MAPX1 then MAPXC, with digital music on. Pop real invincibility and
-- speed shoes monitors, end each power early and check that the level
-- song comes back, then lose the last life for the game-over music.
-- MAPXC plays the credits song. The names are the pack's music lumps,
-- which separate.lua plays when SRB2 asks for its own jingles.
local SONGS = {level="32GFZ1", inv="32INVC", shoes="32SHOE", gover="32OVER", credits="32CRED"}
local F = FRACUNIT
local failed, step, since, asked = 0, 0, 0, nil
local function check(ok,label)
    if not ok then
        failed = $+1
        print("32X FAIL jingles "..label)
    end
end
local function pop(p,kind)
    local mo = p.mo
    local box = P_SpawnMobj(mo.x+64*FixedMul(F,cos(mo.angle)),mo.y+64*FixedMul(F,sin(mo.angle)),mo.floorz,kind)
    box.target = mo
    P_KillMobj(box,mo,mo)
end
addHook("MapLoad",function() step,since,asked = 0,leveltime,nil end)
addHook("MusicChange",function(old,new)
    -- S_ChangeMusicToQueue asks again after the fade.
    -- SRB2 asks for _GOVER. A hook after separate.lua's sees the copy.
    local name = new:upper()
    if (name == "_GOVER" or name == SONGS.gover) and not asked then asked = leveltime end
end)
addHook("ThinkFrame",function()
    local p = consoleplayer
    if not p or not p.mo or gamestate != GS_LEVEL then return end
    local t, song = leveltime, S_MusicName():upper()
    local map = G_BuildMapName(gamemap)
    if map == "MAPXC" then
        if t == 5 then
            check(song == SONGS.credits,"credits music "..song)
            print("32X jingles failures = "..failed)
        end
        return
    end
    if map != "MAPX1" then return end
    local function advance(ok,label,limit)
        if ok then
            step,since = $+1,t
        elseif t-since > limit then
            check(false,label.." by "..t..", playing "..song)
            step,since = $+1,t
        end
    end
    if step == 0 then
        if t == 5 then
            check(song == SONGS.level,"level music "..song)
            pop(p,MT_INVULN_BOX)
            step,since = 1,t
        end
    elseif step == 1 then
        advance(song == SONGS.inv and p.powers[pw_invulnerability] > 1,"no invincibility music",105)
        -- P_CheckInvincibilityTimer restores the music when the power reads 1.
        if step == 2 then p.powers[pw_invulnerability] = 3 end
    elseif step == 2 then
        advance(song == SONGS.level,"no level music after invincibility",10)
        if step == 3 then pop(p,MT_SNEAKERS_BOX) end
    elseif step == 3 then
        advance(song == SONGS.shoes and p.powers[pw_sneakers] > 1,"no speed shoes music",105)
        if step == 4 then p.powers[pw_sneakers] = 3 end
    elseif step == 4 then
        advance(song == SONGS.level,"no level music after the shoes",10)
        if step == 5 then
            p.lives = 1
            P_DamageMobj(p.mo,nil,nil,1,DMG_INSTAKILL)
            check(p.lives == 0 and asked == t,"game over")
        end
    elseif step == 5 then
        -- SRB2 asks for a 1.96-second fade of the level song first
        -- (p_inter.c:2720). The cartridge waits 2 seconds and then starts
        -- the song (p_user.c:1651-1656).
        advance(song == SONGS.gover,"no game-over music",3*TICRATE)
    end
end)
