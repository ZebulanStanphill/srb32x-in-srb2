-- SRB32X Elemental Shield changes the stomp for characters using SRB2’s shield actions.
local DIVING, REBOUND = 1, 2
local function elemental(p)
    return (p.powers[pw_shield] & SH_NOSTACK) == SH_ELEMENTAL
        and not (p.charflags & SF_NOSHIELDABILITY) and not p.powers[pw_super]
end

-- Amy and Fang attack only for the duration of the dive. A monitor
-- can replace the shield while the same jump is still in progress.
local function endDive(p,mo,phase)
    if mo.x32elemental == DIVING and p.pflags & PF_JUMPED and p.charflags & SF_NOJUMPDAMAGE then
        p.pflags = $|PF_NOJUMPDAMAGE
    end
    mo.x32elemental = phase
end

-- Let SRB2 start the stomp. Before movement, turn it into an attacking
-- jump so contacts reverse the full fall speed and landing ends the move.
-- PF_THOKKED stays set so the bounce doesn't refund a character ability.
addHook("PlayerThink",function(p)
    local mo = p.mo
    if not mo or not mo.valid then return end
    if not (p.pflags & PF_SHIELDABILITY) and not mo.x32elemental then return end
    if not elemental(p) or not (p.pflags & PF_JUMPED) or not (p.pflags & PF_THOKKED)
    or not mo.health or p.powers[pw_carry] or P_IsObjectOnGround(mo) then
        endDive(p,mo)
        return
    end
    if p.pflags & PF_SHIELDABILITY then
        mo.x32elemental = DIVING
        p.pflags = $ & ~(PF_SHIELDABILITY|PF_STARTJUMP|PF_NOJUMPDAMAGE)
    end
    if mo.x32elemental == DIVING then
        mo.momx,mo.momy,p.rmomx,p.rmomy = 0,0,0,0
    end
end)

-- Resolve the stomp after movement, on the impact tic. Keep SRB2's
-- P_PlayerHitFloor effects without its upward kick.
addHook("ThinkFrame",function()
    for p in players.iterate do
        local mo = p.mo
        if not mo or not mo.valid or mo.x32elemental != DIVING then continue end
        if not mo.health or p.powers[pw_carry] or not elemental(p) then
            endDive(p,mo)
        elseif mo.momz*P_MobjFlip(mo) > 0 then
            endDive(p,mo,REBOUND)
        elseif mo.eflags & MFE_JUSTHITFLOOR then
            endDive(p,mo)
            if mo.eflags & (MFE_UNDERWATER|MFE_TOUCHWATER) then
                S_StartSound(mo,sfx_s3k4c)
            else
                S_StartSound(mo,sfx_s3k47)
                P_ElementalFire(p,true)
            end
        end
    end
end)

-- The engine skips ShieldSpecial once an air move is spent. Only a new
-- Spin after a rebound can start another stomp in the same jump.
addHook("JumpSpinSpecial",function(p)
    local mo = p.mo
    if mo.x32elemental != REBOUND or p.pflags & PF_SPINDOWN or not elemental(p) then return end
    p.pflags = ($ & ~PF_SPINNING)|PF_SHIELDABILITY|PF_THOKKED
    p.secondjump = 0
    P_SetObjectMomZ(mo,-24*FRACUNIT,false)
    S_StartSound(mo,sfx_s3k43)
    return true
end)

-- Keep the native stomp animation even without the piercing flag.
addHook("MobjThinker",function(orb)
    local mo,flame = orb.target,orb.tracer
    if not (orb.flags2 & MF2_SHIELD) or not mo or mo.x32elemental != DIVING
    or mo.momz*P_MobjFlip(mo) >= 0 or not flame then return end
    orb.state,flame.state = orb.info.painstate,orb.info.raisestate
    orb.tics,flame.tics = $1+1,$2+1
end,MT_ELEMENTAL_ORB)
