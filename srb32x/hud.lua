-- The cartridge's interface graphics have private names (art.py
-- HUD_GRAPHICS), so SRB2's own maps, menus and results keep SRB2's. On the
-- converted maps this script turns off SRB2's drawers for the title card,
-- score, time, rings, lives, special-stage counters, tab emeralds and
-- results, and draws the same layout with the cartridge's graphics. Each
-- drawer follows its SRB2 2.2.15 source, cited at its definition, for the
-- single-player and Co-op cases the converted maps allow (TypeOfLevel).
local level = x32level
local F = FRACUNIT
local MAXSCORE = 99999990
-- SRB2 Lua treats zero as false. Return a boolean for bit tests.
local function has(a,b) return a & b != 0 end

-- g_game.c G_IsSpecialStage, which Lua offers only in a level.
local function isSpecial(map)
    if modeattacking == ATTACKING_RECORD then return false end
    return (map >= sstage_start and map <= sstage_end) or (map >= smpstage_start and map <= smpstage_end)
end

-- The players in the game. players.iterate works only in a level.
local function ingame()
    local list = {}
    for n = 0,#players-1 do
        if players[n] then list[#list+1] = players[n] end
    end
    return ipairs(list)
end

-- Lua's >> is a logical shift and its / and % truncate, like C's.
local function floordiv(a,b)
    local q = a/b
    if q*b != a and (a < 0) != (b < 0) then q = $-1 end
    return q
end

local function active(map)
    local kind = level.which(map)
    return (kind == "act" or kind == "stage") and (not multiplayer or gametype == GT_COOP)
end

-- SRB2's drawers for these items stay off while a converted map runs.
-- An item another script turned off stays off and is left to that script.
local items = {"stagetitle","score","time","rings","lives","nightsrings","coopemeralds",
    "intermissiontally","intermissiontitletext","intermissionemeralds"}
local disabled
local function switch(map)
    if isdedicatedserver then return end
    if active(map) then
        if disabled then return end
        disabled = {}
        for _,item in ipairs(items) do
            if hud.enabled(item) then
                hud.disable(item)
                disabled[item] = true
            end
        end
    elseif disabled then
        for _,item in ipairs(items) do
            if disabled[item] then hud.enable(item) end
        end
        disabled = nil
    end
end
local function interEnabled()
    return disabled and (disabled.intermissiontally or disabled.intermissiontitletext
        or disabled.intermissionemeralds)
end
-- MapChange names the next map before its title card starts.
addHook("MapChange",switch)
addHook("MapLoad",switch)
addHook("PreThinkFrame",function() switch() end)

-- Patches by name, falling back to SRB2's for what the cartridge lacks.
local cache = {}
addHook("AddonLoaded",function() cache = {} end)
local function patch(v,name,fallback)
    local key = name..(fallback or "")
    local p = cache[key]
    -- SRB2 unloads its own tally patches, including YB_GUARD, when
    -- the intermission ends. A later boss needs a fresh handle.
    if p == nil or (p and not p.valid) then
        if v.patchExists(name) then p = v.cachePatch(name)
        elseif fallback and v.patchExists(fallback) then p = v.cachePatch(fallback)
        else p = false end
        cache[key] = p
    end
    return p or nil
end

-- The level-title font (hu_stuff.c lt_font): the cartridge's glyphs, then
-- SRB2's, then a 16-pixel space, as V_DrawFontStringAtFixed and
-- V_FontStringWidth (v_video.c) treat a missing glyph.
local function glyph(v,c)
    if c < 22 or c > 126 then return nil end
    return patch(v,string.format("X32F%03d",c),string.format("LTFNT%03d",c))
end
local function upper(c) return (c >= 97 and c <= 122) and c-32 or c end
local function titleWidth(v,str,lower)
    local w,line = 0,0
    for i = 1,#str do
        local c = str:byte(i)
        if c == 10 then
            if line < w then line = w end
            w = 0
        elseif c < 128 then
            local g = glyph(v,lower and c or upper(c))
            w = $+(g and g.width or 16)
        end
    end
    return max(line,w)
end
local function titleHeight(v,str)
    local h,result = 0,0
    for i = 1,#str do
        local c = str:byte(i)
        local g = c < 128 and glyph(v,upper(c))
        if g then
            if g.height > h then h = g.height end
        elseif c == 10 then
            result,h = $+16,0
        end
    end
    return result+h
end
-- V_DrawLevelTitle: lowercase allowed, color codes from the string.
local function drawTitle(v,x,y,flags,str)
    local cx,colors = x,0
    for i = 1,#str do
        local c = str:byte(i)
        if c >= 128 then
            colors = ((c & 127) << V_CHARCOLORSHIFT) & V_CHARCOLORMASK
        elseif c == 10 then
            cx,y = x,$+16
        else
            local g = glyph(v,c)
            if g then
                v.draw(cx,y,g,flags,v.getStringColormap(colors))
                cx = $+g.width
            else
                cx = $+16
            end
        end
    end
end
local function actPatch(v,n) return patch(v,string.format("X32TTL%02d",n),string.format("TTL%02d",n)) end
local function actWidth(v,num)
    if num == 0 then return actPatch(v,0).width end
    local w = 0
    while num > 0 and num <= 99 do
        w = $+actPatch(v,num%10).width
        num = $/10
    end
    return w
end
-- V_DrawLevelActNum
local function drawAct(v,x,y,flags,num)
    if num > 99 then return end
    while num > 0 do
        if num > 9 then
            v.draw(x+actWidth(v,num)-actWidth(v,num%10),y,actPatch(v,num%10),flags)
        else
            v.draw(x,y,actPatch(v,num),flags)
        end
        num = $/10
    end
end
level.titleWidth = titleWidth

-- V_DrawTallNum and V_DrawPaddedTallNum with the cartridge's digits.
local function tallNum(v,x,y,flags,num,digits)
    local w = patch(v,"X32NUM0").width
    if has(flags,V_NOSCALESTART|V_NOSCALEPATCH) then w = $*v.dupx() end
    local neg = not digits and num < 0
    if num < 0 then num = -num end
    repeat
        x = $-w
        v.draw(x,y,patch(v,"X32NUM"..num%10),flags)
        num = $/10
        if digits then digits = $-1 end
    until (digits and digits <= 0) or (not digits and num == 0)
    if neg then v.draw(x-w,y,patch(v,"X32MINUS"),flags) end
end
-- st_stuff.c ST_DrawPatchFromHud, ST_DrawNumFromHud, ST_DrawPadNumFromHud
local function hudPatch(v,h,p,flags)
    local info = hudinfo[h]
    v.draw(info.x,info.y,p,info.f|V_PERPLAYER|flags)
end
local function hudNum(v,h,num,flags,digits)
    local info = hudinfo[h]
    tallNum(v,info.x,info.y,info.f|V_PERPLAYER|flags,num,digits)
end
local timerres = CV_FindVar("timerres")

-- Title card: st_stuff.c ST_startTitleCard, ST_runTitleCard and
-- ST_drawTitleCard. The hook gets lt_ticker. With SRB2's drawer off, SRB2
-- skips the drawer's step that holds lt_ticker to one more than at the
-- last draw, as after a long load, so the card follows SRB2's own from the
-- runs and draws since it started. d_main.c D_Display also steps lt_ticker
-- back by one before the level's wipe.
local card
local function cardState(ticker,endtime,zigwidth)
    if not card or ticker < card.real-1 or card.endtime != endtime or card.zigwidth != zigwidth then
        card = {real=0,ticker=0,last=0,exit=0,scroll=320*F,zigzag=-zigwidth*F,mom=0,
            endtime=endtime,zigwidth=zigwidth}
    end
    local c = card
    if ticker == c.real-1 then
        c.ticker = $-1
        c.last = c.ticker
    end
    while c.real < ticker do
        if c.exit == 0 then
            if abs(c.scroll) > F then c.scroll = $-floordiv(c.scroll,4) else c.scroll = 0 end
            if abs(c.zigzag) > F then c.zigzag = $-floordiv(c.zigzag,4) else c.zigzag = 0 end
        else
            c.mom = $-6*F
            if c.scroll > -320*F*2 then c.scroll = $+c.mom end
            if c.zigzag > -zigwidth*F then c.zigzag = $+c.mom end
        end
        c.real,c.ticker = $1+1,$2+1
        c.exit = max(c.ticker-endtime,0)
    end
    c.real = ticker
    if c.ticker >= endtime+TICRATE then return end
    if c.ticker-c.last > 1 then c.ticker = c.last+1 end
    c.last = c.ticker
    return c
end
addHook("MapChange",function() card = nil end)

-- The menu groups acts by their 32X-prefixed names. Keep the cartridge
-- names and separate Zone line on the in-game cards.
local function cardTitle(info)
    if info.x32map == "act" then return info.lvlttl:sub(5),"Zone" end
    return info.lvlttl,""
end

hud.add(function(v,p,ticker,endtime)
    if not disabled or not disabled.stagetitle or not active() then return end
    local info = mapheaderinfo[gamemap]
    local warning = has(info.levelflags,LF_WARNINGTITLE)
    local actpat = patch(v,warning and "X32ACTRD" or "X32ACTBL")
    local zigzag = patch(v,warning and "X32ZIGRD" or "X32ZIGBL")
    local zztext = patch(v,warning and "X32ZZRD" or "X32ZZBL")
    local c = cardState(ticker,endtime-TICRATE,zigzag.width)
    if not c then return end
    ticker = c.ticker
    local lvlttl,zone = cardTitle(info)
    local subttl,actnum = info.subttl,info.actnum
    local ttlscroll = floordiv(c.scroll,F)
    local colornum = consoleplayer and consoleplayer.skincolor
    if not colornum or colornum == 0 then colornum = CV_FindVar("color").value end
    local colormap = v.getColormap(TC_DEFAULT,colornum)

    local lvlttlx = 160-titleWidth(v,lvlttl,true)/2
    if actnum > 0 then lvlttlx = $-actWidth(v,actnum) end
    local numx = lvlttlx+titleWidth(v,lvlttl,true)
    local zonex = numx-titleWidth(v,"Zone",true)
    numx = $+1
    if lvlttlx < 0 then lvlttlx = 0 end

    if not splitscreen or p == displayplayer then
        local zx,flags = floordiv(c.zigzag,F),V_SNAPTOTOP|V_SNAPTOLEFT
        v.draw(zx,(-ticker)%zigzag.height,zigzag,flags,colormap)
        v.draw(zx,(zigzag.height-ticker)%zigzag.height,zigzag,flags,colormap)
        v.draw(zx,(-zztext.height+ticker)%zztext.height,zztext,flags,colormap)
        v.draw(zx,ticker%zztext.height,zztext,flags,colormap)
    end
    if actnum > 0 then
        if not splitscreen then
            local x = numx+ttlscroll
            if actnum > 9 then x = $+actWidth(v,actnum)/4 end
            v.draw(x,104-ttlscroll,actpat,0,colormap)
        end
        drawAct(v,numx+ttlscroll,104,V_PERPLAYER,actnum)
    end
    drawTitle(v,lvlttlx-ttlscroll,80,V_PERPLAYER,lvlttl)
    if zone != "" then drawTitle(v,zonex+ttlscroll,104,V_PERPLAYER,zone) end
    v.drawString(160-ttlscroll,135,subttl,V_PERPLAYER|V_ALLOWLOWERCASE,"center")
end,"titlecard")

-- st_stuff.c ST_drawScore, ST_drawTime and ST_drawRings.
local function drawScore(v,p)
    hudPatch(v,HUD_SCORE,patch(v,"X32SCORE"),V_HUDTRANS)
    hudNum(v,HUD_SCORENUM,p.score,V_HUDTRANS)
end
local function drawTime(v,p)
    local tics = p.realtime
    hudPatch(v,HUD_TIME,patch(v,"X32TIME"),V_HUDTRANS)
    if timerres.value == 3 then
        hudNum(v,HUD_SECONDS,tics,V_HUDTRANS)
        return
    end
    hudNum(v,HUD_MINUTES,G_TicsToMinutes(tics,true),V_HUDTRANS)
    hudPatch(v,HUD_TIMECOLON,patch(v,"X32COLON"),V_HUDTRANS)
    hudNum(v,HUD_SECONDS,G_TicsToSeconds(tics),V_HUDTRANS,2)
    if timerres.value == 1 or timerres.value == 2 or modeattacking or marathonmode then
        hudPatch(v,HUD_TIMETICCOLON,patch(v,"X32PERIO"),V_HUDTRANS)
        hudNum(v,HUD_TICS,G_TicsToCentiseconds(tics),V_HUDTRANS,2)
    end
end
local function drawRings(v,p)
    local trans = p.spectator and V_HUDTRANSHALF or V_HUDTRANS
    local red = not p.spectator and p.rings <= 0 and has(leveltime/5,1)
    hudPatch(v,HUD_RINGS,patch(v,red and "X32RRING" or "X32RINGS"),trans)
    local num = p.rings
    if p.rings < 0 or p.spectator or p.playerstate == PST_REBORN then num = 0 end
    hudNum(v,timerres.value == 2 and HUD_RINGSNUMTICS or HUD_RINGSNUM,num,V_PERPLAYER|trans)
end

-- st_stuff.c ST_drawLivesArea and ST_LoadFaceGraphics, for Co-op.
local function face(v,skin,super)
    local frames = skins[skin].sprites[SPR2_XTRA].numframes
    if frames == 0 then return patch(v,"MISSING") end
    return v.getSprite2Patch(skin,SPR2_XTRA,super,0)
end
local function drawLives(v,p)
    if p.skincolor == 0 then return end
    local info = hudinfo[HUD_LIVES]
    local x,y,f = info.x,info.y,info.f|V_PERPLAYER
    v.drawScaled(x*F,y*F,F/2,patch(v,"STLIVEBK"),f|V_HUDTRANS)
    if p.spectator then
        v.drawScaled(x*F,y*F,F/2,face(v,p.skin,false),f|V_HUDTRANSHALF,v.getColormap(p.skin,SKINCOLOR_CLOUDY))
    elseif p.mo and p.mo.valid and p.mo.color != 0 then
        local super = p.powers[pw_super] != 0 and not has(p.charflags,SF_NOSUPERSPRITES)
        local pic = face(v,p.skin,super)
        v.drawScaled(x*F,y*F,F/2,pic,f|V_HUDTRANS,v.getColormap(p.skin,p.mo.color))
        if CV_FindVar("translucenthud").value == 10 and p.powers[pw_super] == 1 and p.mo.tracer then
            local trans = (p.mo.tracer.frame & FF_TRANSMASK) >> FF_TRANSSHIFT
            if trans < 10 then
                v.drawScaled(x*F,y*F,F/2,pic,f|(trans << V_ALPHASHIFT),v.getColormap(p.skin,p.mo.tracer.color))
            end
        end
    elseif p.skincolor != 0 then
        v.drawScaled(x*F,y*F,F/2,face(v,p.skin,false),f|V_HUDTRANS,v.getColormap(p.skin,p.skincolor))
    end
    local colmap = V_YELLOWMAP
    if metalrecording then
        if has((2*leveltime)/TICRATE,1) then
            v.drawString(x+58,y+8,"REC",f|V_REDMAP|V_HUDTRANS,"right")
        end
    elseif p.spectator then
        colmap = V_GRAYMAP
    else
        local count,lit = -1,false
        if G_GametypeUsesLives() then
            local cooplives = CV_FindVar("cooplives").value
            if (netgame or multiplayer) and G_GametypeUsesCoopLives() and cooplives == 3 then
                count,lit = 0,p.lives > 0
                for _,q in ingame() do
                    if q.lives >= 1 then
                        if q.lives > 1 then lit = true end
                        if q.lives == INFLIVES then count = INFLIVES break
                        elseif count < 99 then count = $+q.lives end
                    end
                end
            else
                count = ((netgame or multiplayer) and G_GametypeUsesCoopLives() and cooplives == 0) and INFLIVES or p.lives
                lit = true
            end
        elseif G_PlatformGametype() and not has(gametyperules,GTR_LIVES) then
            count,lit = INFLIVES,true
        end
        if count != -1 then
            v.draw(x+22,y+10,patch(v,"X32LIVEX"),f|V_HUDTRANS)
            if count == INFLIVES then
                v.drawString(x+50,y+8,"\x16",f|V_HUDTRANS)
            else
                if p.playerstate == PST_DEAD and not p.spectator and (count != 0 or p.deadtimer < 2*TICRATE)
                and not has(p.pflags,PF_FINISHED) then
                    count = $+1
                end
                if count > 99 then count = 99 end
                v.drawString(x+58,y+8,tostring(count),f|(lit and V_HUDTRANS or V_HUDTRANSHALF),"right")
            end
        end
    end
    colmap = $|V_HUDTRANS|f
    local name = skins[p.skin].hudname
    if #name <= 5 then
        v.drawString(x+58,y,name,colmap,"right")
    elseif v.stringWidth(name,colmap,"normal") <= 48 then
        v.drawString(x+18,y,name,colmap)
    elseif v.stringWidth(name,colmap,"thin") <= 40 then
        v.drawString(x+58,y,name,colmap,"thin-right")
    else
        v.drawString(x+18,y,name,colmap,"thin")
    end
end

-- p_user.c P_GetNextEmerald, with its smpstage test as written.
local function nextEmerald()
    if gamemap >= sstage_start and gamemap <= sstage_end then return (gamemap-sstage_start) & 255 end
    if gamemap >= smpstage_start or gamemap <= smpstage_end then return (gamemap-smpstage_start) & 255 end
    return 0
end
local function emerald(v,i) return patch(v,"X32CHAO"..(i+1),"CHAOS"..(i+1)) end

-- p_mobj.c P_SpawnMobj and P_SetupSpawnedMapThing count the rings a
-- special stage holds (nummaprings), from p_setup.c P_LevelInitStuff.
local maprings = -1
local loading = true
addHook("NetVars",function(net) maprings, loading = net(maprings), net(loading) end)
addHook("MapChange",function() loading = true end)
addHook("MapLoad",function()
    local info = mapheaderinfo[gamemap]
    maprings = ((netgame or multiplayer) and not isSpecial(gamemap)) and -1 or info.startrings
    for mo in mobjs.iterate() do
        if mo.type == MT_NIGHTSDRONE then maprings = -1 break end
        if maprings >= 0 then
            if mo.type == MT_RING or mo.type == MT_COIN or mo.type == MT_NIGHTSSTAR then
                maprings = $+1
            elseif mo.type == MT_RING_BOX and mo.spawnpoint then
                maprings = $+10
            end
        end
    end
    loading = false
end)
addHook("MobjSpawn",function(mo)
    if loading or maprings < 0 then return end
    if mo.type == MT_NIGHTSDRONE then maprings = -1
    elseif mo.type == MT_RING or mo.type == MT_COIN or mo.type == MT_NIGHTSSTAR then maprings = $+1 end
end)

-- st_stuff.c ST_drawNiGHTSHUD, the hud_nightsspheres part.
local function drawStage(v,p)
    local old = isSpecial(gamemap) and not has(maptol,TOL_NIGHTS)
    local tl = V_PERPLAYER|V_SNAPTOTOP|V_SNAPTOLEFT|V_HUDTRANS
    local tr = V_PERPLAYER|V_SNAPTOTOP|V_SNAPTORIGHT|V_HUDTRANS
    local bracket = patch(v,"X32BRACK")
    local function arrow(i) return patch(v,"X32ARRO"..(i+1)) end
    v.draw(16,8,bracket,tl)
    if isSpecial(gamemap) then
        local bonus = p.bonustime and has(leveltime,4) and has(states[S_BLUESPHEREBONUS].frame,FF_ANIMATE)
        v.draw(24,16,bonus and patch(v,"NSSBON") or patch(v,"X32SSHUD"),tl)
    else
        v.draw(24,16,patch(v,(p.bonustime and "NBON" or "NHUD")..((leveltime/2)%12+1)),tl)
    end
    local spheres,rings = 0,0
    if isSpecial(gamemap) then
        for _,q in ingame() do spheres,rings = $1+q.spheres,$2+q.rings end
    else
        spheres,rings = p.spheres,p.spheres
    end
    local needed = mapheaderinfo[gamemap].ssspheres
    local capsule = p.capsule
    if capsule and capsule.valid then
        local whole = capsule.spawnpoint.args[1]
        v.draw(72,8,bracket,tl)
        v.draw(74,12,patch(v,"MINICAPS"),tl)
        if capsule.reactiontime != 0 then
            for r = 0,4 do
                v.draw(230-7*r,144,patch(v,"REDSTAT"),V_PERPLAYER|V_HUDTRANS)
                v.draw(188-7*r,144,patch(v,"ORNGSTAT"),V_PERPLAYER|V_HUDTRANS)
                v.draw(146-7*r,144,patch(v,"YELSTAT"),V_PERPLAYER|V_HUDTRANS)
                v.draw(104-7*r,144,patch(v,"BYELSTAT"),V_PERPLAYER|V_HUDTRANS)
            end
            local amount = (whole-capsule.health)*20/whole
            for r = amount,1,-1 do
                local t = r
                if r > 15 then t = $+1 end
                if r > 10 then t = $+1 end
                if r > 5 then t = $+1 end
                v.draw(69+7*t,144,patch(v,"BLUESTAT"),V_PERPLAYER|V_HUDTRANS)
            end
        else
            v.draw(15,42,patch(v,"CAPSBAR"),tl)
            local amount = (whole-capsule.health)*88/whole
            for i = 0,min(amount,88)-1 do v.draw(16+i,43,patch(v,"CAPSFILL"),tl) end
        end
        if spheres >= capsule.health then
            v.draw(40,13,patch(v,"NREDAR"..(leveltime%8+1)),tl)
        else
            v.draw(40,13,arrow((leveltime/2)%8),tl)
        end
    elseif old and spheres < needed then
        local em = nextEmerald()
        v.draw(72,8,bracket,tl)
        if em <= 7 then v.draw(80,16,emerald(v,em),tl) end
        v.draw(40,13,arrow((leveltime/2)%8),tl)
        v.draw(15,42,patch(v,"CAPSBAR"),tl)
        local amount = spheres*88/needed
        for i = 0,min(amount,88)-1 do v.draw(16+i,43,patch(v,"CAPSFILL"),tl) end
    else
        v.draw(40,13,arrow(8),tl)
    end
    if old then
        spheres = max(needed-spheres,0)
        if maprings > 0 then rings = max(maprings-rings,0) end
        v.draw(272,8,bracket,tr)
        v.draw(280,17,patch(v,"X32NRNG1"),tr)
        v.draw(280,13,arrow(8),V_FLIP|tr)
        tallNum(v,272,19,tr,rings)
    end
    if spheres >= 100 then
        tallNum(v,spheres >= 1000 and 76 or 72,19,tl,spheres)
    else
        tallNum(v,68,19,tl,spheres)
    end
end

-- st_stuff.c ST_overlayDrawer. The game hook runs only where SRB2 draws
-- these (hu_showscores in netgames).
hud.add(function(v,p)
    if not disabled or not active() then return end
    if has(maptol,TOL_NIGHTS) or isSpecial(gamemap) then
        if disabled.nightsrings then drawStage(v,p) end
        return
    end
    if disabled.score then drawScore(v,p) end
    if disabled.time then drawTime(v,p) end
    if disabled.rings then drawRings(v,p) end
    if disabled.lives and not modeattacking then drawLives(v,p) end
end,"game")

-- hu_stuff.c HU_DrawCoopOverlay, the emeralds on the single-player tab
-- screen.
local tabspots = {{-8,-32},{16,-16},{16,16},{-8,32},{-32,16},{-32,-16},{-8,0}}
hud.add(function(v)
    if not disabled or not disabled.coopemeralds or not active() or netgame or multiplayer then return end
    for i,spot in ipairs(tabspots) do
        if has(emeralds,1 << (i-1)) then v.draw(160+spot[1],200/3+spot[2],emerald(v,i-1),0) end
    end
end,"scores")

-- Results: y_inter.c Y_StartIntermission, Y_AwardCoopBonuses,
-- Y_AwardSpecialStageBonus, Y_Ticker and Y_IntermissionDrawer for int_coop
-- and int_spec. SRB2 still runs its own tally, sounds and timing. The
-- last gameplay tic supplies the starting totals even when bonuses cap the score.
local before
addHook("PostThinkFrame",function()
    local p = consoleplayer
    if not p or gamestate != GS_LEVEL then return end
    before = {map=gamemap,score=p.score,recordscore=p.recordscore,token=token}
end)

local inter
addHook("MapChange",function() before,inter = nil,nil end)
addHook("ThinkFrame",function() inter = nil end)

local function setTime(p,failed)
    if failed then return 0 end
    local secs = p.realtime/TICRATE
    for _,step in ipairs({{30,50000},{60,10000},{90,5000},{120,4000},{180,3000},{240,2000},
        {300,1000},{360,500},{420,400},{480,300},{540,200},{600,100}}) do
        if secs < step[1] then return step[2] end
    end
    return 0
end
local function setGuard(p,failed)
    if failed then return 0 end
    return ({[0]=10000,5000,1000,500,100})[p.timeshit] or 0
end
local function realname(p) return skins[p.skin].realname end
-- y_inter.c Y_SetPerfectBonus, from the rest of what the tally added, or
-- from the shared ring total if this client missed the last tic.
local function perfectBonus(gained,others,rings)
    if gained != nil then return gained >= others+50000 and 50000 or 0 end
    return (rings > 0 and maprings != -1 and rings >= maprings) and 50000 or 0
end

local function startIntermission(failed)
    local p = consoleplayer
    local info = mapheaderinfo[gamemap]
    local spec = isSpecial(gamemap)
    local i = {spec=spec,tic=-1,endtic=-1,done=-1,failed=failed}
    local gained
    if before and before.map == gamemap then
        -- Either counter may saturate independently.
        i.score = before.score
        if p.score < MAXSCORE then gained = p.score-before.score
        elseif p.recordscore < MAXSCORE then gained = p.recordscore-before.recordscore end
        i.gottoken = before.token > 0 and token == before.token-1 and emeralds & 127 != 127
    end
    local inactive = p.lives < 1 or p.bot == BOT_2PAI or p.bot == BOT_2PHUMAN
    local rings = 0
    for _,q in ingame() do rings = $+q.rings end
    if not spec then
        local kind = info.bonustype+1
        if inactive then kind = 0 end
        local list = {}
        local finished = has(p.pflags,PF_FINISHED)
        if finished and kind >= 1 and kind <= 3 then
            local first = kind == 1 and {"X32YBTIM",setTime(p,failed)} or {"YB_GUARD",setGuard(p,failed)}
            list[2] = first
            list[3] = {"X32YBRIN",max(0,p.rings*100)}
            if kind != 2 then
                local perfect = perfectBonus(gained,first[2]+list[3][2],rings)
                if perfect > 0 then list[4] = {"X32YBPER",perfect} end
            end
        elseif finished and kind >= 4 then
            list[2] = kind == 4 and {"YB_NIGHT",p.totalmarescore} or {"YB_LINK",max(0,(p.maxlink-1)*100)}
            list[3] = {"YB_LAP",max(0,p.totalmarebonuslap*1000)}
        end
        local sum = 0
        for n = 1,4 do
            if list[n] then list[n] = {list[n][1],list[n][2],true} sum = $+list[n][2]
            else list[n] = {nil,0,false} end
        end
        i.bonuses = list
        if i.score == nil then i.score = max(0,p.score-sum) end
        i.total = 0
        if finished then
            if before and before.map == gamemap then i.total = before.recordscore
            else i.total = max(0,p.recordscore-sum) end
        end
        i.tics = p.realtime
        i.actnum = info.actnum
        if failed then
            i.passed1,i.passed2 = cardTitle(info)
        elseif #realname(p) > 13 then
            i.passed1,i.passed2 = "you got",info.actnum != 0 and "through act" or "through the act"
        elseif #realname(p) > 8 then
            i.passed1,i.passed2 = realname(p),info.actnum != 0 and "passed act" or "passed the act"
        else
            i.passed1,i.passed2 = realname(p).." got",info.actnum != 0 and "through act" or "through the act"
        end
    else
        local list
        if inactive then
            list = {{nil,0,false},{nil,0,false}}
        elseif has(maptol,TOL_NIGHTS) then
            list = {{"YB_NIGHT",p.totalmarescore,true},{nil,0,false}}
        else
            local ring = max(0,rings*100)
            local perfect = perfectBonus(gained,ring,rings)
            list = {{"X32YBRIN",ring,true},{"X32YBPER",perfect > 0 and perfect or 0,perfect > 0}}
        end
        i.bonuses = list
        if i.score == nil then i.score = max(0,p.score-list[1][2]-list[2][2]) end
        i.continues = min(p.continues,8)|(p.gotcontinue and 128 or 0)
        i.skin,i.color = p.skin,p.skincolor
        i.passed3,i.passed4 = "",""
        if failed then
            i.passed1,i.passed2 = "","Special Stage"
        elseif emeralds & 127 == 127 then
            i.passed1,i.passed2 = realname(p),"got them all!"
            if has(p.charflags,SF_SUPER) then
                i.passed3 = "can now become"
                i.passed4 = #skins[p.skin].supername > 20 and "their super form" or skins[p.skin].supername
            end
        else
            i.passed1 = #realname(p) <= 11 and realname(p).." got" or "You got"
            i.passed2 = nextEmerald() > 6 and "a Chaos Emerald?" or "a Chaos Emerald"
        end
        i.emeraldy,i.momy,i.bounces = -40,20,0
        i.animate = 0
    end
    inter = i
end

-- The line positions, which need the font's widths.
local function place(v,i)
    if i.x1 then return end
    local info = mapheaderinfo[gamemap]
    local function w(str) return titleWidth(v,str,true) end
    if i.spec then
        i.x1,i.x2,i.x3,i.x4 = (320-w(i.passed1))/2,(320-w(i.passed2))/2,(320-w(i.passed3))/2,(320-w(i.passed4))/2
        return
    end
    if info.actnum != 0 then
        i.x1,i.x2 = 62+(176-w(i.passed1))/2,62+(176-w(i.passed2))/2
    else
        i.x1,i.x2 = (320-w(i.passed1))/2,(320-w(i.passed2))/2
    end
    if i.failed and i.passed2 != "" then
        i.x2 = i.x1+w(i.passed1)-w(i.passed2)
    end
end

-- The intermission thinker runs before SRB2's Y_Ticker counts the tic.
addHook("IntermissionThinker",function(failed)
    if not consoleplayer or not interEnabled() or not active() then return end
    if not inter then startIntermission(failed) end
    local i = inter
    i.tic = $+1
    if i.endtic != -1 then return end
    local skip = marathonmode and true or false
    if not i.spec then
        if i.tic < TICRATE then return end
        for _,q in ingame() do if has(q.cmd.buttons,BT_SPIN) then skip = true end end
        local any = false
        for n = 1,4 do
            local b = i.bonuses[n]
            if b[2] != 0 then
                b[2] = $-222
                i.total,i.score = $1+222,$2+222
                if b[2] < 0 or skip then
                    i.score,i.total = $1+b[2],$2+b[2]
                    b[2] = 0
                end
                if i.score > MAXSCORE then i.score = MAXSCORE end
                if b[2] > 0 then any = true end
            end
        end
        if not any then
            i.done = i.tic
            i.endtic = i.tic+3*TICRATE
        end
        return
    end
    -- The emerald bounce SRB2 skips while hud_intermissionemeralds is off.
    if disabled.intermissionemeralds then
        if i.tic <= 1 then
            i.bounces,i.momy,i.emeraldy = 0,20,-40
        elseif nextEmerald() < 7 then
            if not failed then
                if i.bounces < 3 then
                    i.momy = $+1
                    i.emeraldy = $+i.momy
                    if i.emeraldy > 74 then
                        S_StartSound(nil,level.sound(sfx_tink))
                        i.bounces = $+1
                        i.momy = -(i.momy/2)
                        i.emeraldy = 74
                    end
                end
            else
                if i.emeraldy < (i.screenh or 200)+16 then
                    i.momy = $+1
                    i.emeraldy = $+i.momy
                end
                if i.bounces < 1 and i.emeraldy > 74 then
                    S_StartSound(nil,level.sound(sfx_shldls))
                    i.bounces = $+1
                    i.momy = -(i.momy/2)
                    i.emeraldy = 74
                end
            end
        end
    end
    if i.tic < 2*TICRATE then return end
    local super = false
    for _,q in ingame() do
        if has(q.cmd.buttons,BT_SPIN) then skip = true end
        if has(q.charflags,SF_SUPER) then super = true end
    end
    local all7 = emeralds & 127 == 127
    local stay = has(i.continues,128) or (super and all7)
    if i.done != -1 and stay then
        if i.tic-i.done > 3*TICRATE/2 then i.endtic = i.tic+4*TICRATE end
        return
    end
    local any = false
    for n = 1,2 do
        local b = i.bonuses[n]
        if b[2] != 0 then
            b[2] = $-222
            i.score = $+222
            if b[2] < 0 or skip then
                i.score = $+b[2]
                b[2] = 0
            end
            if i.score > MAXSCORE then i.score = MAXSCORE end
            if b[2] > 0 then any = true end
        end
    end
    if not any then
        i.done = i.tic
        if not stay then i.endtic = i.tic+4*TICRATE end
    end
end)

-- y_inter.c Y_IntermissionTokenDrawer
local function drawToken(v,i)
    local em = 0
    while has(emeralds,1 << em) do
        em = $+1
        if em == 7 then return end
    end
    local icon = patch(v,"TOKNICON")
    local offs,lowy,temp = 0,200-40,icon.height/2
    if i.done != -1 then
        offs = (i.tic-i.done)*2
        if offs > 10 then offs = 8 end
    end
    v.drawScaled(32*F,(lowy-1)*F,F/2,patch(v,"EMBOX"..(em+1)),0)
    local y = (lowy+offs+1)-(temp+(token+1)*8)
    for _ = 1,token do
        if y >= -temp then v.drawScaled(32*F,y*F,F/2,icon,0) end
        y = $+8
    end
    y = $+(offs*(temp-1)/8)
    local calc = (lowy-y)*2
    if calc > 0 then v.drawCropped(32*F,y*F,F/2,F/2,icon,0,nil,0,0,icon.width*F,calc*F) end
end

-- v_video.c V_DrawContinueIcon
local function continueIcon(v,x,y,skin,color)
    if skin >= 0 and skin < #skins and skins[skin].sprites[SPR2_XTRA].numframes > 2 then
        v.draw(x,y,v.getSprite2Patch(skin,SPR2_XTRA,false,2),0,v.getColormap(skin,color))
    else
        v.draw(x-10,y-14,patch(v,"CONTINS"),0)
    end
end

local function drawCoop(v,i)
    if disabled.intermissiontally then
        if i.gottoken then drawToken(v,i) end
        if not splitscreen then
            hudPatch(v,HUD_SCORE,patch(v,"X32SCORE"),0)
            hudNum(v,HUD_SCORENUM,i.score,0)
            hudPatch(v,HUD_TIME,patch(v,"X32TIME"),0)
            if timerres.value == 3 then
                hudNum(v,HUD_SECONDS,i.tics,0)
            else
                hudNum(v,HUD_MINUTES,G_TicsToMinutes(i.tics,true),0)
                hudPatch(v,HUD_TIMECOLON,patch(v,"X32COLON"),0)
                hudNum(v,HUD_SECONDS,G_TicsToSeconds(i.tics),0,2)
                if timerres.value == 1 or timerres.value == 2 or modeattacking or marathonmode then
                    hudPatch(v,HUD_TIMETICCOLON,patch(v,"X32PERIO"),0)
                    hudNum(v,HUD_TICS,G_TicsToCentiseconds(i.tics),0,2)
                end
            end
        end
    end
    if disabled.intermissiontitletext then
        drawTitle(v,i.x1,49,0,i.passed1)
        local h = titleHeight(v,i.passed2)
        drawTitle(v,i.x2,49+h+2,0,i.passed2)
        if i.actnum != 0 then drawAct(v,244,42+h,0,i.actnum) end
    end
    if disabled.intermissiontally then
        local y = 150
        local step = 3*patch(v,"X32NUM0").height/2+1
        v.draw(152,y,patch(v,"X32YBTOT"),0)
        tallNum(v,320-68,y+1,0,i.total)
        y = $-step
        for n = 4,1,-1 do
            local b = i.bonuses[n]
            if b[3] then
                v.draw(152,y,patch(v,b[1]),0)
                tallNum(v,320-68,y+1,0,b[2])
            end
            y = $-step
        end
    end
end

local function drawSpec(v,i)
    if disabled.intermissiontally and i.gottoken then drawToken(v,i) end
    local x = {0,0,0,0,0,0}
    local section = 0
    if i.tic <= 2*TICRATE then
        i.animate = 0
    elseif i.animate == 0 and i.bonuses[1][2] == 0 and i.bonuses[2][2] == 0 and i.passed3 != "" then
        i.animate = i.tic+TICRATE
    end
    if i.animate != 0 and i.tic >= i.animate then
        local adjust = (v.width()/v.dupx())>>3
        local t = i.tic-i.animate
        if t <= 16 then
            for n = 1,6 do x[n] = -((t-2*(n-1))*adjust) end
            for n = 2,6 do if x[n] > 0 then x[n] = 0 end end
        elseif t < 34 then
            section = 1
            for n = 1,6 do x[n] = (24+2*(n-1)-t)*adjust end
            for n = 1,5 do if x[n] < 0 then x[n] = 0 end end
        else
            section = 1
        end
    end
    if section == 1 then
        if disabled.intermissiontitletext then
            local y = 8
            drawTitle(v,i.x1+x[1],y,0,i.passed1)
            y = $+titleHeight(v,i.passed3)+2
            drawTitle(v,i.x3+x[2],y,0,i.passed3)
            y = $+titleHeight(v,i.passed4)+2
            drawTitle(v,i.x4+x[3],y,0,i.passed4)
            y = 108
            for n,text in ipairs({"\x82".."50 rings, no shield","\x82".."press ".."\x80".."spin",
                "\x82".."mid-".."\x80".."jump"}) do
                if n > 1 then y = $+titleHeight(v,text)+2 end
                drawTitle(v,160+x[n+3]-titleWidth(v,text,true)/2,y,0,text)
            end
        end
    else
        local yoff = 0
        if disabled.intermissiontitletext then
            if i.passed1 != "" then
                local y = 24
                drawTitle(v,i.x1+x[1],y,0,i.passed1)
                y = $+titleHeight(v,i.passed2)+2
                drawTitle(v,i.x2+x[2],y,0,i.passed2)
            else
                drawTitle(v,i.x2+x[1],24+titleHeight(v,i.passed2)/2+2,0,i.passed2)
            end
        end
        if disabled.intermissiontally then
            local b1,b2 = i.bonuses[1],i.bonuses[2]
            if b1[1] then v.draw(152+x[3],108,patch(v,b1[1]),0) end
            tallNum(v,320+x[3]-68,109,0,b1[2])
            if b2[3] then
                v.draw(152+x[4],124,patch(v,b2[1]),0)
                tallNum(v,320+x[4]-68,125,0,b2[2])
                yoff = 16
                x[4],x[5] = x[5],x[6]
            end
            v.draw(152+x[4],124+yoff,patch(v,"X32YBSCO"),0)
            tallNum(v,320+x[4]-68,125+yoff,0,i.score)
            -- continuesInSession (doomstat.h) also holds for a game without a
            -- save slot, which Lua cannot tell from one with.
            if not multiplayer and (ultimatemode or (useContinues != 0 and not marathonmode)) then
                local count = i.continues & 127
                local blink = i.continues & 128 != 0
                v.draw(152+x[5],150+yoff,patch(v,"YB_CONTI"),0)
                if count > 5 then
                    local left = count >= 10 and 216 or 224
                    continueIcon(v,left+x[5],162+yoff,i.skin,i.color)
                    v.draw(left+x[5]+12,160+yoff,patch(v,"X32LIVEX"),0)
                    if not (blink and not (i.endtic < 0 or i.tic%20 < 10)) then
                        v.drawString(252+x[5],158+yoff,tostring((blink and i.endtic < 0) and count-1 or count),0,"right")
                    end
                else
                    for n = 0,count-1 do
                        if blink and n == count-1 and (i.endtic < 0 or i.tic%20 < 10) then break end
                        continueIcon(v,246+x[5]-n*20,162+yoff,i.skin,i.color)
                    end
                end
            end
        end
    end
    if disabled.intermissionemeralds then
        local all7 = emeralds & 127 == 127
        local now = not (all7 and has(i.tic,1))
        local em = nextEmerald()
        if em == 7 then
            if not i.failed then
                -- FINESINE indexes by the angle itself, masked (y_inter.c).
                local adjust = 2*sin((FixedAngle((i.tic+1)<<(FRACBITS-4)) & FINEMASK) << ANGLETOFINESHIFT)
                v.drawScaled(152*F,74*F-adjust,F,emerald(v,em),0)
            end
        elseif em < 7 then
            local ex = 152-3*28
            if now then
                for n = 0,6 do
                    if n != em and has(emeralds,1 << n) then v.draw(ex,74,emerald(v,n),0) end
                    ex = $+28
                end
            end
            ex = 152+(em-3)*28
            if i.tic > 1 then
                if i.failed and i.emeraldy < v.height()/v.dupx()+16 then ex = $+i.tic-6 end
                if now then v.draw(ex,i.emeraldy,emerald(v,em),0) end
            end
        end
    end
end

hud.add(function(v,failed)
    if not consoleplayer or not interEnabled() or not active() then return end
    if not inter then startIntermission(failed) end
    inter.screenh = v.height()/v.dupx()
    place(v,inter)
    if inter.spec then drawSpec(v,inter) else drawCoop(v,inter) end
end,"intermission")
