-- Appearance lab: developer-only discovery tools for the character creator (phase 0).
--
-- It answers what the creator needs to know before it can be built:
--   * which ped models exist      collected from every NPC the server hears about (entityModelChanged)
--   * which MetaPed items exist   /lab dump wears each model and records what it has on
--   * which items are body parts  /lab cats shows how each category spreads over models
--   * whether items move between models, and whether others see it   /lab add, /lab swap
--   * whether a scripted camera works   /lab cam, /lab orbit
--
-- Results are kept in the database (table lcore_devtools_applab), not in files: a file written into
-- this resource makes vimp_autoreload restart it, which sends every player back to login.
-- tools/lab-export.js copies them out to JSON.
-- One ACE-restricted command, /lab (command.lab). Switch the module off on a live server.

local U = LCore.Util
local ok, err = LCore.ok, LCore.err

local MODEL_KEY = '^0x%x+$'

local models = {}       -- key -> { key, kind, seen, firstSeen, dumped, outfit = { {hash, variant, category} } }
local modelOrder = {}   -- keys in the order first seen (stable indexes for /lab model <n>)
local items = {}        -- 'XXXXXXXX' -> { hash, hex, category, variants = {}, models = {}, label }
local dirty = false

local DB = LCore.DB

local function readJson(name)
    local raw = DB.value('SELECT data FROM lcore_devtools_applab WHERE name = ?', { name }, 'data')
    if type(raw) ~= 'string' or raw == '' then return nil end
    local good, data = pcall(json.decode, raw)
    return good and type(data) == 'table' and data or nil
end

local function writeJson(name, data)
    local res = DB.exec('INSERT OR REPLACE INTO lcore_devtools_applab (name, data, updated_at) VALUES (?, ?, ?)',
        { name, json.encode(data), U.now() })
    return res == nil or res.ok ~= false
end

local function addUnique(list, v)
    for _, x in ipairs(list) do if x == v then return end end
    list[#list + 1] = v
end

local function normKey(key)
    if type(key) ~= 'string' then return nil end
    key = U.trim(key)
    if not key:match(MODEL_KEY) or #key > 18 then return nil end
    return '0x' .. key:sub(3):upper()
end

local function hexOf(hash) return ('%08X'):format(hash & 0xFFFFFFFF) end

local function parseHash(text)
    if type(text) ~= 'string' then return nil end
    -- 0x... is hex, digits alone are decimal, and 8 characters with letters are hex (as the log prints hashes).
    local n = text:match('^0[xX](%x+)$') and tonumber(text:sub(3), 16) or tonumber(text) or (#text == 8 and tonumber(text, 16))
    if not n or n <= 0 or n > 0xFFFFFFFF then return nil end
    return math.tointeger(n)
end

local function noteModel(key, kind)
    key = normKey(key)
    if not key or key:match('^0x0+$') then return nil end
    local m = models[key]
    if not m then
        m = { key = key, kind = kind, seen = 0, firstSeen = U.now(), dumped = false }
        models[key] = m
        modelOrder[#modelOrder + 1] = key
    end
    m.seen = m.seen + 1
    dirty = true
    return m
end

local function save()
    if not dirty then return end
    dirty = false
    local mlist = {}
    for _, key in ipairs(modelOrder) do mlist[#mlist + 1] = models[key] end
    local ilist = {}
    for _, it in pairs(items) do ilist[#ilist + 1] = it end
    table.sort(ilist, function(a, b)
        if a.category ~= b.category then return a.category < b.category end
        return a.hex < b.hex
    end)
    local okM = writeJson('models.json', { version = 1, updated = U.now(), models = mlist })
    local okI = writeJson('catalogue.json', { version = 1, updated = U.now(), items = ilist })
    if not (okM and okI) then LCore.Log.warn('applab', 'could not save the lab data') end
end

-- Earlier builds wrote lab-data/*.json into this resource; merge any such file once.
local function readOldFile(name)
    if type(LoadResourceFile) ~= 'function' then return nil end
    local raw = LoadResourceFile(GetCurrentResourceName(), 'lab-data/' .. name)
    if type(raw) ~= 'string' or raw == '' then return nil end
    local good, data = pcall(json.decode, raw)
    if good and type(data) == 'table' then dirty = true; return data end
    return nil
end

local function load()
    local m = readJson('models.json')
    local old = readOldFile('models.json')
    if old then
        m = m or { models = {} }
        for _, e in ipairs(old.models or {}) do m.models[#m.models + 1] = e end
    end
    for _, e in ipairs(m and m.models or {}) do
        local key = normKey(e.key)
        if key and not models[key] then
            e.key = key
            models[key] = e
            modelOrder[#modelOrder + 1] = key
        end
    end
    local c = readJson('catalogue.json') or readOldFile('catalogue.json')
    for _, e in ipairs(c and c.items or {}) do
        if type(e.hash) == 'number' then
            e.hex = hexOf(math.tointeger(e.hash) or 0)
            e.variants, e.models = e.variants or {}, e.models or {}
            items[e.hex] = e
        end
    end
end

-- One worn-items report from a client: the outfit a model has on.
local function record(modelKey, worn)
    local m = noteModel(modelKey, 'worn') or models[normKey(modelKey) or '']
    if not m then return 0 end
    m.seen = m.seen - 1 -- a dump is not a sighting
    local clean = {}
    for _, it in ipairs(worn) do
        local hash = math.tointeger(tonumber(it.hash))
        local variant = math.tointeger(tonumber(it.variant)) or 0
        -- Grouped by the game's body slot when the client could read it (category is 0 on current builds).
        local slot = math.tointeger(tonumber(it.slot))
        local category = slot or math.tointeger(tonumber(it.category)) or 0
        if hash and hash > 0 then
            hash = hash & 0xFFFFFFFF
            clean[#clean + 1] = { hash = hash, variant = variant, category = category }
            local hex = hexOf(hash)
            local e = items[hex]
            if not e then
                e = { hash = hash, hex = hex, category = category, variants = {}, models = {}, label = '' }
                items[hex] = e
            elseif slot then
                e.category = slot
            end
            addUnique(e.variants, variant)
            addUnique(e.models, m.key)
        end
    end
    -- An empty read is not a result: leave the model for the next /lab dump.
    m.outfit, m.dumped = clean, #clean > 0
    dirty = true
    return #clean
end

local function categoryOf(hash)
    local e = items[hexOf(hash)]
    return e and e.category or nil
end

-- Per category: how many distinct items, on how many models. A category every model has,
-- with about one item per model, is most likely part of the body (head, skin, hair...).
local function categorySummary()
    local cats = {}
    local dumped = 0
    for _, m in pairs(models) do
        if m.dumped then
            dumped = dumped + 1
            local seenHere = {}
            for _, it in ipairs(m.outfit or {}) do
                local c = cats[it.category] or { id = it.category, items = 0, models = 0 }
                cats[it.category] = c
                if not seenHere[it.category] then seenHere[it.category] = true; c.models = c.models + 1 end
            end
        end
    end
    for _, e in pairs(items) do
        local c = cats[e.category]
        if c then c.items = c.items + 1 end
    end
    local list = {}
    for _, c in pairs(cats) do list[#list + 1] = c end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list, dumped
end

local cursors = {} -- [src .. ':' .. slot] = index of the item /lab next put on last

local function itemsInSlot(slot)
    local list = {}
    for _, e in pairs(items) do if e.category == slot then list[#list + 1] = e end end
    table.sort(list, function(a, b) return a.hex < b.hex end)
    return list
end

-- What the creator may offer until there is a curated list (lcore-appearance asks through
-- this resource's exports, server/api.lua):
-- every dumped model that wore something (people; animals wear nothing), and every item
-- seen in a slot.
LCore.AppLab = {}

function LCore.AppLab.people()
    local out = {}
    for _, key in ipairs(modelOrder) do
        local m = models[key]
        if m.dumped and #(m.outfit or {}) > 0 then out[#out + 1] = key end
    end
    return out
end

function LCore.AppLab.itemsInSlot(slot)
    local out = {}
    for _, e in ipairs(itemsInSlot(slot)) do out[#out + 1] = e.hash end
    return out
end

-- The same, with the models each item was seen on: { { hash = , models = { key, ... } } }.
function LCore.AppLab.itemsWithModels(slot)
    local out = {}
    for _, e in ipairs(itemsInSlot(slot)) do out[#out + 1] = { hash = e.hash, models = e.models } end
    return out
end

local function resolveModel(arg)
    local n = U.toInteger(arg)
    if n then return modelOrder[n] end
    return normKey(arg)
end

local HELP = {
    '/lab status | models [page] | cats [slot]',
    '/lab model <n|0xKEY> - become that model and list what it wears',
    '/lab wear - list what you wear now | /lab dump [count] | /lab stop',
    '/lab add <hash> | remove <hash> | swap <hash> | next <slot> | undo - outfit tests',
    '/lab cam <face|upper|legs|feet|full|off> | orbit - camera tests',
    '/lab label <hash> <text> | addmodel <0xKEY> | reset (dump all again) | save',
}

LCore.Modules.register({
    name = 'applab',
    migrations = {
        {
            version = 1,
            name = 'create_applab',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_devtools_applab (
                    name TEXT PRIMARY KEY,
                    data TEXT NOT NULL,
                    updated_at INTEGER NOT NULL
                )]],
            },
        },
    },
    onStart = function()
        local Commands, RPC = LCore.Commands, LCore.RPC
        load()

        -- Models: every NPC the server is told about, and every player model.
        AddEventHandler('entityModelChanged', function(_, _, kind, modelHex)
            if tonumber(kind) == 3 then noteModel(modelHex, 'npc') end
        end)
        AddEventHandler('playerModelChanged', function(_, modelHex)
            noteModel(modelHex, 'player')
        end)

        CreateThread(function()
            while true do
                Wait(30000)
                save()
            end
        end)

        RPC.register('applab:report', {
            stage = 'playing',
            rate = { max = 40, per = 10000 },
            schema = {
                kind = { type = 'string', max = 16 },
                model = { type = 'string', max = 20, optional = true },
                text = { type = 'string', max = 400, optional = true },
                data = { type = 'string', max = 20000, optional = true },
            },
        }, function(src, _, p)
            if not LCore.Permissions.has(src, 'command.lab') then return err('forbidden', 'Not allowed.') end
            if p.kind == 'info' then
                Commands.reply(src, '[lab] ' .. (p.text or ''))
                LCore.Log.info('applab', '%s', p.text or '')
                return ok()
            elseif p.kind == 'outfit' then
                local good, worn = pcall(json.decode, p.data or '[]')
                if not good or type(worn) ~= 'table' then return err('bad_data', 'Bad outfit data.') end
                local n = record(p.model, worn)
                local cats = {}
                for _, it in ipairs(worn) do
                    addUnique(cats, math.tointeger(tonumber(it.slot)) or math.tointeger(tonumber(it.category)) or 0)
                end
                table.sort(cats)
                local line = ('[lab] %s: %d items, slots %s%s'):format(p.model or '?', n,
                    table.concat(cats, ','), p.text and (' - ' .. p.text) or '')
                Commands.reply(src, line)
                LCore.Log.info('applab', '%s', line)
                for _, it in ipairs(worn) do
                    LCore.Log.info('applab', '  slot %10s  %s  v%s', tostring(it.slot or it.category),
                        hexOf(math.tointeger(tonumber(it.hash)) or 0), tostring(it.variant))
                end
                return ok()
            elseif p.kind == 'done' then
                save()
                Commands.reply(src, '[lab] ' .. (p.text or 'Done.') .. ' Saved.')
                return ok()
            end
            return err('bad_kind', 'Unknown report.')
        end)

        Commands.admin('lab', { usage = '<subcommand>', help = 'Appearance lab (dev): /lab help' }, function(src, args, raw)
            local sub = (args[1] or 'help'):lower()
            local function client(event, payload)
                if src == 0 then return false end
                RPC.push(src, 'applab:' .. event, payload or {})
                return true
            end
            local function needPlayer()
                return err('in_game', 'Use /lab ' .. sub .. ' in game, while playing a character.')
            end

            if sub == 'help' then
                for _, line in ipairs(HELP) do Commands.reply(src, line) end
                return ok()

            elseif sub == 'status' then
                local n, dumped, nItems = #modelOrder, 0, 0
                for _, m in pairs(models) do if m.dumped then dumped = dumped + 1 end end
                for _ in pairs(items) do nItems = nItems + 1 end
                return ('[lab] %d models (%d dumped), %d distinct items.'):format(n, dumped, nItems)

            elseif sub == 'models' then
                local page = math.max(1, U.toInteger(args[2]) or 1)
                local per = 8
                local from = (page - 1) * per + 1
                if #modelOrder == 0 then return '[lab] No models yet. Walk where there are people, or /lab addmodel <0xKEY>.' end
                for i = from, math.min(#modelOrder, from + per - 1) do
                    local m = models[modelOrder[i]]
                    Commands.reply(src, ('%d. %s %s seen %d%s'):format(i, m.key, m.kind, m.seen,
                        m.dumped and (' - ' .. #(m.outfit or {}) .. ' items') or ''))
                end
                return ('[lab] page %d of %d'):format(page, math.max(1, math.ceil(#modelOrder / per)))

            elseif sub == 'addmodel' then
                local m = noteModel(args[2], 'manual')
                if not m then return err('bad_key', 'Give a 64-bit model key: 0x + 16 hex digits.') end
                return '[lab] Model ' .. m.key .. ' is number ' .. #modelOrder .. '.'

            elseif sub == 'cats' then
                local filter = parseHash(args[2])
                if filter then
                    local list = itemsInSlot(filter)
                    table.sort(list, function(a, b) return #a.models > #b.models end)
                    for i = 1, math.min(10, #list) do
                        local e = list[i]
                        Commands.reply(src, ('%s on %d models, variants %s %s'):format(e.hex, #e.models,
                            table.concat(e.variants, ','), e.label ~= '' and ('"' .. e.label .. '"') or ''))
                    end
                    return ('[lab] slot %08X: %d items (top 10 by models). /lab next %08X tries them on.'):format(filter, #list, filter)
                end
                local list, dumped = categorySummary()
                if dumped == 0 then return '[lab] Nothing dumped yet: /lab dump.' end
                for _, c in ipairs(list) do
                    local hint = (c.models == dumped and c.items >= c.models * 0.5) and '  <- on every model, varied: body?' or ''
                    if c.models >= dumped * 0.5 then
                        Commands.reply(src, ('slot %08X: %d items on %d of %d models%s'):format(c.id, c.items, c.models, dumped, hint))
                    end
                end
                return ('[lab] Slots on at least half the %d people (likely body parts first). /lab cats <slot> for one.'):format(dumped)

            elseif sub == 'next' then
                if src == 0 then return needPlayer() end
                local slot = parseHash(args[2])
                local list = slot and itemsInSlot(slot) or {}
                if #list == 0 then return err('unknown', 'No items in that slot. Use a slot from /lab cats, e.g. 378AD10C.') end
                local cursorKey = src .. ':' .. slot
                local i = (cursors[cursorKey] or 0) % #list + 1
                cursors[cursorKey] = i
                local e = list[i]
                client('outfit', { op = 'swap', hash = e.hash, category = slot })
                return ('[lab] slot %08X, item %d of %d: %s (worn by %d models). What changed? /lab undo reverts.'):format(
                    slot, i, #list, e.hex, #e.models)

            elseif sub == 'label' then
                local hash = parseHash(args[2])
                local e = hash and items[hexOf(hash)]
                if not e then return err('not_found', 'That item is not in the catalogue yet.') end
                e.label = U.utf8Truncate(Commands.restOf(raw, 2), 64)
                dirty = true
                return ('[lab] %s is "%s".'):format(e.hex, e.label)

            elseif sub == 'reset' then
                local n = 0
                for _, m in pairs(models) do
                    if m.dumped then m.dumped = false; n = n + 1 end
                end
                dirty = true
                return ('[lab] %d models will be dumped again by the next /lab dump (items are kept).'):format(n)

            elseif sub == 'save' then
                dirty = true
                save()
                return '[lab] Saved.'

            elseif sub == 'model' then
                if src == 0 then return needPlayer() end
                local key = resolveModel(args[2])
                if not key then return err('bad_model', 'Give a number from /lab models or a 0x key.') end
                client('model', { key = key })
                return '[lab] Switching to ' .. key .. '...'

            elseif sub == 'wear' or sub == 'undo' or sub == 'stop' then
                if src == 0 then return needPlayer() end
                client(sub)
                return ok()

            elseif sub == 'dump' then
                if src == 0 then return needPlayer() end
                local limit = math.max(1, math.min(200, U.toInteger(args[2]) or 200))
                local todo = {}
                for _, key in ipairs(modelOrder) do
                    if not models[key].dumped and #todo < limit then todo[#todo + 1] = key end
                end
                if #todo == 0 then return '[lab] Every known model is dumped. /lab models to see them.' end
                client('dump', { keys = todo })
                return ('[lab] Dumping %d models (about %d s). /lab stop to stop.'):format(#todo, #todo * 4)

            elseif sub == 'add' or sub == 'remove' or sub == 'swap' then
                if src == 0 then return needPlayer() end
                local hash = parseHash(args[2])
                if not hash then return err('bad_hash', 'Give an item hash, e.g. 1A6F9D53 or 0x1A6F9D53.') end
                local category = categoryOf(hash)
                if sub == 'swap' and not category then
                    return err('unknown', 'Swap needs the item in the catalogue (dump a model that wears it first).')
                end
                client('outfit', { op = sub, hash = hash, category = category })
                return ok()

            elseif sub == 'cam' or sub == 'orbit' then
                if src == 0 then return needPlayer() end
                client('cam', { preset = sub == 'orbit' and 'orbit' or (args[2] or 'full'):lower() })
                return ok()
            end
            return err('unknown', 'Unknown subcommand. /lab help')
        end)
    end,
    onStop = function() save() end,
})
