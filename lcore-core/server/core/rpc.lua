-- Request/response layer over net events (VI:MP has no built-in callback system, so this
-- shim is built on RegisterNetEvent + TriggerClientEvent).
--
-- Wire format (namespaced):
--   client -> server  'lcore-core:rpc'         (name, requestId, payload)
--   server -> client  'lcore-core:rpc:result'  (requestId, result)
--   server -> client  'lcore-core:push'        (event, payload)   unsolicited updates
--
-- Every request is untrusted. Before a handler runs, the dispatcher checks the source
-- player, request shape, rate limit, session stage and payload schema. Handlers receive a
-- copy holding only the schema's fields, so extra keys a client sends are never seen.
--
--   RPC.register(name, {
--     stage = 'playing',             -- 'auth' | 'select' | 'playing' | 'any' | {list}
--     schema = { amount = { type = 'integer' }, note = { type = 'string', max = 64, optional = true } },
--     rate = { max = 5, per = 10000 },
--     exclusive = true,              -- one exclusive request per player at a time
--   }, function(src, session, payload) return LCore.ok(data) end)
--
-- On top of each RPC's own rate, every player has one bucket across all names
-- (config/server.lua requests, from Dashing's dashing_utils callbacks); a player who
-- empties it is logged as 'rpc:flood' once a minute.
--
-- The server can also ask a client (from Dashing's TriggerClient / AwaitClient):
--   RPC.ask(src, 'devtools:diag', payload, function(result) ... end)   result = ok/err
--   local result = RPC.await(src, name, payload)    inside a thread only
-- Clients answer with LCoreClient.RPC.answer(name, function(payload) return data end).
--   server -> client  'lcore-core:ask'     (requestId, name, payload)
--   client -> server  'lcore-core:answer'  (requestId, result)

LCore.RPC = {}
local R = LCore.RPC
local U = LCore.Util

R.NET_CALL = 'lcore-core:rpc'
R.NET_RESULT = 'lcore-core:rpc:result'
R.NET_PUSH = 'lcore-core:push'
R.NET_ASK = 'lcore-core:ask'
R.NET_ANSWER = 'lcore-core:answer'

local handlers = {}
local buckets = {}
local inflight = {}

function R.register(name, opts, fn)
    -- A function from another resource arrives as a callable table on newer VI:MP builds.
    assert(type(name) == 'string' and (type(fn) == 'function' or type(fn) == 'table'), 'RPC.register(name, opts, fn)')
    opts = opts or {}
    handlers[name] = {
        fn = fn,
        stage = opts.stage or 'playing',
        schema = opts.schema,
        rate = opts.rate or LCore.Config.Server.rpc.defaultRate,
        exclusive = opts.exclusive == true,
        owner = opts.owner,
    }
end

function R.unregister(name)
    handlers[name] = nil
end

function R.removeOwner(owner)
    for name, h in pairs(handlers) do
        if h.owner == owner then handlers[name] = nil end
    end
end

local overall, floods = {}, {}
local floodTotal = 0

function R.forget(src)
    buckets[src] = nil
    inflight[src] = nil
    overall[src] = nil
    floods[src] = nil
end

local function requestsCfg()
    return LCore.Config.Server.requests
end

-- The bucket every request of a player draws from, whatever its name.
local function allowOverall(src)
    local cfg = requestsCfg()
    if not cfg then return true end
    local now = LCore.Platform.timer()
    local b = overall[src]
    if not b then
        b = { tokens = cfg.burst, at = now }
        overall[src] = b
    end
    b.tokens = math.min(cfg.burst, b.tokens + (now - b.at) * cfg.perSecond / 1000)
    b.at = now
    if b.tokens < 1 then return false end
    b.tokens = b.tokens - 1
    return true
end

local function flooded(src, name)
    floodTotal = floodTotal + 1
    local f = floods[src]
    local now = LCore.Platform.now()
    if not f then
        f = { count = 0, names = {} }
        floods[src] = f
    end
    f.count = f.count + 1
    f.names[name] = (f.names[name] or 0) + 1
    local every = (requestsCfg() or {}).floodLogSeconds or 60
    if not f.logged or now - f.logged >= every then
        f.logged = now
        LCore.Log.warn('rpc', 'player %d is sending requests too fast (%d refused, last %s)', src, f.count, name)
        if LCore.Logs then LCore.Logs.add('rpc:flood', src, { refused = f.count, names = f.names }) end
    end
end

-- Requests refused by the overall limit since start, and how many players sent them.
function R.floodStats()
    return floodTotal, U.count(floods)
end

local function allow(src, name, rate)
    local now = LCore.Platform.timer()
    local perPlayer = buckets[src] or {}
    buckets[src] = perPlayer
    local b = perPlayer[name]
    if not b then
        b = { tokens = rate.max, at = now }
        perPlayer[name] = b
    end
    b.tokens = math.min(rate.max, b.tokens + (now - b.at) * rate.max / rate.per)
    b.at = now
    if b.tokens < 1 then return false end
    b.tokens = b.tokens - 1
    return true
end

-- Returns cleanPayload or nil, reason.
local function applySchema(schema, payload)
    if schema == nil then return {} end
    if payload == nil then payload = {} end
    if type(payload) ~= 'table' then return nil, 'payload must be an object' end
    local clean = {}
    for field, rule in pairs(schema) do
        local v = payload[field]
        if v == nil then
            if not rule.optional then return nil, field .. ' is required' end
        elseif rule.type == 'integer' then
            local n = U.toInteger(v)
            if n == nil then return nil, field .. ' must be a whole number' end
            clean[field] = n
        elseif rule.type == 'number' then
            if not U.isFiniteNumber(v) then return nil, field .. ' must be a number' end
            clean[field] = v
        elseif rule.type == 'string' then
            if type(v) ~= 'string' then return nil, field .. ' must be text' end
            if rule.max and #v > rule.max then return nil, field .. ' is too long' end
            clean[field] = v
        elseif rule.type == 'boolean' then
            if type(v) ~= 'boolean' then return nil, field .. ' must be true or false' end
            clean[field] = v
        elseif rule.type == 'list' then
            -- A list of plain values or objects; the handler checks each entry.
            if type(v) ~= 'table' then return nil, field .. ' must be a list' end
            local n = 0
            for _ in pairs(v) do n = n + 1 end
            if rule.max and n > rule.max then return nil, field .. ' has too many entries' end
            clean[field] = v
        else
            return nil, field .. ' has an unsupported type'
        end
    end
    return clean
end
R._applySchema = applySchema

function R.push(src, event, payload)
    TriggerClientEvent(R.NET_PUSH, src, event, payload)
end

function R.pushAll(event, payload)
    TriggerClientEvent(R.NET_PUSH, -1, event, payload)
end

function R.notify(src, message, kind)
    if src == 0 or src == nil then
        LCore.Log.info('notify', '%s', message)
        return
    end
    R.push(src, 'ui:notify', { message = message, kind = kind or 'info' })
end

-- Name of the request currently being answered, for the refusal log line.
-- set lcore_debug 1 in server.cfg to log every request, not just refusals.
local function reply(src, requestId, result, name)
    if name and type(result) == 'table' and result.ok == false then
        LCore.Log.info('rpc', '%s from %d refused: %s', name, src, tostring(result.error))
    elseif name and LCore.Platform.convar('lcore_debug', '0') == '1' then
        LCore.Log.info('rpc', '%s from %d ok', name, src)
    end
    TriggerClientEvent(R.NET_RESULT, src, requestId, result)
end

function R.dispatch(src, name, requestId, payload)
    src = tonumber(src)
    if not src or src <= 0 then return end
    requestId = U.toInteger(requestId)
    if type(name) ~= 'string' or #name > 64 or not requestId then return end

    if not allowOverall(src) then
        flooded(src, name)
        return reply(src, requestId, LCore.err('rate_limited', 'You are doing that too often. Please slow down.'))
    end
    local h = handlers[name]
    if not h then return reply(src, requestId, LCore.err('unknown_rpc', 'Unknown request.'), name) end
    if not allow(src, name, h.rate) then
        return reply(src, requestId, LCore.err('rate_limited', 'You are doing that too often. Please slow down.'), name)
    end
    local session = LCore.Sessions.ensure(src)
    if not LCore.Sessions.stageAllowed(h.stage, session.stage) then
        return reply(src, requestId, LCore.err('wrong_stage', 'That is not available right now.'), name)
    end
    local clean, why = applySchema(h.schema, payload)
    if not clean then
        return reply(src, requestId, LCore.err('invalid_payload', 'Invalid request: ' .. why), name)
    end
    if h.exclusive then
        if inflight[src] then
            return reply(src, requestId, LCore.err('busy', 'Please wait for the previous request to finish.'), name)
        end
        inflight[src] = true
    end

    CreateThread(function()
        local ok, res = pcall(h.fn, src, session, clean)
        if h.exclusive then inflight[src] = nil end
        if not ok then
            LCore.Log.error('rpc', '%s from %d failed: %s', name, src, tostring(res))
            res = LCore.err('internal_error', 'Something went wrong. Please try again.')
        elseif not LCore.isResult(res) then
            res = LCore.ok(res)
        end
        if LCore.Sessions.get(src) then reply(src, requestId, res, name) end
    end)
end

RegisterNetEvent(R.NET_CALL, function(name, requestId, payload)
    R.dispatch(source, name, requestId, payload)
end)

-- Server -> client questions -----------------------------------------------------------

local asks = {}
local nextAsk = 0

local function settle(id, result)
    local a = asks[id]
    if not a then return end
    asks[id] = nil
    if not LCore.isResult(result) then result = LCore.ok(result) end
    if a.cb then
        local ok, e = pcall(a.cb, result)
        if not ok then LCore.Log.error('rpc', 'answer handler for %s failed: %s', a.name, tostring(e)) end
    end
end

function R.ask(src, name, payload, cb)
    src = tonumber(src)
    nextAsk = nextAsk + 1
    local id = nextAsk
    asks[id] = { src = src, name = name, cb = cb, owner = GetInvokingResource and GetInvokingResource() or nil }
    local timeout = LCore.Config.Server.askTimeoutMs or 10000
    SetTimeout(timeout, function()
        if asks[id] then settle(id, LCore.err('timeout', 'The player did not answer.')) end
    end)
    TriggerClientEvent(R.NET_ASK, src, id, name, payload or {})
    return id
end

function R.await(src, name, payload)
    local result
    R.ask(src, name, payload, function(r) result = r end)
    while result == nil do Wait(50) end
    return result
end

RegisterNetEvent(R.NET_ANSWER, function(id, result)
    local src = tonumber(source)
    local a = asks[U.toInteger(id) or -1]
    -- Only the player who was asked can answer.
    if not a or a.src ~= src then return end
    if type(result) ~= 'table' then result = LCore.err('bad_answer', 'The answer was not understood.') end
    settle(id, result)
end)

-- A player who leaves answers nothing; whoever asked hears so at once.
function R.dropAsks(src)
    for id, a in pairs(asks) do
        if a.src == src then settle(id, LCore.err('left', 'The player left.')) end
    end
end

function R.dropAskOwner(owner)
    for id, a in pairs(asks) do
        if a.owner == owner then asks[id] = nil end
    end
end
