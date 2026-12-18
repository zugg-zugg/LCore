-- Engine adapter: the ONLY file that calls VI:MP server functions directly.
-- Feature code calls RPChat.Engine.*; if a VI:MP name changes, fix it here.
--
-- Status of each call against VI:MP 0.3.4's SERVER-API.md:
--   documented  TriggerClientEvent, RegisterNetEvent, AddEventHandler, CancelEvent,
--               RegisterCommand, ExecutePlayerCommand, GetPlayers, GetPlayerName,
--               GetPlayerIdentifierByType, IsPlayerAceAllowed, GetPlayerPed (= server id),
--               GetEntityCoords (last reported position, or 0,0,0), Player(id).state,
--               GetConvar, GetGameTimer, CreateThread, Wait, SetTimeout, VimpDbQuery,
--               SaveResourceFile, LoadResourceFile, GetCurrentResourceName, exports
--   VERIFY      GetPlayerRoutingBucket (FiveM name, used by lcore-core too), GetInvokingResource,
--               os.time/os.date on the server (used by lcore-core, which runs), the exact
--               row shape VimpDbQuery returns (both shapes are handled).

RPChat.Engine = {}
local E = RPChat.Engine

local warned = {}
local function warnOnce(key, msg)
    if warned[key] then return end
    warned[key] = true
    E.log('warn', msg)
end

local function fn(name)
    local f = _G[name]
    if type(f) == 'function' then return f end
    -- CfxLua exposes some natives as callable tables.
    if type(f) == 'table' and getmetatable(f) and getmetatable(f).__call then return f end
    return nil
end

-- Logging ------------------------------------------------------------------

function E.log(level, msg, ...)
    if select('#', ...) > 0 then msg = msg:format(...) end
    local line = ('[lcore-rpchat][%s] %s'):format(level:upper(), msg)
    if type(print) == 'function' then
        print(line)
    elseif Citizen and Citizen.Trace then
        Citizen.Trace(line .. '\n')
    end
end

-- Time ---------------------------------------------------------------------

function E.timeMs()
    return GetGameTimer()
end

function E.now()
    return os.time()
end

-- Scheduling -----------------------------------------------------------------

function E.thread(f) CreateThread(f) end
function E.wait(ms) Wait(ms) end
function E.after(ms, f) return SetTimeout(ms, f) end

-- Every `ms`, run f in a protected call (one failing tick never stops the loop).
function E.every(ms, name, f)
    CreateThread(function()
        while true do
            Wait(ms)
            local ok, e = pcall(f)
            if not ok then E.log('error', '%s tick failed: %s', name, tostring(e)) end
        end
    end)
end

-- Config -------------------------------------------------------------------

function E.convar(name, default)
    local ok, v = pcall(GetConvar, name, default)
    if ok and v ~= nil then return v end
    return default
end

function E.resourceName()
    local f = fn('GetCurrentResourceName')
    return f and f() or 'lcore-rpchat'
end

-- Players ------------------------------------------------------------------

function E.players()
    local out = {}
    local ok, list = pcall(GetPlayers)
    if not ok or type(list) ~= 'table' then return out end
    for _, id in ipairs(list) do
        local n = tonumber(id)
        if n then out[#out + 1] = n end
    end
    return out
end

function E.playerName(src)
    local ok, name = pcall(GetPlayerName, src)
    if ok and type(name) == 'string' and name ~= '' then return name end
    return nil
end

function E.exists(src)
    return E.playerName(src) ~= nil
end

-- "license:<hex>" or nil.
function E.license(src)
    local f = fn('GetPlayerIdentifierByType')
    if f then
        local ok, id = pcall(f, src, 'license')
        if ok and type(id) == 'string' and id ~= '' then
            if not id:find(':', 1, true) then id = 'license:' .. id end
            return id
        end
    end
    local g = fn('GetPlayerIdentifiers')
    if g then
        local ok, ids = pcall(g, src)
        if ok and type(ids) == 'table' then
            for _, v in ipairs(ids) do
                if type(v) == 'string' and v:sub(1, 8) == 'license:' then return v end
            end
        end
    end
    return nil
end

function E.isAceAllowed(src, object)
    if src == 0 then return true end -- server console
    local ok, res = pcall(IsPlayerAceAllowed, src, object)
    return ok and (res == true or res == 1)
end

-- Server-side position: {x, y, z} or nil. VI:MP returns 0,0,0 when it has no position yet;
-- that is treated as unknown.
function E.coords(src)
    local getPed, getCoords = fn('GetPlayerPed'), fn('GetEntityCoords')
    if not getPed or not getCoords then
        warnOnce('coords', 'server-side GetEntityCoords unavailable; using client-reported positions')
        return nil
    end
    local ok, c = pcall(function() return getCoords(getPed(src)) end)
    if not ok or c == nil then return nil end
    local okXYZ, x, y, z = pcall(function() return c.x, c.y, c.z end)
    if not okXYZ or type(x) ~= 'number' or type(y) ~= 'number' or type(z) ~= 'number' then return nil end
    if x == 0 and y == 0 and z == 0 then return nil end
    return { x = x, y = y, z = z }
end

-- VERIFY: GetPlayerRoutingBucket. Missing = everyone shares bucket 0.
function E.bucket(src)
    local f = fn('GetPlayerRoutingBucket')
    if not f then return 0 end
    local ok, b = pcall(f, src)
    return ok and tonumber(b) or 0
end

-- Replicated player state bag value, readable by other resources and clients.
function E.setState(src, key, value)
    pcall(function() Player(src).state:set(key, value, true) end)
end

-- Network --------------------------------------------------------------------

function E.toClient(target, event, ...)
    TriggerClientEvent(event, target, ...)
end

-- Registers a client->server event; handler receives (src, ...).
function E.onNet(event, handler)
    RegisterNetEvent(event, function(...)
        local src = tonumber(source)
        if not src or src <= 0 then return end
        handler(src, ...)
    end)
end

-- Registers a local server event; handler receives (src, ...) with src from `source`.
function E.on(event, handler)
    AddEventHandler(event, function(...)
        handler(tonumber(source), ...)
    end)
end

function E.cancelEvent()
    if fn('CancelEvent') then CancelEvent() end
end

function E.emitLocal(event, ...)
    local f = fn('TriggerEvent')
    if f then pcall(f, event, ...) end
end

-- Commands ---------------------------------------------------------------------

-- handler(src, rawArgsString). restricted=false: our own permission checks run inside.
function E.registerCommand(name, handler)
    RegisterCommand(name, function(src, args, raw)
        src = tonumber(src) or 0
        local rest = ''
        if type(raw) == 'string' then
            rest = raw:gsub('^%s*/?%S+%s*', '', 1)
        elseif type(args) == 'table' then
            rest = table.concat(args, ' ')
        end
        handler(src, rest)
    end, false)
end

-- Runs a command line for a player as if typed into VI:MP's chat ("for custom chat
-- resources" in SERVER-API.md). Returns false if unavailable.
function E.executeCommand(src, line)
    local f = fn('ExecutePlayerCommand')
    if not f then
        warnOnce('exec', 'ExecutePlayerCommand unavailable; unknown commands cannot be forwarded')
        return false
    end
    local ok = pcall(f, src, (line:gsub('^/', '')))
    return ok
end

-- Database -----------------------------------------------------------------------

-- Normalises VimpDbQuery's SELECT result to an array of {column = value} rows. VI:MP
-- documents `rows, cols` but not whether rows are keyed or positional, so both are accepted.
function E.normaliseRows(rows, cols)
    if type(rows) ~= 'table' or type(rows[1]) ~= 'table' then return {} end
    for k in pairs(rows[1]) do
        if type(k) == 'string' then return rows end
    end
    if type(cols) ~= 'table' or #cols == 0 then return rows end
    local names = {}
    for i, c in ipairs(cols) do names[i] = type(c) == 'table' and (c.name or c[1]) or c end
    local out = {}
    for i, r in ipairs(rows) do
        local row = {}
        for ci, name in ipairs(names) do row[name] = r[ci] end
        out[i] = row
    end
    return out
end

-- Runs SQL with bound parameters. Raises on database errors (callers pcall).
-- SELECT returns rows; other statements return the engine's result table.
function E.db(sql, params)
    local a, b
    if params == nil then
        a, b = VimpDbQuery(sql)
    else
        a, b = VimpDbQuery(sql, params)
    end
    if type(a) == 'table' and (a.affectedRows ~= nil or a.insertId ~= nil or a.changedRows ~= nil) then
        return a
    end
    return E.normaliseRows(a, b)
end

function E.hasDb()
    return fn('VimpDbQuery') ~= nil
end

-- Files ----------------------------------------------------------------------------

function E.saveFile(resource, path, data)
    local f = fn('SaveResourceFile')
    if not f then return false, 'SaveResourceFile unavailable' end
    local ok, res = pcall(f, resource, path, data, #data)
    if not ok then return false, tostring(res) end
    return res ~= false
end

function E.loadFile(resource, path)
    local f = fn('LoadResourceFile')
    if not f then return nil end
    local ok, data = pcall(f, resource, path)
    if ok and type(data) == 'string' then return data end
    return nil
end

-- Cross-resource ---------------------------------------------------------------------

function E.export(name, f)
    if exports == nil then return false end
    local ok, e = pcall(exports, name, f)
    if not ok then E.log('error', 'export %s failed: %s', name, tostring(e)) end
    return ok
end

-- exports[resource] or nil.
function E.exportsOf(resource)
    if exports == nil then return nil end
    local ok, t = pcall(function() return exports[resource] end)
    if ok then return t end
    return nil
end

function E.invokingResource()
    local f = fn('GetInvokingResource')
    if not f then return nil end
    local ok, r = pcall(f)
    return ok and r or nil
end

-- Random numbers (one place, so tests can make them deterministic).
function E.random()
    return math.random()
end
