-- Database access on top of VimpDbQuery (the built-in, shared SQLite store).
--
-- * Every value goes through bound parameters (`?`), never string concatenation.
-- * Row shapes are normalised to arrays of {column = value} tables.
-- * DB.transaction gives atomic blocks with nesting (savepoints) and after-commit callbacks.
--
-- Low-level functions raise on error (as VimpDbQuery does). Service code uses DB.atomic,
-- which turns aborts and errors into structured results.

MyMod.DB = {}
local DB = MyMod.DB
local U = MyMod.Util

local depth = 0
local afterCommitQueues = {}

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
    if depth == 0 then
        local ok, e = pcall(fn)
        if not ok then MyMod.Log.error('db', 'after-commit callback failed: %s', tostring(e)) end
        return
    end
    local q = afterCommitQueues[depth]
    q[#q + 1] = fn
end

function DB.inTransaction()
    return depth > 0
end

-- Atomic block. Returns true, fnResult on commit; false, error on rollback.
-- Do not call Wait() inside: other threads would run statements inside this transaction.
-- VERIFY: relies on VimpDbQuery passing BEGIN/SAVEPOINT/COMMIT through on one connection
-- (the docs state START TRANSACTION maps to BEGIN). tests/test_db.lua checks this in-server.
function DB.transaction(fn, ...)
    local level = depth + 1
    local savepoint = 'mymod_sp_' .. level
    raw(level == 1 and 'BEGIN' or ('SAVEPOINT ' .. savepoint))
    depth = level
    afterCommitQueues[level] = {}

    local ok, res = pcall(fn, ...)

    local queued = afterCommitQueues[level]
    afterCommitQueues[level] = nil
    depth = level - 1

    if ok then
        local committed, commitErr = pcall(raw, level == 1 and 'COMMIT' or ('RELEASE ' .. savepoint))
        if committed then
            if level == 1 then
                for _, cb in ipairs(queued) do
                    local cbOk, cbErr = pcall(cb)
                    if not cbOk then MyMod.Log.error('db', 'after-commit callback failed: %s', tostring(cbErr)) end
                end
            else
                local parent = afterCommitQueues[level - 1]
                for _, cb in ipairs(queued) do parent[#parent + 1] = cb end
            end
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
    return false, res
end

-- Raise inside a transaction to roll back with a user-facing reason.
function DB.abort(code, message, details)
    error({ __mymodAbort = true, code = code, message = message, details = details }, 0)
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
        if MyMod.isResult(r) and not r.ok then
            DB.abort(r.error, r.message, r.details)
        end
        return r
    end, ...)
    if ok then
        if MyMod.isResult(res) then return res end
        return MyMod.ok(res)
    end
    if type(res) == 'table' and res.__mymodAbort then
        return MyMod.err(res.code, res.message, res.details)
    end
    MyMod.Log.error('db', 'transaction failed: %s', tostring(res))
    return MyMod.err('internal_error', 'Something went wrong. Please try again.')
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
