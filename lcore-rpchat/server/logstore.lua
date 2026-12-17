-- Server chat log and persisted mutes, stored in VI:MP's shared SQLite database (vimp.db).
--
-- Writes are buffered and flushed in one transaction every logging.flushMs, so a busy
-- server does one database round per interval instead of one per message. Retention runs
-- at start and hourly. Search uses the same filters as the log-file parser
-- (RPChat.LogFormat), and export writes LCRP1 lines a parser can read back.

RPChat.LogStore = {}
local LS = RPChat.LogStore
local E, LF = RPChat.Engine, RPChat.LogFormat

local buffer = {}
local ready = false

local function cfg() return RPChat.Config.logging end

local SCHEMA = {
    [[CREATE TABLE IF NOT EXISTS lcore_rpchat_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ts INTEGER NOT NULL,
        channel TEXT NOT NULL,
        src INTEGER NOT NULL DEFAULT 0,
        license TEXT NOT NULL DEFAULT '',
        player_name TEXT NOT NULL DEFAULT '',
        char_name TEXT NOT NULL DEFAULT '',
        target TEXT NOT NULL DEFAULT '',
        text TEXT NOT NULL)]],
    'CREATE INDEX IF NOT EXISTS lcore_rpchat_log_ts ON lcore_rpchat_log (ts)',
    'CREATE INDEX IF NOT EXISTS lcore_rpchat_log_channel ON lcore_rpchat_log (channel, ts)',
    'CREATE INDEX IF NOT EXISTS lcore_rpchat_log_license ON lcore_rpchat_log (license, ts)',
    [[CREATE TABLE IF NOT EXISTS lcore_rpchat_mutes (
        license TEXT PRIMARY KEY,
        until_ts INTEGER NOT NULL,
        reason TEXT NOT NULL DEFAULT '',
        by_name TEXT NOT NULL DEFAULT '')]],
}

-- Creates tables. Returns true, or false + message (chat keeps working without a log).
function LS.init()
    if not E.hasDb() then
        E.log('warn', 'VimpDbQuery unavailable: server chat log and persisted mutes are off')
        return false, 'no database'
    end
    for _, sql in ipairs(SCHEMA) do
        local ok, e = pcall(E.db, sql)
        if not ok then
            E.log('error', 'chat log schema failed: %s', tostring(e))
            return false, tostring(e)
        end
    end
    ready = true
    return true
end

function LS.isReady() return ready end

-- Queues one record { ts, channel, src, license, player, character, target, text }.
function LS.add(r)
    if not cfg().enabled then return end
    if cfg().console then E.log('chat', '%s', LF.pretty({
        ts = r.ts, channel = r.channel, src = r.src or 0, license = r.license or '',
        player = r.player or '', character = r.character or '', target = r.target or '', text = r.text,
    })) end
    if not ready then return end
    buffer[#buffer + 1] = r
end

-- Writes the buffer in one transaction. On failure the batch is dropped and logged
-- (never retried forever, never blocking chat).
function LS.flush()
    if not ready or #buffer == 0 then return 0 end
    local batch = buffer
    buffer = {}
    local ok, e = pcall(function()
        E.db('BEGIN')
        local okRows, err = pcall(function()
            for _, r in ipairs(batch) do
                E.db('INSERT INTO lcore_rpchat_log (ts, channel, src, license, player_name, char_name, target, text) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
                    { r.ts, r.channel, r.src or 0, r.license or '', r.player or '', r.character or '', r.target or '', r.text })
            end
        end)
        if okRows then
            E.db('COMMIT')
        else
            pcall(E.db, 'ROLLBACK')
            error(err, 0)
        end
    end)
    if not ok then
        E.log('error', 'chat log flush failed (%d rows dropped): %s', #batch, tostring(e))
        return 0
    end
    return #batch
end

-- Deletes rows past retention and beyond maxRows. Returns rows deleted.
function LS.prune()
    if not ready then return 0 end
    local deleted = 0
    local days = cfg().retentionDays or 0
    if days > 0 then
        local r = E.db('DELETE FROM lcore_rpchat_log WHERE ts < ?', { E.now() - days * 86400 })
        deleted = deleted + (tonumber(r.affectedRows or r.changedRows) or 0)
    end
    local maxRows = cfg().maxRows or 0
    if maxRows > 0 then
        local rows = E.db('SELECT id FROM lcore_rpchat_log ORDER BY id DESC LIMIT 1 OFFSET ?', { maxRows })
        if rows[1] and rows[1].id then
            local r = E.db('DELETE FROM lcore_rpchat_log WHERE id <= ?', { rows[1].id })
            deleted = deleted + (tonumber(r.affectedRows or r.changedRows) or 0)
        end
    end
    E.db('DELETE FROM lcore_rpchat_mutes WHERE until_ts <= ?', { E.now() })
    return deleted
end

local function rowToRecord(row)
    return {
        ts = tonumber(row.ts) or 0, channel = row.channel or '', src = tonumber(row.src) or 0,
        license = row.license or '', player = row.player_name or '', character = row.char_name or '',
        target = row.target or '', text = row.text or '',
    }
end

-- Searches the database with parsed filters. Returns records oldest-first (the newest
-- `limit` matches), or nil, message.
function LS.search(filters, limit)
    if not ready then return nil, 'The chat log is not available (no database).' end
    LS.flush()
    local where, params = LF.toSql(filters)
    params[#params + 1] = limit
    local ok, rows = pcall(E.db, ('SELECT ts, channel, src, license, player_name, char_name, target, text FROM lcore_rpchat_log WHERE %s ORDER BY id DESC LIMIT ?'):format(where), params)
    if not ok then return nil, 'Search failed: ' .. tostring(rows) end
    local out = {}
    for i = #rows, 1, -1 do out[#out + 1] = rowToRecord(rows[i]) end
    return out
end

-- Writes matching rows as LCRP1 lines. Returns ok, pathOrMessage, count.
function LS.export(filters)
    local records, e = LS.search(filters, math.min(filters.limit or cfg().exportLimit, cfg().exportLimit))
    if not records then return false, e, 0 end
    local lines = {}
    for i, r in ipairs(records) do lines[i] = LF.encode(r) end
    local stamp = LF.isoUtc(E.now()):gsub('[:%-]', ''):gsub('Z$', '')
    local path = ('%s/chatlog-%s.log'):format(cfg().exportFolder or 'logs', stamp)
    local resource = cfg().exportResource or E.resourceName()
    local ok, err = E.saveFile(resource, path, table.concat(lines, '\n') .. '\n')
    if not ok then return false, 'Could not write the file: ' .. tostring(err), 0 end
    return true, resource .. '/' .. path, #records
end

-- Persisted mutes ---------------------------------------------------------------------

function LS.saveMute(license, untilTs, reason, by)
    if not ready or not RPChat.Config.mutes.persist or not license then return end
    pcall(E.db, 'INSERT OR REPLACE INTO lcore_rpchat_mutes (license, until_ts, reason, by_name) VALUES (?, ?, ?, ?)',
        { license, untilTs, reason or '', by or '' })
end

function LS.deleteMute(license)
    if not ready or not license then return end
    pcall(E.db, 'DELETE FROM lcore_rpchat_mutes WHERE license = ?', { license })
end

-- Loads all active mutes into RPChat.Players. Returns how many.
function LS.loadMutes()
    if not ready or not RPChat.Config.mutes.persist then return 0 end
    local ok, rows = pcall(E.db, 'SELECT license, until_ts, reason, by_name FROM lcore_rpchat_mutes WHERE until_ts > ?', { E.now() })
    if not ok then
        E.log('error', 'loading mutes failed: %s', tostring(rows))
        return 0
    end
    for _, r in ipairs(rows) do
        RPChat.Players.setMute(r.license, tonumber(r.until_ts), r.reason, r.by_name)
    end
    return #rows
end

function LS.pending() return #buffer end

function LS.reset()
    buffer, ready = {}, false
end
