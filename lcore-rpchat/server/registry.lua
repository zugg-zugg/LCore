-- Registry: channels, slash commands, transforms, delivery kinds and hooks.
-- Everything here is data that config.lua and other resources (through the API) fill in;
-- the pipeline only looks things up, so adding a channel or command never touches it.

RPChat.Registry = {}
local Reg = RPChat.Registry
local U = RPChat.Util
local E = RPChat.Engine

local channels = {}     -- id -> definition
local commands = {}     -- name -> { channel = id } | { handler = fn, permission, help, owner }
local transforms = {}   -- name -> fn(ctx) (may set ctx.text, ctx.vars)
local kinds = {}        -- name -> { recipients = fn, prepare = fn? }
local hooks = {}        -- event -> list of { id, fn, owner }
local nextHookId = 0

local VALID_STYLES = U.set({ 'speech', 'whisper', 'low', 'shout', 'action', 'ooc', 'private',
    'radio', 'department', 'megaphone', 'scene', 'system' })

-- Channels -----------------------------------------------------------------------

-- Validates and stores a channel. Returns true or false, message.
function Reg.addChannel(id, def, owner)
    if type(id) ~= 'string' or not id:match('^[%w_%-]+$') or #id > 32 then
        return false, 'channel id must be 1-32 letters, digits, _ or -'
    end
    if type(def) ~= 'table' then return false, 'channel definition must be a table' end
    if def.enabled == false then
        channels[id] = nil
        return true
    end
    if type(def.kind) ~= 'string' then return false, ('channel %s: kind is required'):format(id) end
    if type(def.format) ~= 'string' then return false, ('channel %s: format is required'):format(id) end
    if (def.kind == 'proximity' or def.kind == 'scene') and not (U.isFinite(def.radius) and def.radius > 0) then
        return false, ('channel %s: radius must be a positive number'):format(id)
    end
    if def.color ~= nil and not U.isHexColor(def.color) then
        return false, ('channel %s: color must be #RRGGBB'):format(id)
    end
    local c = U.copy(def)
    c.id = id
    c.label = type(c.label) == 'string' and c.label or id
    c.style = VALID_STYLES[c.style] and c.style or 'speech'
    c.prefix = type(c.prefix) == 'string' and c.prefix or ''
    c.commands = type(c.commands) == 'table' and c.commands or {}
    c.owner = owner
    channels[id] = c
    for _, name in ipairs(c.commands) do
        if type(name) == 'string' then
            commands[name:lower()] = { channel = id, owner = owner, help = ('/%s <text> (%s)'):format(name:lower(), c.label) }
        end
    end
    return true
end

function Reg.removeChannel(id)
    local c = channels[id]
    if not c then return false end
    channels[id] = nil
    for name, cmd in pairs(commands) do
        if cmd.channel == id then commands[name] = nil end
    end
    return true
end

function Reg.channel(id)
    return channels[id]
end

function Reg.channels()
    return channels
end

-- Commands -----------------------------------------------------------------------

-- handler(src, rest, ctx) returns nothing, a string (shown to the caller) or a result.
function Reg.addCommand(name, def, owner)
    if type(name) ~= 'string' or not name:match('^[%w_%-]+$') or #name > 32 then
        return false, 'command name must be 1-32 letters, digits, _ or -'
    end
    if type(def) ~= 'table' or (type(def.handler) ~= 'function' and type(def.channel) ~= 'string') then
        return false, 'command needs a handler function or a channel id'
    end
    commands[name:lower()] = {
        handler = def.handler, channel = def.channel, permission = def.permission,
        help = def.help or ('/' .. name:lower()), owner = owner,
        description = type(def.description) == 'string' and def.description:sub(1, 200) or nil,
    }
    return true
end

function Reg.removeCommand(name)
    commands[name:lower()] = nil
end

function Reg.command(name)
    return commands[name and name:lower() or '']
end

function Reg.commands()
    return commands
end

-- Transforms and kinds ---------------------------------------------------------------

function Reg.addTransform(name, fn)
    if type(name) ~= 'string' or (type(fn) ~= 'function' and type(fn) ~= 'table') then return false, 'addTransform(name, fn)' end
    transforms[name] = fn
    return true
end

function Reg.transform(name)
    return transforms[name]
end

function Reg.addKind(name, def)
    if type(name) ~= 'string' or type(def) ~= 'table' or type(def.recipients) ~= 'function' then
        return false, 'addKind(name, { recipients = fn })'
    end
    kinds[name] = def
    return true
end

function Reg.kind(name)
    return kinds[name]
end

-- Hooks ------------------------------------------------------------------------------
-- Events:
--   beforeMessage(ctx)   return false, 'reason' to cancel; may edit ctx.text
--   message(msg)         after delivery (read-only use)
--   typing(src, isTyping)
--   afk(src, isAfk)

function Reg.on(event, fn, owner)
    if type(event) ~= 'string' or (type(fn) ~= 'function' and type(fn) ~= 'table') then return nil end
    nextHookId = nextHookId + 1
    hooks[event] = hooks[event] or {}
    table.insert(hooks[event], { id = nextHookId, fn = fn, owner = owner })
    return nextHookId
end

function Reg.off(id)
    for _, list in pairs(hooks) do
        for i, h in ipairs(list) do
            if h.id == id then table.remove(list, i) return true end
        end
    end
    return false
end

-- Runs handlers in order. A handler returning false cancels (for "before" events); a
-- failing handler is logged and skipped. Returns true, or false, reason.
function Reg.emit(event, ...)
    for _, h in ipairs(hooks[event] or {}) do
        local ok, res, reason = pcall(h.fn, ...)
        if not ok then
            E.log('error', 'hook %s (%s) failed: %s', event, tostring(h.owner or 'local'), tostring(res))
        elseif res == false then
            return false, reason
        end
    end
    return true
end

-- Removes everything another resource registered (called when it stops).
function Reg.removeOwner(owner)
    if not owner then return end
    for id, c in pairs(channels) do
        if c.owner == owner then Reg.removeChannel(id) end
    end
    for name, c in pairs(commands) do
        if c.owner == owner then commands[name] = nil end
    end
    for _, list in pairs(hooks) do
        for i = #list, 1, -1 do
            if list[i].owner == owner then table.remove(list, i) end
        end
    end
end

-- Loads config channels. Returns the number loaded; invalid entries are logged and skipped.
function Reg.loadConfig()
    local n = 0
    local ids = {}
    for id in pairs(RPChat.Config.channels or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local ok, e = Reg.addChannel(id, RPChat.Config.channels[id])
        if ok then
            if channels[id] then n = n + 1 end
        else
            E.log('error', 'config: %s', e)
        end
    end
    return n
end

-- Clears channels, commands and hooks (transforms and kinds are code and stay).
function Reg.reset()
    channels, commands, hooks = {}, {}, {}
end
