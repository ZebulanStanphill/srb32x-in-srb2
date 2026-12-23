-- Exercise the character pack alone with SRB2's native sign overlays.
local sign
addHook("PostThinkFrame",function()
    if leveltime == 5 then
        for mo in mobjs.iterate() do
            if mo.type == MT_SIGN then sign = mo break end
        end
        if not sign then print("32X FAIL no vanilla sign") return end
        sign.target = consoleplayer.mo
        sign.state = S_SIGNPLAYER
        sign.state = S_SIGNSTOP
    elseif sign and leveltime >= 7 then
        local face = sign.tracer and sign.tracer.tracer
        if not face or face.state != S_X32SIGN or (face.frame & FF_FRAMEMASK) != B then
            print("32X FAIL vanilla sign overlay "..leveltime)
        elseif leveltime == 20 then
            print("32X vanilla sign frame B")
        end
    end
end)
