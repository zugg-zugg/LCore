-- Module lifecycle for feature resources. Included as '@lcore-core/server/lib/module.lua'.
-- A feature resource registers its module exactly as one inside lcore-core would:
--
--   LCore.Modules.register({
--     name = 'economy',
--     dependsOn = { 'characters' },   -- core or other lcore-* modules; waited for at start
--     migrations = { ... },            -- run here, recorded in lcore_schema_migrations
--     onStart = function(LCore) end,   -- register hooks, RPCs and commands here
--     onStop = function(LCore) end,
--   })
--
-- Once lcore-core is ready the module is migrated and started, and its state is reported to
-- lcore-core (shown by /lcore). If lcore-core restarts, it forgets this resource's hooks and
-- RPCs, so every module here is stopped and started again. Switching off works as in core:
-- `set lcore_modules_off "shops"` in server.cfg.

if LCore.isCore then return end

local Mods = {}
LCore.Modules = Mods

local order, entries = {}, {}
local DEPENDENCY_WAIT_MS = 20000

local function coreCall(fn, ...)
    local ok, res = pcall(LCore.core[fn], ...)
    if ok then return res end
    return nil
end

function Mods.register(def)
    if type(def) ~= 'table' or type(def.name) ~= 'string' or not def.name:match('^[%w_%-]+$') then
        LCore.Log.error('modules', 'register failed: a module needs a name (letters, digits, _ or -)')
        return LCore.err('invalid_module', 'module needs a name')
    end
    if entries[def.name] then return LCore.err('invalid_module', def.name .. ' is already registered') end
    entries[def.name] = { def = def, state = 'registered' }
    order[#order + 1] = def.name
    return LCore.ok()
end

function Mods.isEnabled(name)
    local cfg = LCore.Config.Core and LCore.Config.Core.modules
    if type(cfg) == 'table' and cfg[name] == false then return false end
    local off = GetConvar and GetConvar('lcore_modules_off', '') or ''
    for item in off:gmatch('[^,%s]+') do
        if item == name then return false end
    end
    return true
end

-- This resource's modules are answered here; any other module by lcore-core.
function Mods.state(name)
    local e = entries[name]
    if e then return e.state end
    return coreCall('moduleState', name)
end

function Mods.isStarted(name)
    return Mods.state(name) == 'started'
end

function Mods.list()
    local out = {}
    for _, name in ipairs(order) do
        local e = entries[name]
        out[#out + 1] = { name = name, state = e.state, schemaVersion = e.schemaVersion or 0, error = e.error }
    end
    return out
end

local function report(e)
    coreCall('reportModule', { name = e.def.name, state = e.state, schemaVersion = e.schemaVersion or 0, error = e.error })
end

local function fail(e, reason)
    e.state, e.error = 'failed', reason
    LCore.Log.error('modules', 'module "%s" not started: %s', e.def.name, reason)
    report(e)
end

-- Waits (in this resource's boot thread) for a dependency in another resource to settle.
local function waitFor(dep)
    local deadline = GetGameTimer() + DEPENDENCY_WAIT_MS
    while true do
        local s = Mods.state(dep)
        if s == 'started' then return true end
        if s == 'disabled' then return false, 'is switched off' end
        if s == 'failed' then return false, 'failed to start' end
        if GetGameTimer() >= deadline then return false, 'is not running' end
        Wait(250)
    end
end

local function startOne(e)
    local name = e.def.name
    if not Mods.isEnabled(name) then
        e.state, e.error = 'disabled', nil
        LCore.Log.info('modules', 'module "%s" is switched off', name)
        return report(e)
    end
    for _, dep in ipairs(e.def.dependsOn or {}) do
        local ok, why = waitFor(dep)
        if not ok then return fail(e, ('dependency "%s" %s'):format(dep, why)) end
    end
    local migrated = LCore.Migrations.apply(name, e.def.migrations)
    if not migrated.ok then return fail(e, migrated.message) end
    e.schemaVersion = migrated.data.to
    if e.def.onStart then
        local ok, err = pcall(e.def.onStart, LCore)
        if not ok then return fail(e, 'onStart failed: ' .. tostring(err)) end
    end
    e.state, e.error = 'started', nil
    LCore.Log.info('modules', 'module %s started, schema v%d', name, e.schemaVersion)
    report(e)
end

local function stopAll()
    for i = #order, 1, -1 do
        local e = entries[order[i]]
        if e.state == 'started' and e.def.onStop then
            local ok, err = pcall(e.def.onStop, LCore)
            if not ok then LCore.Log.error('modules', '%s onStop failed: %s', e.def.name, tostring(err)) end
        end
        if e.state == 'started' then e.state = 'stopped' end
    end
end

local booting = false

local function boot()
    if booting then return end
    booting = true
    CreateThread(function()
        while coreCall('isReady') ~= true do Wait(250) end
        for _, name in ipairs(order) do
            local e = entries[name]
            if e.state ~= 'started' then startOne(e) end
        end
        LCore.ready = true
        booting = false
    end)
end

-- Starts once every script of this resource has loaded (threads run after loading).
boot()

AddEventHandler('onResourceStart', function(res)
    if res == 'lcore-core' then
        LCore.ready = false
        stopAll()
        boot()
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res == LCore.resource then
        stopAll()
    elseif res == 'lcore-core' then
        -- Its sessions, hooks and RPCs are gone; start again when it is back.
        LCore.ready = false
        stopAll()
    end
end)
