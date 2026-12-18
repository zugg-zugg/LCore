-- Presence: typing indicators, AFK detection and persistent scenes.
-- All of it is event-driven or runs on slow timers (seconds), never per frame.
--
-- Client payloads on 'lcore-rpchat:presence':
--   { type = 'typing', sid, name, on }      someone nearby started/stopped typing
--   { type = 'afk', list = { {sid, name} } } AFK players near you (sent when it changes)
--   { type = 'self', afk }                  your own AFK state

RPChat.Presence = {}
local Pr = RPChat.Presence
local E = RPChat.Engine
local Players, Sp, Pos, I, F = RPChat.Players, RPChat.Spatial, RPChat.Position, RPChat.Integration, RPChat.Format
local Reg = RPChat.Registry

Pr.EVENT = 'lcore-rpchat:presence'

local scenes = {}
local nextSceneId = 0

local function tcfg() return RPChat.Config.typing end
local function acfg() return RPChat.Config.afk end

-- Typing -----------------------------------------------------------------------------------

local function nearbyOthers(src, radius)
    local out = {}
    for _, r in ipairs(Sp.nearPlayer(src, radius) or {}) do
        if r.src ~= src and I.canChat(r.src) then out[#out + 1] = r.src end
    end
    return out
end

function Pr.setTyping(src, on)
    local st = on and Players.get(src) or Players.peek(src)
    if not st then return end
    on = on == true and tcfg().enabled and st.shareTyping and not Players.muteOf(src)
    on = on and true or false
    if on then st.typingAt = E.timeMs() end
    if st.typing == on then return end
    st.typing = on
    E.setState(src, 'rpchat:typing', on)
    local payload = { type = 'typing', sid = src, name = I.displayName(src, 'character'), on = on }
    if on then
        st.typingAudience = nearbyOthers(src, tcfg().radius)
        for _, t in ipairs(st.typingAudience) do E.toClient(t, Pr.EVENT, payload) end
    else
        for _, t in ipairs(st.typingAudience or {}) do E.toClient(t, Pr.EVENT, payload) end
        st.typingAudience = {}
    end
    Reg.emit('typing', src, on)
end

function Pr.expireTyping()
    local limit = (tcfg().timeoutSec or 10) * 1000
    local now = E.timeMs()
    for src, st in pairs(Players.all()) do
        if st.typing and now - st.typingAt > limit then Pr.setTyping(src, false) end
    end
end

-- AFK ----------------------------------------------------------------------------------------

function Pr.setAfk(src, on)
    local st = Players.peek(src)
    if not st or st.afk == on then return end
    st.afk = on
    E.setState(src, 'rpchat:afk', on)
    E.toClient(src, Pr.EVENT, { type = 'self', afk = on })
    if acfg().announce then
        local name = I.displayName(src, 'character')
        local text = on and (name .. ' is now AFK.') or (name .. ' is back.')
        for _, t in ipairs(nearbyOthers(src, acfg().radius)) do
            RPChat.Pipeline.system(t, text, 'info')
        end
    end
    Reg.emit('afk', src, on)
end

-- Any chat, typing or command counts as activity.
function Pr.activity(src)
    local st = Players.get(src)
    if not st then return end
    st.lastActivity = E.timeMs()
    if st.afk then Pr.setAfk(src, false) end
end

-- Movement check plus AFK timeout, then each player's nearby-AFK list (sent on change).
function Pr.checkAfk()
    if not acfg().enabled then return end
    local now = E.timeMs()
    local timeout = (acfg().timeoutSec or 300) * 1000
    for _, id in ipairs(E.players()) do Players.get(id) end
    for src, st in pairs(Players.all()) do
        local p = Pos.of(src)
        if p then
            if st.lastPos and Sp.distance(st.lastPos, p) > (acfg().moveThreshold or 1.0) then
                Pr.activity(src)
            end
            st.lastPos = p
        end
        if not st.afk and now - st.lastActivity > timeout then Pr.setAfk(src, true) end
    end
    for src, st in pairs(Players.all()) do
        local list, keys = {}, {}
        for _, other in ipairs(nearbyOthers(src, acfg().radius)) do
            local o = Players.peek(other)
            if o and o.afk then
                list[#list + 1] = { sid = other, name = I.displayName(other, 'character') }
                keys[#keys + 1] = tostring(other)
            end
        end
        local key = table.concat(keys, ',')
        if key ~= st.nearbyAfkKey then
            st.nearbyAfkKey = key
            E.toClient(src, Pr.EVENT, { type = 'afk', list = list })
        end
    end
end

function Pr.isAfk(src)
    local st = Players.peek(src)
    return st ~= nil and st.afk == true
end

-- Scenes --------------------------------------------------------------------------------------

local function removeScene(i)
    table.remove(scenes, i)
end

-- Called by the 'scene' kind after delivery. ctx.delivered already saw it.
function Pr.addScene(ctx, msg)
    local cfg = RPChat.Config.scenes
    local origin = Pos.of(ctx.src)
    if not origin then return end
    -- Enforce per-player and total limits, oldest first.
    local mine = {}
    for i, s in ipairs(scenes) do
        if s.owner == ctx.src then mine[#mine + 1] = i end
    end
    if #mine >= (cfg.maxPerPlayer or 3) then removeScene(mine[1]) end
    if #scenes >= (cfg.maxTotal or 200) then removeScene(1) end
    nextSceneId = nextSceneId + 1
    local seen = {}
    for _, r in ipairs(ctx.delivered or {}) do seen[r] = true end
    scenes[#scenes + 1] = {
        id = nextSceneId, owner = ctx.src, pos = origin, bucket = E.bucket(ctx.src),
        expires = E.now() + (cfg.lifetimeMinutes or 60) * 60, seen = seen,
        payload = {
            id = msg.id, ch = ctx.channel.id, style = ctx.channel.style, color = ctx.channel.color,
            prefix = ctx.channel.prefix, segs = F.render(ctx.channel.format, ctx.vars), ts = msg.ts,
            sid = ctx.src, name = msg.name, thread = msg.thread, scene = true,
        },
    }
end

-- Shows scenes to players who walked into range since they were placed.
function Pr.revealScenes()
    local now = E.now()
    local radius = RPChat.Config.scenes.revealRadius or 12.0
    for i = #scenes, 1, -1 do
        local s = scenes[i]
        if s.expires <= now then
            removeScene(i)
        else
            for _, r in ipairs(Sp.near(s.pos, radius, s.bucket)) do
                if not s.seen[r.src] and I.canChat(r.src) then
                    s.seen[r.src] = true
                    E.toClient(r.src, RPChat.Pipeline.EVENT_MESSAGE, s.payload)
                end
            end
        end
    end
end

function Pr.clearScenes(src)
    local n = 0
    for i = #scenes, 1, -1 do
        if scenes[i].owner == src then
            removeScene(i)
            n = n + 1
        end
    end
    return n
end

function Pr.sceneCount() return #scenes end

function Pr.forget(src)
    local st = Players.peek(src)
    if st and st.typing then Pr.setTyping(src, false) end
end

function Pr.reset()
    scenes, nextSceneId = {}, 0
end
