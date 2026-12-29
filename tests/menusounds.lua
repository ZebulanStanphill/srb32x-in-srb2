-- Verify that title-screen menu sounds are intercepted into their 32X copies
-- while MAPXT owns the title screen, and that sfxinfo is restored cleanly
-- before a vanilla map loads.
local failed = 0
local function check(ok, label)
    if not ok then
        failed = $+1
        print("32X FAIL menusounds "..label)
    end
end

local cues = {
    {sfx_skid, sfx_x32skd, "skid"},
    {sfx_strpst, sfx_x3263, "strpst"},
    {sfx_itemup, sfx_x3233, "itemup"},
    {sfx_s3kb2, sfx_x32b2, "s3kb2"},
    {sfx_lose, sfx_x32b2, "lose"},
    {sfx_shldls, sfx_x32shl, "shldls"},
    {sfx_zoom, sfx_x32b6, "zoom"},
}

local title_tics, phase, step, done = 0, "title", 0, false

addHook("ThinkFrame", function()
    if done then return end
    if phase == "title" and titlemapinaction then
        title_tics = $+1
        if title_tics == 4 then
            check(sfxinfo[sfx_skid].singular == true, "skid singular on title")
            check((sfxinfo[sfx_skid].flags & SF_NOINTERRUPT) == 0, "skid interruptible on title")
            check(sfxinfo[sfx_lose].singular == true, "lose singular on title")
        elseif title_tics >= 6 and title_tics <= 6 + (#cues - 1) * 4 then
            local offset = title_tics - 6
            local idx = offset / 4 + 1
            local sub = offset % 4
            local cue = cues[idx]
            if sub == 0 then
                S_StartSound(nil, cue[1])
            elseif sub == 1 then
                check(S_IdPlaying(cue[2]), "title "..cue[3].." played 32X copy")
            end
        elseif title_tics == 6 + #cues * 4 then
            phase = "vanilla"
            COM_BufInsertText(nil, "map MAP01")
        end
    elseif phase == "vanilla" and gamestate == GS_LEVEL and G_BuildMapName(gamemap) == "MAP01" then
        step = $+1
        if step == 4 then
            check(sfxinfo[sfx_skid].singular == false, "skid singular restored on MAP01")
            check((sfxinfo[sfx_skid].flags & SF_NOINTERRUPT) != 0, "skid SF_NOINTERRUPT restored on MAP01")
            check(sfxinfo[sfx_lose].singular == false, "lose singular restored on MAP01")
            check(sfxinfo[sfx_s3kb2].singular == false, "s3kb2 singular restored on MAP01")
            check(sfxinfo[sfx_shldls].singular == false, "shldls singular restored on MAP01")
            check(sfxinfo[sfx_zoom].singular == false, "zoom singular restored on MAP01")
            print("32X menusounds failures = "..failed)
            done = true
            COM_BufInsertText(nil, "quit")
        end
    end
end)
