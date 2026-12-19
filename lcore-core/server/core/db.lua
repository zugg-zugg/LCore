-- Database access on top of VimpDbQuery (the built-in, shared SQLite store).
--
-- * Every value goes through bound parameters (`?`), never string concatenation.
-- * Row shapes are normalised to arrays of {column = value} tables.
-- * DB.transaction gives atomic blocks with nesting (savepoints) and after-commit callbacks.
--
-- Low-level functions raise on error (as VimpDbQuery does). Service code uses DB.atomic,
-- which turns aborts and errors into structured results.

LCore.DB = {}
local DB = LCore.DB
local U = LCore.Util

-- Transactions across resources. Every lcore-* resource shares one SQLite connection, so a
-- module called from inside another resource's transaction writes inside it. lcore-core keeps
-- the single nesting depth for all of them (txEnter/txLeave/txDepth exports), and announces
-- each level's end with the synchronous local event 'lcore:db:tx' (outcome, level), so every
-- resource runs its after-commit callbacks only once the outermost COMMIT has happened.
local Tx = {}
if LCore.isCore then
    local depth = 0
    function Tx.enter() depth = depth + 1 return depth end
    function Tx.depth() return depth end
    function Tx.leave(level, outcome)
        depth = level - 1
        TriggerEvent('lcore:db:tx', outcome, level)
    end
    if exports ~= nil then
        exports('txEnter', Tx.enter)
        exports('txLeave', Tx.leave)
        exports('txDepth', Tx.depth)
    end
else
    function Tx.enter() return exports['lcore-core']:txEnter() end
    function Tx.depth() return exports['lcore-core']:txDepth() end
    function Tx.leave(level, outcome) exports['lcore-core']:txLeave(level, outcome) end
end

-- This resource's after-commit callbacks, by the level they were queued at.
local afterCommitQueues = {}

AddEventHandler('lcore:db:tx', function(outcome, level)
    if outcome == 'release' then
        local q = afterCommitQueues[level]
        afterCommitQueues[level] = nil
        if q then
            local parent = afterCommitQueues[level - 1] or {}
            afterCommitQueues[level - 1] = parent
            for _, fn in ipairs(q) do parent[#parent + 1] = fn end
        end
    elseif outcome == 'rollback' then
        for l in pairs(afterCommitQueues) do
            if l >= level then afterCommitQueues[l] = nil end
        end
    elseif outcome == 'commit' then
        local q = afterCommitQueues[1] or {}
        afterCommitQueues = {}
        for _, fn in ipairs(q) do
            local ok, e = pcall(fn)
            if not ok then LCore.Log.error('db', 'after-commit callback failed: %s', tostring(e)) end
        end
    end
end)

local function normaliseParams(params)
    if params == nil then return nil end
    local out = {}
    for k, v in pairs(params) do
        if type(v) == 'boolean' then v = v and 1 or 0 end
        out[k] = v
    end
    return out
end

local function raw(sql, params)
    local ok, a, b
    if params == nil then
        ok, a, b = pcall(VimpDbQuery, sql)
    else
        ok, a, b = pcall(VimpDbQuery, sql, normaliseParams(params))
    end
    if not ok then
        error(('db: %s [%s]'):format(tostring(a), sql:sub(1, 160)), 0)
    end
    return a, b
end
DB._raw = raw

local function isExecResult(r)
    return type(r) == 'table' and (r.affectedRows ~= nil or r.insertId ~= nil or r.changedRows ~= nil
        or r.affected_rows ~= nil or r.insert_id ~= nil)
end

-- VERIFY: VI:MP documents that SELECT returns `rows, cols` but not the row shape. This accepts
-- both keyed rows ({name = value}) and positional rows ({value, ...}) described by `cols`.
function DB._normaliseRows(rows, cols)
    if type(rows) ~= 'table' then return {} end
    local first = rows[1]
    if type(first) ~= 'table' then return {} end
    local hasStringKey = false
    for k in pairs(first) do
        if type(k) == 'string' then hasStringKey = true break end
    end
    if hasStringKey or type(cols) ~= 'table' or #cols == 0 then return rows end
    local names = {}
    for i, c in ipairs(cols) do
        names[i] = type(c) == 'table' and (c.name or c[1]) or c
    end
    local out = {}
    for i, row in ipairs(rows) do
        local o = {}
        for ci, name in ipairs(names) do o[name] = row[ci] end
        out[i] = o
    end
    return out
end

function DB.select(sql, params)
    local a, b = raw(sql, params)
    if isExecResult(a) then return {} end
    return DB._normaliseRows(a, b)
end

function DB.single(sql, params)
    return DB.select(sql, params)[1]
end

-- Returns one named column of the first row: DB.value('SELECT COUNT(*) AS n ...', {}, 'n')
function DB.value(sql, params, column)
    local row = DB.single(sql, params)
    if row == nil then return nil end
    return row[column]
end

function DB.exec(sql, params)
    local a = raw(sql, params)
    if not isExecResult(a) then return { affectedRows = 0, insertId = 0 } end
    return {
        affectedRows = U.toInteger(a.affectedRows or a.affected_rows or a.changedRows or 0) or 0,
        insertId = U.toInteger(a.insertId or a.insert_id or 0) or 0,
    }
end

function DB.insert(sql, params)
    local res = DB.exec(sql, params)
    if res.insertId and res.insertId > 0 then return res.insertId end
    return U.toInteger(DB.value('SELECT last_insert_rowid() AS id', nil, 'id'))
end

-- Runs fn after the outermost transaction commits (immediately if none is open).
-- Callbacks queued inside a block that rolls back are discarded.
function DB.afterCommit(fn)
    local depth = Tx.depth()
    if depth == 0 then
        local ok, e = pcall(fn)
        if not ok then LCore.Log.error('db', 'after-commit callback failed: %s', tostring(e)) end
        return
    end
    local q = afterCommitQueues[depth] or {}
    afterCommitQueues[depth] = q
    q[#q + 1] = fn
end

function DB.inTransaction()
    return Tx.depth() > 0
end

-- Atomic block. Returns true, fnResult on commit; false, error on rollback.
-- Do not call Wait() inside: other threads would run statements inside this transaction.
-- Levels are numbered across all resources, so savepoint names never clash.
function DB.transaction(fn, ...)
    local level = Tx.enter()
    local savepoint = 'lcore_sp_' .. level
    local began, beginErr = pcall(raw, level == 1 and 'BEGIN' or ('SAVEPOINT ' .. savepoint))
    if not began then
        Tx.leave(level, 'rollback')
        return false, beginErr
    end

    local ok, res = pcall(fn, ...)

    if ok then
        local committed, commitErr = pcall(raw, level == 1 and 'COMMIT' or ('RELEASE ' .. savepoint))
        if committed then
            Tx.leave(level, level == 1 and 'commit' or 'release')
            return true, res
        end
        res = commitErr
    end

    if level == 1 then
        pcall(raw, 'ROLLBACK')
    else
        pcall(raw, 'ROLLBACK TO ' .. savepoint)
        pcall(raw, 'RELEASE ' .. savepoint)
    end
    Tx.leave(level, 'rollback')
    return false, res
end

-- Raise inside a transaction to roll back with a user-facing reason. The reason travels as
-- marked text, because an error crossing into another resource arrives as a string (with
-- "runtime error:" and a traceback around it), never as the table that was raised.
local ABORT = '\1lcore-abort\1'

function DB.abort(code, message, details)
    local ok, body = pcall(json.encode, { code = code, message = message, details = details })
    if not ok then body = json.encode({ code = code, message = message }) end
    error(ABORT .. body .. ABORT, 0)
end

-- Returns {code, message, details} when `e` carries an abort, else nil.
function DB.parseAbort(e)
    if type(e) ~= 'string' then return nil end
    local body = e:match('\1lcore%-abort\1(.-)\1lcore%-abort\1')
    if not body then return nil end
    local ok, t = pcall(json.decode, body)
    if ok and type(t) == 'table' then return t end
    return nil
end

-- Unwraps a result inside a transaction, aborting on failure.
function DB.must(result)
    if type(result) == 'table' and result.ok == false then
        DB.abort(result.error, result.message, result.details)
    end
    if type(result) == 'table' and result.ok == true then return result.data end
    return result
end

-- Transaction returning a structured result. fn may return a result (an error result
-- rolls back), plain data (wrapped in ok) or call DB.abort.
function DB.atomic(fn, ...)
    local ok, res = DB.transaction(function(...)
        local r = fn(...)
        if LCore.isResult(r) and not r.ok then
            DB.abort(r.error, r.message, r.details)
        end
        return r
    end, ...)
    if ok then
        if LCore.isResult(res) then return res end
        return LCore.ok(res)
    end
    local abort = DB.parseAbort(res)
    if abort then
        return LCore.err(abort.code, abort.message, abort.details)
    end
    LCore.Log.error('db', 'transaction failed: %s', tostring(res))
    return LCore.err('internal_error', 'Something went wrong. Please try again.')
end

function DB.tableExists(name)
    return DB.single("SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?", { name }) ~= nil
end

function DB.columnExists(tableName, column)
    if not tableName:match('^[%w_]+$') then return false end
    for _, row in ipairs(DB.select('PRAGMA table_info(' .. tableName .. ')')) do
        if row.name == column then return true end
    end
    return false
end

-- Row helpers, from Dashing's dashing_utils (server/db.lua). Columns whose value is nil are
-- left out of the statement, so the column default (or NULL) applies: no nil ever reaches a
-- bound parameter list. Table and column names must be plain identifiers.
--   DB.insertRow('lcore_core_logs', { category = 'x', src = nil, data = '{}' }) -> new id
--   DB.updateRow('lcore_core_characters', { age = 31 }, { id = 7 }, { 'pos_x' }) -> affectedRows
--     (the optional list names columns to set to NULL)

local function ident(name)
    if type(name) ~= 'string' or not name:match('^[%a_][%w_]*$') then
        error(('db: invalid SQL name %s'):format(tostring(name)), 3)
    end
    return name
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end

function DB.buildInsert(tbl, row)
    ident(tbl)
    local cols, marks, values = {}, {}, {}
    for _, col in ipairs(sortedKeys(row)) do
        cols[#cols + 1] = ident(col)
        marks[#marks + 1] = '?'
        values[#values + 1] = row[col]
    end
    assert(#cols > 0, 'db: an insert needs at least one column')
    return ('INSERT INTO %s (%s) VALUES (%s)'):format(tbl, table.concat(cols, ', '), table.concat(marks, ', ')), values
end

function DB.buildUpdate(tbl, set, where, nulls)
    ident(tbl)
    local parts, values = {}, {}
    for _, col in ipairs(sortedKeys(set)) do
        parts[#parts + 1] = ident(col) .. ' = ?'
        values[#values + 1] = set[col]
    end
    for _, col in ipairs(nulls or {}) do parts[#parts + 1] = ident(col) .. ' = NULL' end
    assert(#parts > 0, 'db: an update needs at least one column to set')
    local conds = {}
    for _, col in ipairs(sortedKeys(where)) do
        conds[#conds + 1] = ident(col) .. ' = ?'
        values[#values + 1] = where[col]
    end
    assert(#conds > 0, 'db: an update needs at least one where column')
    return ('UPDATE %s SET %s WHERE %s'):format(tbl, table.concat(parts, ', '), table.concat(conds, ' AND ')), values
end

function DB.insertRow(tbl, row)
    return DB.insert(DB.buildInsert(tbl, row))
end

function DB.updateRow(tbl, set, where, nulls)
    return DB.exec(DB.buildUpdate(tbl, set, where, nulls)).affectedRows
end
