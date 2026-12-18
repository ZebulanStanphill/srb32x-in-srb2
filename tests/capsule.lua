-- Run MAPX3 with a second-player bot. SRB2's own capsule ignores bots and
-- lets the player who presses it exit everyone (p_spec.c:4391, 4416-4423).
-- Hold the bot on the raised button: nothing happens. Then the player
-- presses it, and both exit into the intermission.
local F = FRACUNIT
local failures = 0
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL capsule "..leveltime.." "..label)
    end
end

local bot, button, base, last, top, risen, pressed, done
addHook("ThinkFrame",function()
    local p = consoleplayer
    if done or gamemap != spstage_start+2 or not p or not p.mo then return end
    local t = leveltime
    if t == 5 then
        bot = G_AddPlayer("tails",SKINCOLOR_ORANGE,"Tails",BOT_2PAI)
        check(bot and bot.bot,"bot")
        for sec in sectors.iterate do
            if sec.tag == 255 then button = sec end
        end
        base = button.floorheight
        for mo in mobjs.iterate() do
            if mo.type == MT_EGGMOBILE then P_KillMobj(mo,p.mo,p.mo) break end
        end
        -- Keep the player off the capsule until the bot has tried.
        p.mo.flags = $|MF_NOCLIPTHING
    end
    if not bot or not bot.mo then return end
    -- The capsule has risen once its button stops.
    if not risen and last and button.floorheight > base and button.floorheight == last then
        risen, top = t, last
    end
    last = button.floorheight
    if not risen then
        check(t < 400,"the capsule never rose")
        if t >= 400 then done = true end
        return
    end
    if t < risen+40 then
        -- The bot stands on the button for 40 tics.
        P_SetOrigin(bot.mo,0,0,button.floorheight)
        bot.mo.momx,bot.mo.momy,bot.mo.momz = 0,0,0
    elseif t == risen+40 then
        check(button.floorheight == top,"the bot pressed the button")
        check(p.exiting == 0 and bot.exiting == 0,"exit before the press")
        P_SetOrigin(p.mo,0,0,button.floorheight)
        p.mo.momx,p.mo.momy,p.mo.momz = 0,0,0
    elseif t == risen+60 then
        check(button.floorheight < top,"the player did not press the button")
        check(p.exiting > 0 and bot.exiting > 0,"exit player "..p.exiting.." bot "..bot.exiting)
        pressed = true
    elseif t > risen+600 then
        check(false,"no intermission")
        done = true
    end
end)

addHook("IntermissionThinker",function()
    if done then return end
    done = true
    check(pressed,"intermission before the press")
    print("32X capsule bot failures = "..failures)
    COM_BufInsertText(nil,"quit")
end)
