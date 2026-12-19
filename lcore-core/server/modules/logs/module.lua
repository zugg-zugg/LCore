-- Logs: one lcore_core_logs table for every lcore-* resource, written in batches, plus error
-- reports from servers and clients. Based on Dashing's dashing_utils (server/logs.lua,
-- shared/errors.lua).
--
--   LCore.Logs.add('shop:buy', src, { item = 'bread', price = 6 })   category, player (or nil), data
--   LCore.reportError(where, err)         logs 'error:<resource>' once per repeat window
--
-- Other resources: exports['lcore-core']:log(category, src, data) and :reportError(where, err),
-- or LCore.Logs / LCore.reportError through the bridge. Rows carry the account and character
-- the player had at the time; with no player, data.character and data.accountId fill them.
--
-- Severity and retention come from the most specific policy: an exact name in
-- Config.Server.logs.categories, then a module's Logs.define of that name, then a family
-- ('admin:*') in the config, then a module's family, then the defaults. Rows older than their
-- retention are deleted in small chunks every purgeEveryMinutes.
--
-- Data fields are named the same everywhere so filters and alert rules can rely on them:
--   character, accountId, target (character acted on), actor ('console' or name#src),
--   amount / delta / balance, account ('cash'|'bank'), item, count, reason, ok, error.
--
-- Readers (the panel, the alert relay) page forward with Logs.after(lastId, limit): ids only
-- grow, so a reader that keeps its last id never misses or repeats a row.

local DB, U = LCore.DB, LCore.Util

LCore.Logs = {}
local Logs = LCore.Logs

local queue = {}
local started = false
local seenErrors = {}
local clientErrors = {}

local function cfg()
    return LCore.Config.Server.logs
end

local SEVERITIES = { info = 1, notice = 2, warn = 3, high = 4, critical = 5 }
Logs.severities = SEVERITIES

-- Policies: config first (exact name, then family 'prefix:*'), then module defaults.
local defined, policyCache = {}, {}

local seenCategories
function Logs.policy(category)
    if cfg().categories ~= seenCategories then policyCache, seenCategories = {}, cfg().categories end
    local cached = policyCache[category]
    if cached then return cached end
    local family = category:match('^([^:]+):')
    family = family and (family .. ':*')
    -- Each setting from the most specific place that has it.
    -- An exact name beats a family; between the two places, config beats the module.
    local sources = { (cfg().categories or {})[category], defined[category],
        family and (cfg().categories or {})[family], family and defined[family] }
    local function pick(key)
        for i = 1, 4 do
            local src = sources[i]
            if src and src[key] ~= nil then return src[key] end
        end
        return nil
    end
    local p = { severity = pick('severity') or 'info', retainDays = tonumber(pick('retainDays')) or cfg().retainDays }
    if not SEVERITIES[p.severity] then p.severity = 'info' end
    policyCache[category] = p
    return p
end

-- A module's default policy for its categories; server config still wins.
function Logs.define(category, policy)
    if type(category) ~= 'string' or type(policy) ~= 'table' then return false end
    defined[category] = { severity = policy.severity, retainDays = tonumber(policy.retainDays) }
    policyCache = {}
    return true
end

local function encode(data)
    if data == nil then return nil end
    local text
    if type(data) == 'table' then
        local ok, out = pcall(json.encode, data)
        text = ok and out or tostring(data)
    else
        text = tostring(data)
    end
    return U.utf8Truncate(text, cfg().maxDataLength)
end

function Logs.flush()
    if #queue == 0 or not started then return end
    local batch = queue
    queue = {}
    local ok, e = DB.transaction(function()
        for _, row in ipairs(batch) do
            DB.insertRow('lcore_core_logs', row)
        end
    end)
    if not ok then LCore.Log.error('logs', 'could not write %d log rows: %s', #batch, tostring(e)) end
end

function Logs.add(category, src, data, resource)
    if type(category) ~= 'string' or category == '' then return false end
    src = tonumber(src)
    if src == 0 then src = nil end
    local s = src and LCore.Sessions.get(src)
    category = category:sub(1, 48)
    local t = type(data) == 'table' and data or {}
    local row = {
        created_at = LCore.Platform.now(),
        category = category,
        severity = Logs.policy(category).severity,
        resource = tostring(resource or LCore.resource):sub(1, 64),
        src = src,
        account_id = (s and s.accountId) or U.toInteger(t.accountId) or nil,
        character_id = (s and s.character and s.character.id) or U.toInteger(t.character) or nil,
        data = encode(data),
    }
    queue[#queue + 1] = row
    local console = cfg().console
    if console == true or (type(console) == 'table' and console[category]) then
        LCore.Log.info('log', '%s | %s | src %s | char %s | %s', row.category, row.resource, src or '-', row.character_id or '-', row.data or '')
    end
    if #queue >= cfg().maxBatch then Logs.flush() end
    return true
end

local function whereOf(filter, where, params)
    if filter.category then where[#where + 1] = 'category LIKE ?' params[#params + 1] = filter.category end
    if filter.characterId then where[#where + 1] = 'character_id = ?' params[#params + 1] = U.toInteger(filter.characterId) end
    if filter.accountId then where[#where + 1] = 'account_id = ?' params[#params + 1] = U.toInteger(filter.accountId) end
    if filter.resource then where[#where + 1] = 'resource = ?' params[#params + 1] = tostring(filter.resource) end
    if filter.since then where[#where + 1] = 'created_at >= ?' params[#params + 1] = U.toInteger(filter.since) end
    if filter.minSeverity and SEVERITIES[filter.minSeverity] then
        local names = {}
        for name, rank in pairs(SEVERITIES) do
            if rank >= SEVERITIES[filter.minSeverity] then names[#names + 1] = name end
        end
        table.sort(names)
        where[#where + 1] = 'severity IN (' .. string.rep('?', #names, ', ') .. ')'
        for _, n in ipairs(names) do params[#params + 1] = n end
    end
    return where, params
end

local function limitOf(n)
    return math.max(1, math.min(500, U.toInteger(n) or 50))
end

-- Recent rows, newest first.
-- filter: { category = 'error:%' (LIKE), characterId, accountId, resource, since (unix), minSeverity, limit }
function Logs.recent(filter)
    filter = filter or {}
    local where, params = whereOf(filter, {}, {})
    local sql = 'SELECT * FROM lcore_core_logs' .. (#where > 0 and (' WHERE ' .. table.concat(where, ' AND ')) or '')
        .. ' ORDER BY id DESC LIMIT ' .. limitOf(filter.limit)
    Logs.flush()
    return DB.select(sql, params)
end

-- Rows after lastId, oldest first, for readers that follow the log (same filters as recent).
function Logs.after(lastId, limit, filter)
    local where, params = { 'id > ?' }, { U.toInteger(lastId) or 0 }
    whereOf(filter or {}, where, params)
    Logs.flush()
    return DB.select('SELECT * FROM lcore_core_logs WHERE ' .. table.concat(where, ' AND ')
        .. ' ORDER BY id ASC LIMIT ' .. limitOf(limit), params)
end

-- Retention ----------------------------------------------------------------------

local function join(a, b)
    local out = {}
    for _, v in ipairs(a) do out[#out + 1] = v end
    for _, v in ipairs(b) do out[#out + 1] = v end
    return out
end

-- Deletes rows older than cutoff matching `cond` in id ranges of purgeChunk, so no single
-- statement holds the database for long. Plain SQL that MySQL and SQLite both accept.
local function purgeWhere(cond, condParams, cutoff)
    local bounds = DB.single('SELECT MIN(id) AS lo, MAX(id) AS hi FROM lcore_core_logs WHERE created_at < ?' .. cond,
        join({ cutoff }, condParams))
    local lo, hi = bounds and U.toInteger(bounds.lo), bounds and U.toInteger(bounds.hi)
    if not lo then return 0 end
    local chunk, removed = math.max(100, U.toInteger(cfg().purgeChunk) or 1000), 0
    while lo <= hi do
        local res = DB.exec('DELETE FROM lcore_core_logs WHERE id >= ? AND id < ? AND created_at < ?' .. cond,
            join({ lo, lo + chunk, cutoff }, condParams))
        removed = removed + (res.affectedRows or 0)
        lo = lo + chunk
        if lo <= hi and coroutine.isyieldable() then Wait(0) end
    end
    return removed
end

-- Each configured or defined category with its own retention is purged on its own: exact
-- names first, then families (minus the exact names inside them), then everything else with
-- the default. Returns the number of rows removed.
function Logs.purge(now)
    Logs.flush()
    now = now or LCore.Platform.now()
    local day = 86400
    local names, seen = {}, {}
    for _, map in ipairs({ cfg().categories or {}, defined }) do
        for name in pairs(map) do
            if not seen[name] then seen[name] = true names[#names + 1] = name end
        end
    end
    table.sort(names)
    local exact, families = {}, {}
    for _, name in ipairs(names) do
        local prefix = name:match('^(.-:)%*$')
        local days = Logs.policy(prefix and (prefix .. '*') or name).retainDays
        if prefix then families[#families + 1] = { prefix = prefix, days = days }
        else exact[#exact + 1] = { name = name, days = days } end
    end
    local removed, outside, outsideParams = 0, {}, {}
    local function keepOut(sql, value) outside[#outside + 1] = sql outsideParams[#outsideParams + 1] = value end
    for _, e in ipairs(exact) do
        if (tonumber(e.days) or 0) > 0 then
            removed = removed + purgeWhere(' AND category = ?', { e.name }, now - e.days * day)
        end
        keepOut('category <> ?', e.name)
    end
    for _, f in ipairs(families) do
        local cond, params = { ' AND category LIKE ?' }, { f.prefix .. '%' }
        for _, e in ipairs(exact) do
            if e.name:sub(1, #f.prefix) == f.prefix then cond[#cond + 1] = ' AND category <> ?' params[#params + 1] = e.name end
        end
        if (tonumber(f.days) or 0) > 0 then
            removed = removed + purgeWhere(table.concat(cond), params, now - f.days * day)
        end
        keepOut('category NOT LIKE ?', f.prefix .. '%')
    end
    if (tonumber(cfg().retainDays) or 0) > 0 then
        local cond = #outside > 0 and (' AND ' .. table.concat(outside, ' AND ')) or ''
        removed = removed + purgeWhere(cond, outsideParams, now - cfg().retainDays * day)
    end
    if removed > 0 then LCore.Log.info('logs', 'retention removed %d old log rows', removed) end
    return removed
end

-- Errors ---------------------------------------------------------------------------

local function fresh(key)
    local now = LCore.Platform.timer()
    if seenErrors[key] and now - seenErrors[key] < cfg().errorRepeatMs then return false end
    seenErrors[key] = now
    return true
end

-- owner: the resource the error came from (defaults to the one calling).
function LCore.reportError(where, err, owner, src, side)
    owner = tostring(owner or LCore.resource):sub(1, 40)
    where = tostring(where or '?'):sub(1, 120)
    err = tostring(err or '?'):sub(1, cfg().errorMaxLength)
    if not fresh(('%s|%s|%s|%s'):format(owner, where, err:sub(1, 120), tostring(src))) then return end
    Logs.add('error:' .. owner, src, { side = side or 'server', where = where, error = err }, owner)
end

LCore.Modules.register({
    name = 'logs',
    required = true,
    migrations = {
        {
            version = 1,
            name = 'create_logs',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_core_logs (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    created_at INTEGER NOT NULL,
                    category VARCHAR(48) NOT NULL,
                    resource VARCHAR(64) NOT NULL,
                    src INTEGER NULL,
                    account_id INTEGER NULL,
                    character_id INTEGER NULL,
                    data TEXT NULL
                )]],
                'CREATE INDEX idx_lcore_core_logs_category ON lcore_core_logs (category, created_at)',
                'CREATE INDEX idx_lcore_core_logs_character ON lcore_core_logs (character_id, created_at)',
            },
        },
        {
            version = 2,
            name = 'logs_severity_and_retention',
            up = {
                "ALTER TABLE lcore_core_logs ADD COLUMN severity VARCHAR(12) NOT NULL DEFAULT 'info'",
                'CREATE INDEX idx_lcore_core_logs_created ON lcore_core_logs (created_at)',
                'CREATE INDEX idx_lcore_core_logs_account ON lcore_core_logs (account_id, created_at)',
            },
        },
    },
    onStart = function()
        started = true
        Logs.flush()
        CreateThread(function()
            while started do
                Wait(cfg().flushMs)
                Logs.flush()
            end
        end)
        CreateThread(function()
            Wait(60000)
            while started do
                local ok, e = pcall(Logs.purge)
                if not ok then LCore.Log.error('logs', 'retention failed: %s', tostring(e)) end
                Wait(math.max(5, tonumber(cfg().purgeEveryMinutes) or 60) * 60000)
            end
        end)
    end,
    onStop = function()
        Logs.flush()
        started = false
    end,
})

-- Clients report their own script errors (LCoreClient.reportError); limited per player.
-- Client trace lines (spawn steps, the login page): printed to the server window, and so
-- to server-logs\*.log, at most 120 a minute per player.
local traces = {}
RegisterNetEvent('lcore-core:trace', function(text)
    local src = tonumber(source)
    if not src or type(text) ~= 'string' then return end
    local now = LCore.Platform.timer()
    local t = traces[src]
    if not t or now - t.start > 60000 then
        t = { start = now, n = 0 }
        traces[src] = t
    end
    t.n = t.n + 1
    if t.n > 120 then return end
    LCore.Log.info('trace', '%s (%d): %s', LCore.Platform.getName(src) or '?', src, text:sub(1, 300))
end)

RegisterNetEvent('lcore-core:clientError', function(owner, where, err)
    local src = tonumber(source)
    if not src then return end
    local now = LCore.Platform.timer()
    local c = clientErrors[src]
    if not c or now - c.start > 60000 then
        c = { start = now, n = 0 }
        clientErrors[src] = c
    end
    if c.n >= cfg().clientErrorsPerMinute then return end
    c.n = c.n + 1
    if type(owner) ~= 'string' or not owner:match('^[%w_%-]+$') then owner = 'client' end
    LCore.reportError(where, err, owner, src, 'client')
end)

AddEventHandler('playerDropped', function()
    clientErrors[tonumber(source) or -1] = nil
end)
