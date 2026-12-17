-- Public API, exported for other resources:
--   exports['lcore-rpchat']:sendMessage(src, 'local', 'Hello')
--
-- Calls from other resources are trusted server code, but values are still validated.
-- Everything a resource registers (channels, commands, hooks) is removed when it stops.
-- Passing functions between resources (registerCommand, on, registerTransform) relies on
-- VI:MP forwarding function references across resources like FiveM does (VERIFY); the
-- server events listed in README "Events" work either way.

RPChat.API = {}
local API = RPChat.API
local E, U = RPChat.Engine, RPChat.Util
local Reg, PL, Players, Pr, K = RPChat.Registry, RPChat.Pipeline, RPChat.Players, RPChat.Presence, RPChat.Kinds

local function owner() return E.invokingResource() end

-- Sends a message as a player through the full pipeline.
-- opts.bypass = true skips mute, permission, rate-limit and duplicate checks.
function API.sendMessage(src, channelId, text, opts)
    if type(channelId) ~= 'string' or type(text) ~= 'string' then
        return PL.fail('invalid', 'sendMessage(src, channelId, text, opts)')
    end
    opts = type(opts) == 'table' and opts or {}
    return PL.send(tonumber(src), channelId, text, { bypass = opts.bypass == true, replyTo = opts.replyTo })
end

-- System line to one player, or -1 for everyone. kind: 'info' | 'success' | 'error'.
function API.sendSystem(target, text, kind)
    if type(text) ~= 'string' then return false end
    local clean = RPChat.Sanitize.clean(text)
    if not clean then return false end
    PL.system(tonumber(target) or -1, clean, kind)
    return true
end

-- Adds or replaces a channel (same fields as config.lua). Its commands work at once.
function API.registerChannel(id, def)
    local ok, e = Reg.addChannel(id, def, owner())
    if not ok then return PL.fail('invalid_channel', e) end
    local c = Reg.channel(id)
    for _, name in ipairs(c and c.commands or {}) do RPChat.Net.registerNative(name) end
    return PL.ok({ id = id })
end

function API.removeChannel(id)
    return Reg.removeChannel(id)
end

function API.getChannels()
    local out = {}
    for id, c in pairs(Reg.channels()) do
        out[id] = { label = c.label, kind = c.kind, radius = c.radius, commands = U.copy(c.commands), style = c.style }
    end
    return out
end

-- def = { handler = function(src, rest, opts) ... end, permission = 'ace.object', help = '/x' }
-- or  { channel = 'local' } to add an alias for a channel.
function API.registerCommand(name, def)
    local ok, e = Reg.addCommand(name, def, owner())
    if not ok then return PL.fail('invalid_command', e) end
    RPChat.Net.registerNative(name)
    return PL.ok({ name = name })
end

function API.removeCommand(name)
    Reg.removeCommand(name)
    return true
end

function API.registerTransform(name, fn)
    return Reg.addTransform(name, fn)
end

-- Hooks: 'beforeMessage' (return false, 'reason' to cancel), 'message', 'typing', 'afk'.
function API.on(event, fn)
    return Reg.on(event, fn, owner())
end

function API.off(id)
    return Reg.off(id)
end

function API.isAfk(src) return Pr.isAfk(tonumber(src)) end

function API.isTyping(src)
    local st = Players.peek(tonumber(src))
    return st ~= nil and st.typing == true
end

function API.getFrequency(src)
    local st = Players.peek(tonumber(src))
    return st and st.frequency or nil
end

-- Sets (or with nil clears) a player's radio frequency without permission checks.
function API.setFrequency(src, freq)
    local st = Players.get(tonumber(src))
    if not st then return false end
    if freq == nil then
        st.frequency = nil
    else
        local f = tonumber(freq)
        local R = RPChat.Config.radio
        if not f or not U.isFinite(f) or f < R.minFrequency or f > R.maxFrequency then return false end
        st.frequency = math.floor(f * 10 + 0.5) / 10
    end
    RPChat.Commands.pushState(st.src)
    return true
end

function API.mute(src, minutes, reason)
    return PL.mute(tonumber(src), minutes, reason, owner() or 'api')
end

function API.unmute(src)
    local st = Players.get(tonumber(src))
    return st ~= nil and st.license ~= nil and PL.unmuteLicense(st.license)
end

function API.isMuted(src)
    return Players.muteOf(tonumber(src)) ~= nil
end

-- Searches the server log with the /chatlog query language. Returns records or nil, error.
function API.searchLog(query, limit)
    local filters, e = RPChat.LogFormat.parseQuery(query or '', E.now())
    if not filters then return nil, e end
    return RPChat.LogStore.search(filters, U.clamp(tonumber(limit) or 50, 1, 5000))
end

function API.findPlayer(query)
    return K.findPlayer(query)
end

function API.getVersion() return '1.1.0' end

function API.exportAll()
    for name, f in pairs(API) do
        if name ~= 'exportAll' then E.export(name, f) end
    end
end
