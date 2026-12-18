-- Emulation of the VI:MP server runtime used by the offline test runner.
-- Only what lcore-core uses is emulated, following VI:MP's documented behaviour:
-- events with `source`, net events, commands with ACE-restricted flag, routing buckets,
-- display names, exports, a cooperative thread scheduler with virtual time, and
-- VimpDbQuery backed by a real SQLite database (node:sqlite, via __sqlite()).

Harness = {
    now = 0,
    dbMode = 'keyed',      -- 'keyed' rows or 'array' rows + cols (both shapes are plausible)
    serverCoords = true,   -- whether server-side GetEntityCoords exists
    players = {},
    aces = {},
    convars = { vimp_spawn = '-2283.9,-5936.5,2.9,0' },
    positions = {},
    buckets = {},
    displayNames = {},
    dropped = {},
    commands = {},
    exports = {},
    clientEvents = {},
    logs = {},
    errors = 0,
}
local H = Harness

-- Scheduler -------------------------------------------------------------

local threads = {}

function CreateThread(fn)
    threads[#threads + 1] = { co = coroutine.create(fn), wake = H.now }
end
CreateThreadNow = CreateThread

function Wait(ms)
    if not coroutine.isyieldable() then error('Wait() called outside a thread', 2) end
    coroutine.yield(ms or 0)
end

function SetTimeout(ms, fn)
    CreateThread(function()
        Wait(ms)
        fn()
    end)
    return 0
end

function ClearTimeout() end

function GetGameTimer()
    return math.floor(H.now)
end

local function step()
    local list = threads
    threads = {}
    local keep, ran = {}, false
    for _, t in ipairs(list) do
        if t.wake <= H.now then
            ran = true
            local ok, res = coroutine.resume(t.co)
            if not ok then
                H.errors = H.errors + 1
                print('[harness] thread error: ' .. tostring(res))
            elseif coroutine.status(t.co) ~= 'dead' then
                t.wake = H.now + (res or 0)
                keep[#keep + 1] = t
            end
        else
            keep[#keep + 1] = t
        end
    end
    for _, t in ipairs(threads) do keep[#keep + 1] = t end
    threads = keep
    return ran
end

-- Runs threads until `untilFn()` is true or nothing is due before now + maxMs.
function H.run(maxMs, untilFn)
    local limit = H.now + (maxMs or 0)
    for _ = 1, 2000000 do
        if untilFn and untilFn() then return true end
        if not step() then
            local nextWake
            for _, t in ipairs(threads) do
                if not nextWake or t.wake < nextWake then nextWake = t.wake end
            end
            if not nextWake or nextWake > limit then return untilFn == nil end
            H.now = nextWake
        end
    end
    error('scheduler did not settle')
end

Citizen = {
    CreateThread = CreateThread,
    Wait = Wait,
    SetTimeout = SetTimeout,
    Trace = function(s)
        s = s:gsub('\n$', '')
        H.logs[#H.logs + 1] = s
        if H.verbose or s:find('%[ERROR%]') then print('    | ' .. s) end
    end,
}

-- Framework log lines are captured; only warnings and errors are echoed.
local rawPrint = print
function print(...)
    local parts = table.pack(...)
    for i = 1, parts.n do parts[i] = tostring(parts[i]) end
    local line = table.concat(parts, '\t')
    if line:match('^%[%u+%]%[[%w_]+%]') then
        H.logs[#H.logs + 1] = line
        if not H.verbose and not line:find('%[ERROR%]') and not line:find('%[WARN%]') then return end
        line = '    | ' .. line
    end
    rawPrint(line)
end

-- Events ------------------------------------------------------------------

local eventHandlers = {}
local cancelFlag = false

function AddEventHandler(name, fn)
    eventHandlers[name] = eventHandlers[name] or {}
    table.insert(eventHandlers[name], fn)
    return { name = name, fn = fn }
end

function RemoveEventHandler(cookie)
    local list = eventHandlers[cookie.name] or {}
    for i, fn in ipairs(list) do
        if fn == cookie.fn then table.remove(list, i) return end
    end
end

function RegisterNetEvent(name, fn)
    if fn then AddEventHandler(name, fn) end
end
RegisterServerEvent = RegisterNetEvent

function CancelEvent() cancelFlag = true end

-- Fires an event with `source` set; returns true if a handler cancelled it.
function H.fire(name, src, ...)
    local cancelled = false
    for _, fn in ipairs(eventHandlers[name] or {}) do
        local previous = source
        source = src
        cancelFlag = false
        local ok, e = pcall(fn, ...)
        if cancelFlag then cancelled = true end
        source = previous
        if not ok then
            H.errors = H.errors + 1
            print(('[harness] handler for %s failed: %s'):format(name, tostring(e)))
        end
    end
    return cancelled
end

function TriggerEvent(name, ...)
    return H.fire(name, '', ...)
end

-- Arguments are serialised like the real network layer would.
local function wireCopy(...)
    local packed = table.pack(...)
    local out = {}
    for i = 1, packed.n do
        local v = packed[i]
        out[i] = (type(v) == 'table') and json.decode(json.encode(v)) or v
    end
    out.n = packed.n
    return out
end

function TriggerClientEvent(name, target, ...)
    H.clientEvents[#H.clientEvents + 1] = { name = name, target = tonumber(target), args = wireCopy(...) }
end

function TriggerLatentClientEvent(name, target, _, ...)
    TriggerClientEvent(name, target, ...)
end

function H.eventsFor(target, name)
    local out = {}
    for _, e in ipairs(H.clientEvents) do
        if (e.target == target or e.target == -1) and (not name or e.name == name) then out[#out + 1] = e end
    end
    return out
end

function H.clearEvents()
    H.clientEvents = {}
end

-- Players -----------------------------------------------------------------

function H.connect(id, name, license)
    H.players[id] = { name = name, license = license }
    H.fire('playerJoining', id, '')
end

function H.disconnect(id, reason)
    if not H.players[id] then return end
    H.fire('playerDropped', id, reason or 'Exiting')
    H.players[id] = nil
end

function GetPlayers()
    local ids = {}
    for id in pairs(H.players) do ids[#ids + 1] = id end
    table.sort(ids)
    for i, id in ipairs(ids) do ids[i] = tostring(id) end
    return ids
end

function DoesPlayerExist(id) return H.players[tonumber(id)] ~= nil end
function GetPlayerName(id) local p = H.players[tonumber(id)] return p and p.name or nil end

function GetPlayerIdentifierByType(id, kind)
    local p = H.players[tonumber(id)]
    if p and kind == 'license' then return p.license end
    return nil
end

function GetPlayerIdentifiers(id)
    local p = H.players[tonumber(id)]
    return p and { p.license, 'ip:127.0.0.1' } or {}
end

function DropPlayer(id, reason)
    H.dropped[tonumber(id)] = reason
    H.disconnect(tonumber(id), reason)
end

function SetPlayerRoutingBucket(id, bucket) H.buckets[tonumber(id)] = bucket end
function GetPlayerRoutingBucket(id) return H.buckets[tonumber(id)] or 0 end
function SetPlayerDisplayName(id, name) H.displayNames[tonumber(id)] = name end

H.state = {}
function Player(id)
    return {
        state = {
            set = function(_, key, value) H.state[tostring(id) .. ':' .. key] = value end,
        },
    }
end

function IsPlayerAceAllowed(id, object)
    local a = H.aces[tonumber(id)]
    return a ~= nil and (a[object] == true or a['*'] == true)
end

function H.setServerCoords(enabled)
    H.serverCoords = enabled
    if enabled then
        GetPlayerPed = function(id) return tonumber(id) end
        GetEntityCoords = function(ped)
            local p = H.positions[ped]
            if not p then return { x = 0.0, y = 0.0, z = 0.0 } end
            return { x = p.x, y = p.y, z = p.z }
        end
    else
        GetPlayerPed = nil
        GetEntityCoords = nil
    end
end

-- Commands, convars, resources --------------------------------------------

function RegisterCommand(name, fn, restricted)
    H.commands[name] = { fn = fn, restricted = restricted == true }
end

-- Runs a command line as player `src` (0 = console), honouring the restricted flag.
function H.command(src, line)
    local name = line:match('^/?(%S+)')
    local c = H.commands[name]
    if not c then return false, 'unknown command' end
    if c.restricted and src ~= 0 and not IsPlayerAceAllowed(src, 'command.' .. name) then
        return false, 'denied'
    end
    local args = {}
    for word in line:gmatch('%S+') do args[#args + 1] = word end
    table.remove(args, 1)
    c.fn(src, args, line:gsub('^/', ''))
    return true
end

function GetConvar(name, default) return H.convars[name] or default end
function GetCurrentResourceName() return 'lcore-core' end

-- Resource files, kept in memory.
H.files = {}
function LoadResourceFile(res, path) return H.files[res .. '/' .. path] end
function SaveResourceFile(res, path, data, len)
    H.files[res .. '/' .. path] = data
    return true
end
function GetInvokingResource() return H.invoker end
function IsDuplicityVersion() return true end

-- Callable table, like VI:MP's (and FiveM's) exports.
exports = setmetatable({}, { __call = function(_, name, fn) H.exports[name] = fn end })

-- Database ----------------------------------------------------------------

function VimpDbQuery(sql, params)
    local raw = __sqlite(sql, params ~= nil and json.encode(params) or '')
    local res = json.decode(raw)
    if res.error then error(res.error, 2) end
    if res.kind == 'rows' then
        if H.dbMode == 'array' then
            local rows = {}
            for i, r in ipairs(res.rows) do
                local a = {}
                for ci, col in ipairs(res.cols) do a[ci] = r[col] end
                rows[i] = a
            end
            return rows, res.cols
        end
        return res.rows, res.cols
    end
    return { affectedRows = res.affectedRows, insertId = res.insertId, changedRows = res.affectedRows }
end

-- Loading -----------------------------------------------------------------

function H.parseManifest(src)
    local m = { shared = {}, server = {}, client = {}, files = {}, meta = {} }
    local function list(key)
        return function(t)
            for _, v in ipairs(type(t) == 'table' and t or { t }) do m[key][#m[key] + 1] = v end
        end
    end
    local env = {
        shared_scripts = list('shared'), shared_script = list('shared'),
        server_scripts = list('server'), server_script = list('server'),
        client_scripts = list('client'), client_script = list('client'),
        files = list('files'), file = list('files'),
    }
    setmetatable(env, { __index = function(_, k) return function(v) m.meta[k] = v end end })
    assert(load(src, '@fxmanifest.lua', 't', env))()
    return json.encode(m)
end

function H.loadFile(path, code)
    local fn, e = load(code, '@' .. path, 't')
    if not fn then error(e, 0) end
    fn()
end

function H.compileOnly(path, code)
    local fn, e = load(code, '@' .. path, 't')
    if not fn then error(e, 0) end
end

-- Test driving ------------------------------------------------------------

local requestId = 0

-- Sends an RPC as player `src` and waits (virtually) for the reply. Call from a thread.
function H.rpc(src, name, payload)
    requestId = requestId + 1
    local id = requestId
    local copy = wireCopy(payload)[1]
    H.fire('lcore-core:rpc', src, name, id, copy)
    for _ = 1, 1000 do
        for _, e in ipairs(H.clientEvents) do
            if e.name == 'lcore-core:rpc:result' and e.target == src and e.args[1] == id then
                return e.args[2]
            end
        end
        if not H.players[src] then return { ok = false, error = 'dropped' } end
        Wait(0)
    end
    return { ok = false, error = 'no_reply' }
end

function H.pushes(src, event)
    local out = {}
    for _, e in ipairs(H.eventsFor(src, 'lcore-core:push')) do
        if e.args[1] == event then out[#out + 1] = e.args[2] end
    end
    return out
end

function H.chatLines(src)
    local out = {}
    for _, e in ipairs(H.eventsFor(src, 'chat:addMessage')) do out[#out + 1] = e.args[1] end
    return out
end

function H.boot()
    -- Faster hashing for the run; the crypto suite checks real vectors separately.
    LCore.Config.Server.accounts.pbkdf2Iterations = 2000
    H.fire('onResourceStart', '', 'lcore-core')
    H.run(0)
end

function H.runTests()
    local summary
    CreateThread(function()
        summary = LCore.Tests.run(nil, function(line) print(line) end)
    end)
    H.run(10 ^ 12, function() return summary ~= nil end)
    summary = summary or { passed = 0, failed = 1, failures = { 'test thread did not finish' } }
    summary.harnessErrors = H.errors
    return json.encode(summary)
end
