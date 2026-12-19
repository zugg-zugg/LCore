-- Emulation of the VI:MP server runtime used by the offline test runner.
-- Only what the lcore-* resources use is emulated, following VI:MP's documented behaviour:
-- events with `source`, net events, commands with ACE-restricted flag, routing buckets,
-- display names, a cooperative thread scheduler with virtual time, and VimpDbQuery backed
-- by a real SQLite database (node:sqlite, via __sqlite()).
--
-- Resources: each one gets its own globals (an environment over this file's), as each has
-- its own Lua state in VI:MP. Exports and function references between resources behave as
-- the in-game probe (tools/probe) found: tables arrive as copies, errors arrive as text,
-- GetInvokingResource names the caller, and the called code may not Wait().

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

-- H.current is the resource whose code is running; threads and event handlers remember theirs.
function CreateThread(fn)
    threads[#threads + 1] = { co = coroutine.create(fn), wake = H.now, owner = H.current }
end
CreateThreadNow = CreateThread

-- > 0 while code runs inside a call from another resource (export or function reference).
H.crossDepth = 0
local rawIsYieldable = coroutine.isyieldable
coroutine.isyieldable = function() return H.crossDepth == 0 and rawIsYieldable() end

function Wait(ms)
    -- In game such a Wait makes the export return nil (probed); here it is an error, so it shows.
    if H.crossDepth > 0 then error('Wait() inside a call from another resource: VI:MP exports cannot wait', 2) end
    if not rawIsYieldable() then error('Wait() called outside a thread', 2) end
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
            local prev = H.current
            H.current = t.owner
            local ok, res = coroutine.resume(t.co)
            H.current = prev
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
    table.insert(eventHandlers[name], { fn = fn, owner = H.current })
    return { name = name, fn = fn }
end

function RemoveEventHandler(cookie)
    local list = eventHandlers[cookie.name] or {}
    for i, h in ipairs(list) do
        if h.fn == cookie.fn then table.remove(list, i) return end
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
    for _, h in ipairs(eventHandlers[name] or {}) do
        local previous, prevCurrent = source, H.current
        source = src
        H.current = h.owner
        cancelFlag = false
        local ok, e = pcall(h.fn, ...)
        if cancelFlag then cancelled = true end
        source = previous
        H.current = prevCurrent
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
    if p and kind == 'discord' then return p.discord end
    return nil
end

function GetPlayerIdentifiers(id)
    local p = H.players[tonumber(id)]
    if not p then return {} end
    local ids = { p.license, 'ip:127.0.0.1' }
    if p.discord then ids[#ids + 1] = p.discord end
    return ids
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
    H.commands[name] = { fn = fn, restricted = restricted == true, owner = H.current }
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
    local prev = H.current
    H.current = c.owner
    c.fn(src, args, line:gsub('^/', ''))
    H.current = prev
    return true
end

function GetConvar(name, default) return H.convars[name] or default end
function GetCurrentResourceName() return 'harness' end

-- Resource files, kept in memory.
H.files = {}
-- Saved files first, then the resource's file on disk (read by run.js), as on a server.
function LoadResourceFile(res, path)
    local saved = H.files[res .. '/' .. path]
    if saved ~= nil then return saved end
    if __readResourceFile and not path:find('..', 1, true) then return __readResourceFile(res, path) end
    return nil
end
function SaveResourceFile(res, path, data, len)
    H.files[res .. '/' .. path] = data
    return true
end
function GetInvokingResource() return H.invoker end
function IsDuplicityVersion() return true end

-- Resources -----------------------------------------------------------------

H.resources = {}
H.resourceOrder = {}

function GetResourceState(name)
    local r = H.resources[name]
    if not r then return 'missing' end
    return r.started and 'started' or 'starting'
end

local crossCall

-- Copies a value across resources: tables are copied, functions become references that
-- run as calls into `owner`. As in VI:MP (prelude.lua) and FiveM, a function arrives as a
-- callable table holding __cfx_functionReference, not as a Lua function.
local refCount = 0
local function crossCopy(v, owner, seen)
    local t = type(v)
    if t == 'function' then
        refCount = refCount + 1
        return setmetatable({ __cfx_functionReference = owner .. ':' .. refCount }, {
            __call = function(_, ...) return crossCall(owner, 'function reference', v, ...) end,
        })
    end
    if t == 'table' and getmetatable(v) and getmetatable(v).__call then return v end
    if t ~= 'table' then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, x in pairs(v) do out[crossCopy(k, owner, seen)] = crossCopy(x, owner, seen) end
    return out
end

local function packCopy(owner, ...)
    local p = table.pack(...)
    for i = 1, p.n do p[i] = crossCopy(p[i], owner) end
    return p
end

-- Runs fn (owned by `target`) for the current resource: copied arguments, the caller as
-- GetInvokingResource, no waiting, and errors raised again as text.
crossCall = function(target, what, fn, ...)
    local caller = H.current
    local args = packCopy(caller, ...)
    local prevInvoker, prevCurrent = H.invoker, H.current
    H.invoker, H.current = caller, target
    H.crossDepth = H.crossDepth + 1
    local r = table.pack(pcall(fn, table.unpack(args, 1, args.n)))
    H.crossDepth = H.crossDepth - 1
    H.invoker, H.current = prevInvoker, prevCurrent
    if not r[1] then
        error(('An error occurred while calling %s in resource `%s`:\n%s'):format(what, tostring(target), tostring(r[2])), 0)
    end
    local out = packCopy(target, table.unpack(r, 2, r.n))
    return table.unpack(out, 1, out.n)
end

local function exportsFor(res)
    return setmetatable({}, {
        __call = function(_, name, fn) res.exports[name] = fn end,
        __index = function(_, targetName)
            return setmetatable({}, {
                __index = function(_, fnName)
                    return function(_, ...)
                        local target = H.resources[targetName]
                        local fn = target and target.started ~= nil and target.exports[fnName]
                        if not fn then
                            error(('No such export %s in resource %s'):format(tostring(fnName), tostring(targetName)), 2)
                        end
                        return crossCall(targetName, 'export `' .. fnName .. '`', fn, ...)
                    end
                end,
            })
        end,
    })
end

-- A resource's own globals; everything else comes from this file's.
function H.newResource(name)
    local res = { name = name, exports = {}, started = false }
    local env = setmetatable({}, { __index = _G })
    env.GetCurrentResourceName = function() return name end
    env.exports = exportsFor(res)
    res.env = env
    H.resources[name] = res
    H.resourceOrder[#H.resourceOrder + 1] = name
    return res
end

-- Marks a resource started and tells every resource, as VI:MP does.
function H.startResource(name)
    H.resources[name].started = true
    H.fire('onResourceStart', '', name)
end

-- The environment of a resource, for harness code that needs its LCore.
function H.env(name) return H.resources[name].env end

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

function H.loadFile(path, code, resName)
    local env = resName and H.resources[resName].env or _G
    local fn, e = load(code, '@' .. path, 't', env)
    if not fn then error(e, 0) end
    local prev = H.current
    H.current = resName
    fn()
    H.current = prev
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

-- Runs every resource's suites, each in a thread of that resource. lcore-core goes last: its
-- end-to-end suite finishes by stopping lcore-core, which the others need running.
function H.runTests()
    local total = { passed = 0, failed = 0, failures = {} }
    local order = {}
    for _, name in ipairs(H.resourceOrder) do if name ~= 'lcore-core' then order[#order + 1] = name end end
    if H.resources['lcore-core'] then order[#order + 1] = 'lcore-core' end
    for _, name in ipairs(order) do
        local LC = H.resources[name].env.LCore
        if LC and LC.Tests and #LC.Tests.suites > 0 then
            print('== ' .. name)
            local summary
            H.current = name
            CreateThread(function()
                summary = LC.Tests.run(nil, function(line) print(line) end)
            end)
            H.run(10 ^ 12, function() return summary ~= nil end)
            H.current = nil
            summary = summary or { passed = 0, failed = 1, failures = { name .. ': test thread did not finish' } }
            total.passed = total.passed + summary.passed
            total.failed = total.failed + summary.failed
            for _, f in ipairs(summary.failures) do total.failures[#total.failures + 1] = name .. ': ' .. f end
        end
    end
    total.harnessErrors = H.errors
    return json.encode(total)
end
