-- Command helpers.
--   Commands.admin(name, opts, handler)     ACE-restricted (command.<name>); console allowed.
--   Commands.player(name, opts, handler)    for players in a given stage (default 'playing').
--   Commands.register(name, opts, handler)  typed arguments, permissions, cooldowns and
--                                           "can act" checks (see below).
-- Handlers run in their own thread and may return a string, a result, or nothing.

LCore.Commands = {}
local C = LCore.Commands
local U = LCore.Util

C.list = {}

function C.reply(src, message, kind)
    if src == 0 or src == nil then
        LCore.Log.info('command', '%s', message)
    else
        LCore.Platform.chat(src, message)
        if kind then LCore.RPC.notify(src, message, kind) end
    end
end

local function deliver(src, res)
    if res == nil then return end
    if type(res) == 'string' then return C.reply(src, res) end
    if LCore.isResult(res) then
        if res.ok then
            local msg = type(res.data) == 'table' and res.data.message or (type(res.data) == 'string' and res.data) or 'Done.'
            C.reply(src, msg, 'success')
        else
            C.reply(src, 'Error: ' .. (res.message or res.error), 'error')
        end
    end
end

-- Staff commands: the arguments as text, with the ones listed in opts.secret (1-based
-- positions, such as a new password) masked so they never reach a console or the logs.
local function shownArgs(args, opts)
    local hide = {}
    for _, i in ipairs(opts and opts.secret or {}) do hide[i] = true end
    local out = {}
    for i, a in ipairs(args or {}) do out[i] = hide[i] and '***' or tostring(a) end
    return table.concat(out, ' ')
end

local function actorOf(src)
    if src == 0 then return 'console' end
    return (LCore.Platform.getName(src) or '?') .. '#' .. src
end

-- Every staff command lands in the logs as admin:<name>, with who ran it and the outcome,
-- unless opts.audit is false: the handler then logs the action itself (lcore-admin's service).
local function logStaff(name, src, args, opts, res)
    if not LCore.Logs then return end
    local failed = LCore.isResult(res) and not res.ok
    LCore.Logs.add('admin:' .. name, src ~= 0 and src or nil, {
        actor = actorOf(src), args = shownArgs(args, opts), ok = not failed,
        error = failed and (res.error or 'failed') or nil,
    })
end

local function run(name, src, handler, onDone, ...)
    local args = table.pack(...)
    CreateThread(function()
        local ok, res = pcall(handler, table.unpack(args, 1, args.n))
        if not ok then
            LCore.Log.error('command', '/%s failed: %s', name, tostring(res))
            res = LCore.err('internal_error', 'Command failed.')
        end
        if onDone then onDone(res) end
        deliver(src, res)
    end)
end

function C.admin(name, opts, handler)
    opts = opts or {}
    RegisterCommand(name, function(src, args, raw)
        src = tonumber(src) or 0
        -- Re-checked here as well as by the restricted flag (defence in depth).
        if not LCore.Permissions.has(src, 'command.' .. name) then
            return C.reply(src, 'You do not have permission to use /' .. name .. '.', 'error')
        end
        if src ~= 0 then
            LCore.Log.info('admin', '%s (%d) ran: /%s %s', LCore.Platform.getName(src) or '?', src, name, shownArgs(args, opts))
        end
        run(name, src, handler, function(res) if opts.audit ~= false then logStaff(name, src, args, opts, res) end end, src, args or {}, raw or '')
    end, true)
    C.list[#C.list + 1] = { name = name, usage = opts.usage or '', help = opts.help or '', admin = true }
end

function C.player(name, opts, handler)
    opts = opts or {}
    local stage = opts.stage or 'playing'
    RegisterCommand(name, function(src, args, raw)
        src = tonumber(src) or 0
        if src == 0 then return C.reply(0, '/' .. name .. ' can only be used in game.') end
        local s = LCore.Sessions.get(src)
        if not s or not LCore.Sessions.stageAllowed(stage, s.stage) then
            return C.reply(src, 'You need to be playing a character to use /' .. name .. '.')
        end
        run(name, src, handler, nil, src, s, args or {}, raw or '')
    end, false)
    C.list[#C.list + 1] = { name = name, usage = opts.usage or '', help = opts.help or '', admin = false }
end

-- Text after the first `skip` arguments of a raw command line.
function C.restOf(raw, skip)
    local rest = raw:gsub('^%s*/?%S+', '', 1)
    for _ = 1, skip or 0 do rest = rest:gsub('^%s*%S+', '', 1) end
    return U.trim(rest)
end

-- Resolves a target argument: a server id of someone playing, or "c<id>" for any character.
-- Returns ok({characterId, src?, name}) or err.
function C.resolveTarget(arg)
    if type(arg) ~= 'string' or arg == '' then
        return LCore.err('invalid_target', 'Specify a player id, or c<characterId> for an offline character.')
    end
    local charId = arg:match('^[cC](%d+)$')
    if charId then
        local ch = LCore.Characters and LCore.Characters.get(tonumber(charId))
        if not ch then return LCore.err('not_found', 'No character with id ' .. charId .. '.') end
        local s = LCore.Sessions.findByCharacter(ch.id)
        return LCore.ok({ characterId = ch.id, src = s and s.src or nil, name = ch.fullName })
    end
    local src = U.toInteger(arg)
    local s = src and LCore.Sessions.get(src)
    if not s or not s.character then
        return LCore.err('not_found', 'Player ' .. arg .. ' is not playing a character.')
    end
    return LCore.ok({ characterId = s.character.id, src = src, name = s.character.fullName })
end

-- Typed commands, from Dashing's dashing_utils (server/commands.lua) --------------------------
--
--   Commands.register('ban', {
--       perm = 'admin.ban',          -- a role permission or ACE (see permissions.lua)
--       args = {
--           { name = 'target', type = 'player' },                   -- server id or identifier
--           { name = 'time', type = 'duration', permanent = true },  -- 30m, 2h, 7d, perm (false)
--           { name = 'reason', type = 'rest' },                      -- the rest of the line
--       },
--       usage = '/ban <id> <time|perm> <reason>',   -- shown on bad input; built from args if absent
--       throttle = 2000,             -- ms between uses per player
--       ready = function() return isLoaded, 'Not loaded yet' end,
--       act = 'ban',                 -- refused when LCore.canAct(src, 'ban') says no
--       console = false,             -- not from the server console
--       stage = 'playing',           -- only players in this stage (any by default)
--   }, function(src, args, raw) ... end)
--
-- Argument types: player, number, integer (min/max), string, duration (unit, permanent),
-- choice (choices), rest. Optional ones take `optional = true` and `default`.

local text = function(key)
    local t = LCore.Config.Server and LCore.Config.Server.commandText or {}
    local defaults = { denied = "You can't use that.", throttled = 'Slow down.', notReady = 'Not available right now, try again shortly.',
        failed = 'Something went wrong.', cantAct = "You can't do that right now." }
    return t[key] or defaults[key]
end

local function refuse(src, message)
    C.reply(src, message, src ~= 0 and 'error' or nil)
end

function C.usageOf(name, spec)
    local parts = { '/' .. name }
    for _, a in ipairs(spec or {}) do
        parts[#parts + 1] = (a.optional and '[%s]' or '<%s>'):format(a.name)
    end
    return table.concat(parts, ' ')
end

local parsers = {
    player = function(token)
        local id = LCore.Platform.resolvePlayer(token)
        if not id then return nil, ('No player %s online.'):format(token) end
        return id
    end,
    number = function(token, a)
        local n = tonumber(token)
        if not n or n ~= n or n == math.huge or n == -math.huge then return nil, ('%s must be a number.'):format(a.name) end
        if (a.min and n < a.min) or (a.max and n > a.max) then
            return nil, ('%s must be between %s and %s.'):format(a.name, a.min or '-', a.max or '-')
        end
        return n
    end,
    integer = function(token, a)
        local n = U.toInteger(token)
        if not n then return nil, ('%s must be a whole number.'):format(a.name) end
        if (a.min and n < a.min) or (a.max and n > a.max) then
            return nil, ('%s must be between %s and %s.'):format(a.name, a.min or '-', a.max or '-')
        end
        return n
    end,
    string = function(token, a)
        if a.max and #token > a.max then return nil, ('%s is too long.'):format(a.name) end
        return token
    end,
    duration = function(token, a)
        local low = token:lower()
        if a.permanent and (low == 'perm' or low == 'permanent') then return false end
        local ms = U.parseDuration(token, a.unit or 'm')
        if not ms or ms <= 0 then return nil, ('%s must be a time like 30m, 2h or 7d.'):format(a.name) end
        return ms
    end,
    choice = function(token, a)
        token = token:lower()
        for _, c in ipairs(a.choices or {}) do
            if c == token then return c end
        end
        return nil, ('%s must be one of: %s.'):format(a.name, table.concat(a.choices or {}, ', '))
    end,
}

-- Returns parsed args, or nil, message (true = show usage).
function C.parseArgs(spec, args)
    local out, i = {}, 1
    for _, a in ipairs(spec) do
        local token
        if a.type == 'rest' then
            if args[i] then token = table.concat(args, ' ', i) end
            i = #args + 1
        else
            token = args[i]
            i = i + 1
        end
        if token == nil or token == '' then
            if not a.optional then return nil, true end
            out[a.name] = a.default
        elseif a.type == 'rest' then
            if a.max and #token > a.max then return nil, ('%s is too long.'):format(a.name) end
            out[a.name] = token
        else
            local fn = parsers[a.type or 'string']
            if not fn then error(('unknown argument type %s'):format(tostring(a.type))) end
            local v, why = fn(token, a)
            if v == nil then return nil, why end
            out[a.name] = v
        end
    end
    return out
end

local registry, lastUse = {}, {}

local function dispatch(name, src, args, raw)
    local entry = registry[name]
    if not entry then return C.reply(src, 'That command is not available right now.') end
    local o = entry.opts
    src = tonumber(src) or 0

    if src == 0 and o.console == false then
        return C.reply(0, '/' .. name .. ' can only be used in game.')
    end
    if o.perm and not LCore.Permissions.has(src, o.perm) then
        refuse(src, o.deniedMessage or text('denied'))
        if LCore.Logs then LCore.Logs.add('command:denied', src, { command = name, perm = o.perm }) end
        return
    end
    local session
    if src ~= 0 and o.stage then
        session = LCore.Sessions.get(src)
        if not session or not LCore.Sessions.stageAllowed(o.stage, session.stage) then
            return refuse(src, 'You need to be playing a character to use /' .. name .. '.')
        end
    end
    if o.throttle and src ~= 0 then
        local key = name .. ':' .. src
        local now = LCore.Platform.timer()
        if lastUse[key] and now - lastUse[key] < o.throttle then return refuse(src, text('throttled')) end
        lastUse[key] = now
    end
    if o.ready then
        local ok, isReady, why = pcall(o.ready)
        if not ok or not isReady then return refuse(src, (ok and why) or text('notReady')) end
    end
    if o.act and src ~= 0 and LCore.canAct then
        local can, why = LCore.canAct(src, o.act, { command = name })
        if not can then return refuse(src, why or text('cantAct')) end
    end
    local parsed = args
    if o.args then
        local res, why = C.parseArgs(o.args, args)
        if not res then
            return refuse(src, why == true and ('Use: ' .. (o.usage or C.usageOf(name, o.args))) or why)
        end
        parsed = res
    end
    CreateThread(function()
        local ok, res = pcall(entry.fn, src, parsed, raw or '', session)
        if not ok then
            LCore.Log.error('command', '/%s failed: %s', name, tostring(res))
            if LCore.reportError then LCore.reportError('/' .. name, res) end
            if o.perm and o.audit ~= false then logStaff(name, src, args, o, LCore.err('internal_error', 'failed')) end
            return refuse(src, text('failed'))
        end
        if o.perm and o.audit ~= false then logStaff(name, src, args, o, res) end
        deliver(src, res)
    end)
end
C._dispatch = dispatch

function C.register(name, opts, fn)
    if type(opts) == 'function' then opts, fn = {}, opts end
    assert(type(name) == 'string' and name:match('^[%w_%-]+$'), 'command name must be letters, digits, _ or -')
    assert(type(fn) == 'function' or type(fn) == 'table', 'command needs a handler')
    opts = opts or {}
    local fresh = registry[name] == nil
    registry[name] = { opts = opts, fn = fn }
    if fresh then
        RegisterCommand(name, function(src, args, raw) dispatch(name, src, args or {}, raw) end, false)
        C.list[#C.list + 1] = { name = name, usage = opts.usage or (opts.args and C.usageOf(name, opts.args)) or '',
            help = opts.help or '', admin = opts.perm ~= nil }
    end
    return true
end

-- The command stays registered with the platform but answers "not available".
function C.remove(name)
    if not registry[name] then return false end
    registry[name] = nil
    return true
end

if type(AddEventHandler) == 'function' then
    AddEventHandler('playerDropped', function()
        local suffix = ':' .. tostring(source)
        for key in pairs(lastUse) do
            if key:sub(-#suffix) == suffix then lastUse[key] = nil end
        end
    end)
end
