-- Module registry. A feature registers itself and core never needs editing:
--
--   LCore.Modules.register({
--     name = 'housing',
--     dependsOn = { 'characters', 'economy' },  -- must be running, or this module does not start
--     after = { 'jobs' },              -- optional: started first when present, fine when absent or off
--     required = true,                 -- optional: cannot be switched off (core modules)
--     migrations = { ... },            -- see migrations.lua
--     onStart = function(LCore) end,   -- after its migrations succeed
--     onStop = function(LCore) end,
--   })
--
-- Switching modules off: config/core.lua `modules = { shops = false }`, or in server.cfg
-- `set lcore_modules_off "shops,jobs"`. A switched-off module registers no commands, events
-- or RPCs and its tables are left untouched. Modules that need it are not started either;
-- modules that only list it in `after` keep running without that part
-- (check with LCore.Modules.isStarted(name)).
--
-- At boot, modules are sorted by dependency, migrated and started in order. A module whose
-- dependency failed (or is missing, or forms a cycle) is not started; the rest still run.
--
-- Feature modules live in their own lcore-* resource and register with the same call; there
-- server/lib/module.lua runs them and reports their state here (Mods.report).

LCore.Modules = {}
local Mods = LCore.Modules
local U = LCore.Util

local registry = {}
local order = {}
local booted = false

local function validateDef(def)
    if type(def) ~= 'table' then return 'module definition must be a table' end
    if type(def.name) ~= 'string' or not def.name:match('^[%w_%-]+$') then return 'module needs a name (letters, digits, _ or -)' end
    if registry[def.name] then return ('module "%s" is already registered'):format(def.name) end
    if def.dependsOn ~= nil and type(def.dependsOn) ~= 'table' then return 'dependsOn must be a list' end
    for _, field in ipairs({ 'dependsOn', 'after' }) do
        if def[field] ~= nil and type(def[field]) ~= 'table' then return field .. ' must be a list' end
        for _, d in ipairs(def[field] or {}) do
            if type(d) ~= 'string' then return field .. ' entries must be module names' end
        end
    end
    if def.onStart ~= nil and type(def.onStart) ~= 'function' then return 'onStart must be a function' end
    if def.onStop ~= nil and type(def.onStop) ~= 'function' then return 'onStop must be a function' end
    return nil
end

-- Pure dependency sort (used by boot and tests). Returns sortedNames, problems{name = reason}.
function Mods.sortByDependencies(defs)
    local byName = {}
    for _, d in ipairs(defs) do byName[d.name] = d end
    local sorted, problems, mark = {}, {}, {}

    local function visit(name)
        if mark[name] == 'done' then return problems[name] == nil end
        if mark[name] == 'visiting' then return false, 'cycle' end
        mark[name] = 'visiting'
        -- Optional dependencies only affect order.
        for _, dep in ipairs(byName[name].after or {}) do
            if byName[dep] and mark[dep] ~= 'visiting' then visit(dep) end
        end
        for _, dep in ipairs(byName[name].dependsOn or {}) do
            if not byName[dep] then
                problems[name] = problems[name] or ('missing dependency "' .. dep .. '"')
            else
                local ok, why = visit(dep)
                if not ok then
                    problems[name] = problems[name]
                        or (why == 'cycle' and ('dependency cycle through "' .. dep .. '"') or ('dependency "' .. dep .. '" failed'))
                end
            end
        end
        mark[name] = 'done'
        if problems[name] then return false end
        sorted[#sorted + 1] = name
        return true
    end

    for _, d in ipairs(defs) do
        if not mark[d.name] then visit(d.name) end
    end
    return sorted, problems
end

local function fail(entry, reason)
    entry.state = 'failed'
    entry.error = reason
    LCore.Log.error('modules', 'module "%s" not started: %s', entry.def.name, reason)
    return LCore.err('module_failed', reason)
end

-- Modules switched off by config (modules = { name = false }) or the lcore_modules_off convar.
function Mods.isEnabled(name)
    local entry = registry[name]
    if entry and entry.def.required then return true end
    local cfg = LCore.Config.Core and LCore.Config.Core.modules
    if type(cfg) == 'table' and cfg[name] == false then return false end
    local off = GetConvar and GetConvar('lcore_modules_off', '') or ''
    for item in off:gmatch('[^,%s]+') do
        if item == name then return false end
    end
    return true
end

function Mods.startOne(name)
    local entry = registry[name]
    if not entry then return LCore.err('unknown_module', name) end
    if entry.state == 'started' then return LCore.ok() end
    if not Mods.isEnabled(name) then
        entry.state = 'disabled'
        entry.error = nil
        LCore.Log.info('modules', 'module "%s" is switched off', name)
        return LCore.err('module_disabled', name .. ' is switched off')
    end
    for _, dep in ipairs(entry.def.dependsOn or {}) do
        local d = registry[dep]
        if not d or d.state ~= 'started' then
            local why = d and d.state == 'disabled' and 'is switched off' or 'is not running'
            return fail(entry, ('dependency "%s" %s'):format(dep, why))
        end
    end
    local migrated = LCore.Migrations.apply(name, entry.def.migrations)
    if not migrated.ok then return fail(entry, migrated.message) end
    entry.schemaVersion = migrated.data.to
    if entry.def.onStart then
        local ok, e = pcall(entry.def.onStart, LCore)
        if not ok then return fail(entry, 'onStart failed: ' .. tostring(e)) end
    end
    entry.state = 'started'
    entry.error = nil
    LCore.Hooks.emit('module:started', name)
    return LCore.ok()
end

function Mods.register(def)
    local problem = validateDef(def)
    if problem then
        LCore.Log.error('modules', 'register failed: %s', problem)
        return LCore.err('invalid_module', problem)
    end
    registry[def.name] = { def = def, state = 'registered', owner = def.owner }
    order[#order + 1] = def.name
    if booted then return Mods.startOne(def.name) end
    return LCore.ok()
end

function Mods.bootAll()
    booted = true
    local defs = {}
    for _, name in ipairs(order) do defs[#defs + 1] = registry[name].def end
    local sorted, problems = Mods.sortByDependencies(defs)
    for name, reason in pairs(problems) do fail(registry[name], reason) end
    for _, name in ipairs(sorted) do Mods.startOne(name) end
end

local function stopEntry(entry)
    if entry.state ~= 'started' then return end
    if entry.def.onStop then
        local ok, e = pcall(entry.def.onStop, LCore)
        if not ok then LCore.Log.error('modules', '%s onStop failed: %s', entry.def.name, tostring(e)) end
    end
    entry.state = 'stopped'
end

function Mods.stopAll()
    for i = #order, 1, -1 do stopEntry(registry[order[i]]) end
end

-- Stops and forgets modules registered by another resource that is stopping.
function Mods.removeOwner(owner)
    for i = #order, 1, -1 do
        local entry = registry[order[i]]
        if entry.owner == owner then
            stopEntry(entry)
            registry[order[i]] = nil
            table.remove(order, i)
        end
    end
end

function Mods.isStarted(name)
    return registry[name] ~= nil and registry[name].state == 'started'
end

function Mods.state(name)
    return registry[name] and registry[name].state or nil
end

-- A module that runs in another lcore-* resource (server/lib/module.lua there) reports its
-- state here: core does not start or migrate it, it only lists it and answers moduleState.
function Mods.report(info, owner)
    if type(info.name) ~= 'string' or not info.name:match('^[%w_%-]+$') then
        return LCore.err('invalid_module', 'module needs a name')
    end
    local entry = registry[info.name]
    if entry and not entry.external then
        return LCore.err('invalid_module', ('module "%s" already runs in lcore-core'):format(info.name))
    end
    if not entry then
        entry = { def = { name = info.name }, external = true }
        registry[info.name] = entry
        order[#order + 1] = info.name
    end
    local wasStarted = entry.state == 'started'
    entry.owner = owner
    entry.state = info.state
    entry.schemaVersion = U.toInteger(info.schemaVersion) or 0
    entry.error = info.error
    if info.state == 'started' and not wasStarted then LCore.Hooks.emit('module:started', info.name) end
    return LCore.ok()
end

function Mods.list()
    local out = {}
    for _, name in ipairs(order) do
        local e = registry[name]
        out[#out + 1] = { name = name, state = e.state, schemaVersion = e.schemaVersion or 0, error = e.error, owner = e.owner }
    end
    return out
end

-- Test support: removes a registration without touching the database.
function Mods._forget(name)
    if not registry[name] then return end
    registry[name] = nil
    for i, n in ipairs(order) do
        if n == name then table.remove(order, i) break end
    end
end
