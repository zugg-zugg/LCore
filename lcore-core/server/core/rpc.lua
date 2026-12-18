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

LCore.RPC = {}
local R = LCore.RPC
local U = LCore.Util

R.NET_CALL = 'lcore-core:rpc'
R.NET_RESULT = 'lcore-core:rpc:result'
R.NET_PUSH = 'lcore-core:push'

local handlers = {}
local buckets = {}
local inflight = {}

function R.register(name, opts, fn)
    assert(type(name) == 'string' and type(fn) == 'function', 'RPC.register(name, opts, fn)')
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

function R.forget(src)
    buckets[src] = nil
    inflight[src] = nil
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
