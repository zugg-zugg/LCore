-- Logs: one lcore_core_logs table for every lcore-* resource, written in batches, plus error
-- reports from servers and clients. Based on Dashing's dashing_utils (server/logs.lua,
-- shared/errors.lua).
--
--   LCore.Logs.add('shop:buy', src, { item = 'bread', price = 6 })   category, player (or nil), data
--   LCore.reportError(where, err)         logs 'error:<resource>' once per repeat window
--
-- Other resources: exports['lcore-core']:log(category, src, data) and :reportError(where, err),
-- or LCore.Logs / LCore.reportError through the bridge. Rows carry the account and character
-- the player had at the time.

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
    local row = {
        created_at = LCore.Platform.now(),
        category = category:sub(1, 48),
        resource = tostring(resource or LCore.resource):sub(1, 64),
        src = src,
        account_id = s and s.accountId or nil,
        character_id = s and s.character and s.character.id or nil,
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

-- Recent rows, newest first. filter: { category = 'error:%' (LIKE), characterId, since (unix), limit }
function Logs.recent(filter)
    filter = filter or {}
    local where, params = {}, {}
    if filter.category then where[#where + 1] = 'category LIKE ?' params[#params + 1] = filter.category end
    if filter.characterId then where[#where + 1] = 'character_id = ?' params[#params + 1] = filter.characterId end
    if filter.since then where[#where + 1] = 'created_at >= ?' params[#params + 1] = filter.since end
    local limit = math.max(1, math.min(500, U.toInteger(filter.limit) or 50))
    local sql = 'SELECT * FROM lcore_core_logs' .. (#where > 0 and (' WHERE ' .. table.concat(where, ' AND ')) or '')
        .. ' ORDER BY id DESC LIMIT ' .. limit
    Logs.flush()
    return DB.select(sql, params)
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
    end,
    onStop = function()
        Logs.flush()
        started = false
    end,
})

-- Clients report their own script errors (LCoreClient.reportError); limited per player.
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
