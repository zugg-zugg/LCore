-- Mock of the VI:MP server runtime for offline tests. It emulates only what
-- server/adapter.lua calls, following VI:MP's documented behaviour: events with `source`,
-- net events, commands, players with positions/buckets/ACE, state bags, exports, a
-- cooperative scheduler on virtual time, VimpDbQuery on real SQLite (via __sqlite from the
-- Node runner) and resource files in memory.

Mock = {
    now = 0,            -- virtual milliseconds (GetGameTimer)
    baseSec = 1797541445, -- os.time() = baseSec + virtual seconds elapsed
    players = {},       -- id -> { name, license, pos = {x,y,z} | nil, bucket, aces = {} }
    clientEvents = {},  -- { name, target, args }
    commands = {},
    executed = {},      -- lines passed to ExecutePlayerCommand
    files = {},         -- "resource/path" -> data
    state = {},         -- "id:key" -> value
    errors = 0,
    framework = nil,    -- set to a table to emulate lcore-core's exports
    hasExecute = true,
    hasCoords = true,
    hasBucket = true,
    invoker = nil,
}
local M = Mock

-- Scheduler ---------------------------------------------------------------------------------

local threads = {}

function CreateThread(fn)
    threads[#threads + 1] = { co = coroutine.create(fn), wake = M.now }
end

function Wait(ms)
    if not coroutine.isyieldable() then error('Wait() outside a thread', 2) end
    coroutine.yield(ms or 0)
end

function SetTimeout(ms, fn)
    CreateThread(function() Wait(ms) fn() end)
    return 0
end

function GetGameTimer() return math.floor(M.now) end

local function step()
    local list = threads
    threads = {}
    local keep, ran = {}, false
    for _, t in ipairs(list) do
        if t.wake <= M.now then
            ran = true
            local ok, res = coroutine.resume(t.co)
            if not ok then
                M.errors = M.errors + 1
                print('[mock] thread error: ' .. tostring(res))
            elseif coroutine.status(t.co) ~= 'dead' then
                t.wake = M.now + (res or 0)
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

-- Advances virtual time by `ms`, running every thread that becomes due.
function M.advance(ms)
    local limit = M.now + (ms or 0)
    for _ = 1, 1000000 do
        if not step() then
            local nextWake
            for _, t in ipairs(threads) do
                if not nextWake or t.wake < nextWake then nextWake = t.wake end
            end
            if not nextWake or nextWake > limit then
                M.now = limit
                return
            end
            M.now = nextWake
        end
    end
    error('scheduler did not settle')
end

local realTime = os.time
os.time = function(t)
    if t then return realTime(t) end
    return M.baseSec + math.floor(M.now / 1000)
end

-- Logging: captured, echoed only for errors.
M.logs = {}
local rawPrint = print
function print(...)
    local parts = table.pack(...)
    for i = 1, parts.n do parts[i] = tostring(parts[i]) end
    local line = table.concat(parts, '\t')
    M.logs[#M.logs + 1] = line
    if line:find('%[ERROR%]') or line:find('^%[mock%]') or M.verbose then rawPrint('    | ' .. line) end
end
M.rawPrint = rawPrint

-- Events --------------------------------------------------------------------------------------

local handlers = {}
local cancelled = false

function AddEventHandler(name, fn)
    handlers[name] = handlers[name] or {}
    table.insert(handlers[name], fn)
end

function RegisterNetEvent(name, fn)
    if fn then AddEventHandler(name, fn) end
end

function CancelEvent() cancelled = true end

-- Fires an event with `source` = src. Returns true if a handler cancelled it.
function M.fire(name, src, ...)
    local wasCancelled = false
    for _, fn in ipairs(handlers[name] or {}) do
        local prev = source
        source = src
        cancelled = false
        local ok, e = pcall(fn, ...)
        if cancelled then wasCancelled = true end
        source = prev
        if not ok then
            M.errors = M.errors + 1
            print(('[mock] handler %s failed: %s'):format(name, tostring(e)))
        end
    end
    return wasCancelled
end

function TriggerEvent(name, ...) return M.fire(name, '', ...) end

local function wire(v)
    if type(v) ~= 'table' then return v end
    return json.decode(json.encode(v))
end

function TriggerClientEvent(name, target, ...)
    local packed = table.pack(...)
    local args = {}
    for i = 1, packed.n do args[i] = wire(packed[i]) end
    M.clientEvents[#M.clientEvents + 1] = { name = name, target = tonumber(target), args = args }
end

-- Events a client received (target matches or -1), optionally by name.
function M.received(target, name)
    local out = {}
    for _, e in ipairs(M.clientEvents) do
        if (e.target == target or e.target == -1) and (not name or e.name == name) then out[#out + 1] = e end
    end
    return out
end

-- Chat payloads (lcore-rpchat:msg) a client received.
function M.messages(target)
    local out = {}
    for _, e in ipairs(M.received(target, 'lcore-rpchat:msg')) do out[#out + 1] = e.args[1] end
    return out
end

-- Plain text of the last message a client received, or nil.
function M.lastText(target)
    local list = M.messages(target)
    local m = list[#list]
    if not m then return nil end
    local parts = {}
    for i, s in ipairs(m.segs) do parts[i] = s.v end
    return table.concat(parts), m
end

function M.clearEvents() M.clientEvents = {} end

-- Players -------------------------------------------------------------------------------------

function M.connect(id, name, opts)
    opts = opts or {}
    M.players[id] = {
        name = name, license = opts.license or ('license:' .. string.rep(string.format('%x', id % 16), 8) .. id),
        pos = opts.pos, bucket = opts.bucket or 0, aces = opts.aces or {},
    }
    M.fire('playerJoining', id, '')
end

function M.disconnect(id)
    if not M.players[id] then return end
    M.fire('playerDropped', id, 'Exiting')
    M.players[id] = nil
end

function M.move(id, x, y, z) M.players[id].pos = { x = x, y = y, z = z or 0.0 } end

function GetPlayers()
    local ids = {}
    for id in pairs(M.players) do ids[#ids + 1] = id end
    table.sort(ids)
    for i, id in ipairs(ids) do ids[i] = tostring(id) end
    return ids
end

function GetPlayerName(id)
    local p = M.players[tonumber(id)]
    return p and p.name or nil
end

function GetPlayerIdentifierByType(id, kind)
    local p = M.players[tonumber(id)]
    if p and kind == 'license' then return p.license end
    return nil
end

function GetPlayerIdentifiers(id)
    local p = M.players[tonumber(id)]
    return p and { p.license } or {}
end

function IsPlayerAceAllowed(id, object)
    local p = M.players[tonumber(id)]
    return p ~= nil and (p.aces[object] == true or p.aces['*'] == true)
end

function GetPlayerPed(id) return tonumber(id) end

function GetEntityCoords(ent)
    local p = M.players[tonumber(ent)]
    if not M.hasCoords or not p or not p.pos then return { x = 0.0, y = 0.0, z = 0.0 } end
    return { x = p.pos.x, y = p.pos.y, z = p.pos.z }
end

function GetPlayerRoutingBucket(id)
    local p = M.players[tonumber(id)]
    return p and p.bucket or 0
end

function Player(id)
    return { state = { set = function(_, key, value) M.state[tostring(id) .. ':' .. key] = value end } }
end

-- Commands, convars, resources ------------------------------------------------------------------

function RegisterCommand(name, fn, restricted)
    M.commands[name] = { fn = fn, restricted = restricted == true }
end

-- Runs a command line as VI:MP would when typed into its own chat or console.
function M.command(src, line)
    local name = line:match('^/?(%S+)')
    local c = M.commands[name]
    if not c then return false end
    local args = {}
    for w in line:gmatch('%S+') do args[#args + 1] = w end
    table.remove(args, 1)
    c.fn(src, args, (line:gsub('^/', '')))
    return true
end

function ExecutePlayerCommand(id, line)
    if not M.hasExecute then error('not available') end
    M.executed[#M.executed + 1] = { id = id, line = line }
end

function GetConvar(_, default) return default end
function GetCurrentResourceName() return 'lcore-rpchat' end
function GetInvokingResource() return M.invoker end

function SaveResourceFile(resource, path, data)
    M.files[resource .. '/' .. path] = data
    return true
end

function LoadResourceFile(resource, path)
    return M.files[resource .. '/' .. path]
end

-- exports is callable (register) and indexable (other resources).
M.exported = {}
exports = setmetatable({}, {
    __call = function(_, name, fn) M.exported[name] = fn end,
    __index = function(_, resource)
        if resource == 'lcore-core' then return M.framework end
        return nil
    end,
})

-- Calls one of our own exports the way another resource would (self first).
function M.export(name, ...)
    return M.exported[name](...)
end

-- Database ------------------------------------------------------------------------------------------

M.dbMode = 'keyed'

function VimpDbQuery(sql, params)
    local raw = __sqlite(sql, params ~= nil and json.encode(params) or '')
    local res = json.decode(raw)
    if res.error then error(res.error, 2) end
    if res.kind == 'rows' then
        if M.dbMode == 'array' then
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
    return { affectedRows = res.affectedRows, insertId = res.insertId }
end

-- A fake lcore-core framework. chars: src -> { id, fullName, job, onDuty, items = { name = n } }
function M.useFramework(chars)
    M.chars = chars
    M.framework = {
        getVersion = function() return '1.0.0' end,
        getCharacter = function(_, src)
            local c = M.chars[tonumber(src)]
            return c and { id = c.id, fullName = c.fullName } or nil
        end,
        getCharacterId = function(_, src)
            local c = M.chars[tonumber(src)]
            return c and c.id or nil
        end,
        getJob = function(_, charId)
            for _, c in pairs(M.chars) do
                if c.id == charId then
                    return { ok = true, data = { job = c.job or 'unemployed', onDuty = c.onDuty == true } }
                end
            end
            return { ok = false, error = 'unknown_character' }
        end,
        getItemCount = function(_, charId, item)
            for _, c in pairs(M.chars) do
                if c.id == charId then
                    return { ok = true, data = { item = item, count = (c.items or {})[item] or 0 } }
                end
            end
            return { ok = false }
        end,
    }
end

function M.noFramework()
    M.framework, M.chars = nil, nil
end

-- Resets players, events and every RPChat service between suites.
function M.reset()
    for id in pairs(M.players) do M.disconnect(id) end
    M.players, M.clientEvents, M.executed, M.files, M.state = {}, {}, {}, {}, {}
    M.hasExecute, M.hasCoords, M.hasBucket, M.invoker = true, true, true, nil
    M.noFramework()
    RPChat.Players.reset()
    RPChat.History.reset()
    RPChat.Presence.reset()
    RPChat.Integration.clearCache()
    RPChat.Integration.resetProbe()
    RPChat.Spatial.invalidate()
    for id = 1, 64 do RPChat.RateLimit.forget(id) end
    M.advance(1)
end
