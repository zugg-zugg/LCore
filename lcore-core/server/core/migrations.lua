-- Per-module schema migrations.
--
-- A module declares an ordered list:
--   migrations = {
--     { version = 1, name = 'create_things', up = { 'CREATE TABLE ...', 'CREATE INDEX ...' } },
--     { version = 2, name = 'add_colour', up = function(DB) DB.exec('ALTER TABLE ...') end },
--   }
-- Applied versions are recorded in lcore_schema_migrations (module, version). Each step runs
-- in its own transaction with its bookkeeping row, so a failing step leaves the schema
-- exactly at the previous version. Never edit a released step; add a new version instead.

LCore.Migrations = {}
local M = LCore.Migrations
local DB = LCore.DB
local U = LCore.Util

M.TABLE = 'lcore_schema_migrations'

function M.ensureTable()
    DB.exec([[CREATE TABLE IF NOT EXISTS lcore_schema_migrations (
        module TEXT NOT NULL,
        version INTEGER NOT NULL,
        name TEXT NOT NULL,
        applied_at INTEGER NOT NULL,
        PRIMARY KEY (module, version)
    )]])
end

function M.currentVersion(moduleName)
    local v = DB.value('SELECT MAX(version) AS v FROM lcore_schema_migrations WHERE module = ?', { moduleName }, 'v')
    return U.toInteger(v) or 0
end

-- Checks shape and ordering; returns ok(sortedCopy) or err.
function M.validate(moduleName, migrations)
    if migrations == nil then return LCore.ok({}) end
    if type(migrations) ~= 'table' then
        return LCore.err('invalid_migrations', moduleName .. ': migrations must be a list')
    end
    local sorted, seen = {}, {}
    for i, m in ipairs(migrations) do
        local v = type(m) == 'table' and U.toInteger(m.version) or nil
        if not v or v < 1 then
            return LCore.err('invalid_migrations', ('%s: migration #%d needs a positive integer version'):format(moduleName, i))
        end
        if seen[v] then
            return LCore.err('invalid_migrations', ('%s: duplicate migration version %d'):format(moduleName, v))
        end
        local up = m.up
        if type(up) ~= 'string' and type(up) ~= 'function' and type(up) ~= 'table' then
            return LCore.err('invalid_migrations', ('%s: migration v%d has no `up`'):format(moduleName, v))
        end
        seen[v] = true
        sorted[#sorted + 1] = { version = v, name = m.name or ('v' .. v), up = up }
    end
    table.sort(sorted, function(a, b) return a.version < b.version end)
    return LCore.ok(sorted)
end

local function runStep(step)
    local up = step.up
    if type(up) == 'function' then
        up(DB)
    elseif type(up) == 'string' then
        DB.exec(up)
    else
        for _, sql in ipairs(up) do DB.exec(sql) end
    end
end

-- Applies pending migrations for one module. Returns ok({from, to, applied}) or err.
function M.apply(moduleName, migrations)
    local v = M.validate(moduleName, migrations)
    if not v.ok then return v end
    local okTable, tableErr = pcall(M.ensureTable)
    if not okTable then
        return LCore.err('migration_failed', 'could not create migrations table: ' .. tostring(tableErr))
    end

    local from = M.currentVersion(moduleName)
    local current, applied, latest = from, 0, 0
    for _, step in ipairs(v.data) do
        latest = step.version
        if step.version > current then
            local ok, e = DB.transaction(function()
                runStep(step)
                DB.exec('INSERT INTO lcore_schema_migrations (module, version, name, applied_at) VALUES (?, ?, ?, ?)',
                    { moduleName, step.version, step.name, U.now() })
            end)
            if not ok then
                local abort = DB.parseAbort(e)
                local cause = abort and (abort.message or abort.code) or tostring(e)
                return LCore.err('migration_failed',
                    ('%s v%d (%s) failed: %s'):format(moduleName, step.version, step.name, cause),
                    { module = moduleName, version = step.version, from = from, to = current })
            end
            applied = applied + 1
            current = step.version
            LCore.Log.info('migrations', '%s: applied v%d %s', moduleName, step.version, step.name)
        end
    end
    if current > latest and latest > 0 then
        LCore.Log.warn('migrations', '%s: database is at v%d but the code only knows up to v%d', moduleName, current, latest)
    end
    return LCore.ok({ from = from, to = current, applied = applied })
end

function M.status()
    local okTable = pcall(M.ensureTable)
    if not okTable then return {} end
    return DB.select('SELECT module, MAX(version) AS version FROM lcore_schema_migrations GROUP BY module ORDER BY module')
end
