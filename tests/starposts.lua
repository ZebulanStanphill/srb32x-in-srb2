-- Run MAPX1. Load after the pack. Touch the second starpost: it spins for
-- 23 cartridge ticks and then flashes, and the first, which the touch
-- passes, flashes at once (cartridge p_inter.c:17-29). Die and respawn
-- there: both passed posts flash from the first tic (p_setup.c:520-521).
-- The third post stays idle throughout.
local failures = 0
local loads, posts, spun, done = 0, {}, 0, false
local function check(ok,label)
    if not ok then
        failures = $+1
        print("32X FAIL starposts "..loads.." "..leveltime.." "..label)
    end
end

addHook("MapLoad",function()
    if gamemap != spstage_start then return end
    loads = $+1
    posts = {}
    for mo in mobjs.iterate() do
        if mo.type == MT_STARPOST then posts[mo.health] = mo end
    end
    check(posts[1] and posts[2] and posts[3],"three posts")
end)

local function frame(n) return posts[n].frame & FF_FRAMEMASK end
local function flashing(n) local f = frame(n) return f >= 7 and f <= 9 end

addHook("PostThinkFrame",function()
    local p = consoleplayer
    -- A respawn runs tics of the reloaded level before MapLoad.
    if done or gamemap != spstage_start or not p or not p.mo or not (posts[3] and posts[3].valid) then return end
    local t = leveltime
    if loads == 1 then
        -- At cartridge tick 23 the skipped post has a start time of zero.
        if t == 26 then
            P_TouchSpecialThing(posts[2],p.mo,false)
            check(p.starpostnum == 2,"touch")
        elseif t > 26 and t < 81 then
            if t == 27 then check(posts[1].x32post == 0,"skipped post start") end
            check(flashing(1),"the passed post did not flash, frame "..frame(1))
            if frame(2) <= 6 then
                spun = $+1
                check(not flashing(2) and spun == t-26,"the touched post spun again")
            else
                check(flashing(2),"touched post frame "..frame(2))
            end
            check(frame(3) == 0,"the third post moved")
        elseif t == 81 then
            -- 23 cartridge ticks are 26.8 SRB2 tics.
            check(spun >= 26 and spun <= 28,"spun for "..spun.." tics")
            P_DamageMobj(p.mo,nil,nil,1,DMG_INSTAKILL)
        end
    elseif loads == 2 and t >= 1 then
        check(flashing(1) and flashing(2),"after respawn, frames "..frame(1).." "..frame(2))
        check(frame(3) == 0,"the third post moved after respawn")
        if t == 30 then
            done = true
            print("32X starposts spun "..spun.." failures = "..failures)
            COM_BufInsertText(nil,"quit")
        end
    end
end)
