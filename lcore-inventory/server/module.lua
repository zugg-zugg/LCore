-- Inventory: per-character item counts backed by the item registry in config.lua.
-- Add/remove are atomic, weight- and stack-limited, and logged to the economy ledger.
--
-- Hook emitted after commit: item:changed (characterId, item, delta, newCount, reason)
-- Other resources use it through exports['lcore-inventory'] (server/api.lua).

local DB, U, V = LCore.DB, LCore.Util, LCore.Validate
local ok, err = LCore.ok, LCore.err

local I = {}
LCore.Inventory = I
LCore.Economy = LCore.use('lcore-economy')

-- Custom item behaviour, by item: { fn, owner }. A handler from another resource is dropped
-- when that resource stops (its function reference stops working).
local usables = {}

local function items() return LCore.Config.Items end
local function cfg() return LCore.Config.Inventory end

function I.itemName(value)
    if type(value) ~= 'string' or #value > 32 or not value:match('^[%w_]+$') then
        return err('invalid_item', 'Invalid item.')
    end
    if not items()[value] then
        return err('unknown_item', ('Unknown item "%s".'):format(value))
    end
    return ok(value)
end

local function resolveCharacter(characterId)
    local id = U.toInteger(characterId)
    if not id or not LCore.Characters.exists(id) then
        return err('unknown_character', 'Character not found.')
    end
    return ok(id)
end

local function countOf(characterId, item)
    return U.toInteger(DB.value('SELECT count AS n FROM lcore_inventory_items WHERE character_id = ? AND item = ?', { characterId, item }, 'n')) or 0
end

function I.weightOf(characterId)
    local total = 0
    for _, row in ipairs(DB.select('SELECT item, count FROM lcore_inventory_items WHERE character_id = ?', { characterId })) do
        local def = items()[row.item]
        if def then total = total + (def.weight or 0) * (U.toInteger(row.count) or 0) end
    end
    return total
end

local function notifyChange(characterId, item, delta, newCount, reason)
    LCore.Hooks.emit('item:changed', characterId, item, delta, newCount, reason)
    local s = LCore.Sessions.findByCharacter(characterId)
    if s then LCore.RPC.push(s.src, 'inventory:changed', { item = item, count = newCount }) end
end

-- Must run inside a transaction.
local function adjust(characterId, item, delta, reason, relatedId)
    local def = items()[item]
    local current = countOf(characterId, item)
    local newCount = current + delta
    if newCount < 0 then
        DB.abort('not_enough_items', ('Not enough %s (you have %d).'):format(def.label, current))
    end
    if delta > 0 then
        if def.maxStack and newCount > def.maxStack then
            DB.abort('stack_limit', ('You can carry at most %d x %s.'):format(def.maxStack, def.label))
        end
        if I.weightOf(characterId) + (def.weight or 0) * delta > cfg().maxWeight then
            DB.abort('too_heavy', 'You cannot carry that much weight.')
        end
    end
    if current == 0 then
        DB.exec('INSERT INTO lcore_inventory_items (character_id, item, count) VALUES (?, ?, ?)', { characterId, item, newCount })
    elseif newCount == 0 then
        DB.exec('DELETE FROM lcore_inventory_items WHERE character_id = ? AND item = ?', { characterId, item })
    else
        local res = DB.exec('UPDATE lcore_inventory_items SET count = ? WHERE character_id = ? AND item = ? AND count = ?',
            { newCount, characterId, item, current })
        if res.affectedRows ~= 1 then DB.abort('conflict', 'Inventory changed, please try again.') end
    end
    LCore.Economy.log(characterId, 'item', item, delta, newCount, reason, relatedId)
    DB.afterCommit(function() notifyChange(characterId, item, delta, newCount, reason) end)
    return newCount
end

function I.addItem(characterId, item, count, reason)
    return DB.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local name = DB.must(I.itemName(item))
        local n = DB.must(V.count(count, cfg().maxPerOperation))
        return ok({ item = name, count = adjust(id, name, n, reason) })
    end)
end

function I.removeItem(characterId, item, count, reason)
    return DB.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local name = DB.must(I.itemName(item))
        local n = DB.must(V.count(count, cfg().maxPerOperation))
        return ok({ item = name, count = adjust(id, name, -n, reason) })
    end)
end

function I.transferItem(fromId, toId, item, count, reason)
    return DB.atomic(function()
        local from = DB.must(resolveCharacter(fromId))
        local to = DB.must(resolveCharacter(toId))
        if from == to then DB.abort('invalid_target', 'Cannot give items to yourself.') end
        local name = DB.must(I.itemName(item))
        local n = DB.must(V.count(count, cfg().maxPerOperation))
        adjust(from, name, -n, reason, to)
        adjust(to, name, n, reason, from)
        return ok({ item = name, count = n })
    end)
end

I.getCount = LCore.guard('inventory', function(characterId, item)
    local r = resolveCharacter(characterId)
    if not r.ok then return r end
    local name = I.itemName(item)
    if not name.ok then return name end
    return ok({ item = name.data, count = countOf(r.data, name.data) })
end)

-- Convenience for other modules: plain integer, 0 on any problem.
function I.count(characterId, item)
    local r = I.getCount(characterId, item)
    return r.ok and r.data.count or 0
end

I.getInventory = LCore.guard('inventory', function(characterId)
    local r = resolveCharacter(characterId)
    if not r.ok then return r end
    local list, weight = {}, 0
    for _, row in ipairs(DB.select('SELECT item, count FROM lcore_inventory_items WHERE character_id = ? ORDER BY item', { r.data })) do
        local def = items()[row.item]
        local count = U.toInteger(row.count) or 0
        if def then
            weight = weight + (def.weight or 0) * count
            list[#list + 1] = {
                name = row.item, label = def.label, count = count, weight = def.weight or 0,
                description = def.description or '', usable = def.usable == true,
            }
        else
            -- Item removed from config: still shown so the data is not silently lost.
            list[#list + 1] = { name = row.item, label = row.item, count = count, weight = 0, description = 'Unknown item', usable = false }
        end
    end
    return ok({ items = list, weight = weight, maxWeight = cfg().maxWeight })
end)

-- Register custom behaviour for an item:  Inventory.registerUsable('phone', function(src, session, def) ... end)
-- Return a result; consumption is up to the handler.
function I.registerUsable(item, fn, owner)
    usables[item] = { fn = fn, owner = owner }
end

AddEventHandler('onResourceStop', function(res)
    for item, h in pairs(usables) do
        if h.owner == res then usables[item] = nil end
    end
end)

function I.useItem(src, session, item)
    local name = I.itemName(item)
    if not name.ok then return name end
    local def = items()[name.data]
    if countOf(session.character.id, name.data) < 1 then
        return err('not_enough_items', ("You don't have any %s."):format(def.label))
    end
    local handler = usables[name.data]
    if handler then return handler.fn(src, session, def) end
    if not def.usable then return err('not_usable', def.label .. ' cannot be used.') end
    if def.consume then
        local res = I.removeItem(session.character.id, name.data, 1, 'used')
        if not res.ok then return res end
    end
    if def.useText then LCore.Platform.emote(src, def.useText) end
    return ok({ message = 'Used ' .. def.label .. '.' })
end

LCore.Modules.register({
    name = 'inventory',
    dependsOn = { 'economy' },
    migrations = {
        {
            version = 1,
            name = 'create_inventory',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_inventory_items (
                    character_id INTEGER NOT NULL,
                    item TEXT NOT NULL,
                    count INTEGER NOT NULL CHECK (count > 0),
                    PRIMARY KEY (character_id, item)
                )]],
            },
        },
    },

    onStart = function()
        LCore.Hooks.on('character:deleting', function(character)
            DB.exec('DELETE FROM lcore_inventory_items WHERE character_id = ?', { character.id })
        end)

        LCore.Commands.player('inventory', { help = 'Open your inventory (or press I)' }, function(src)
            LCore.RPC.push(src, 'ui:panel', { panel = 'inventory' })
        end)

        LCore.RPC.register('inventory:get', { stage = 'playing' }, function(_, session)
            return I.getInventory(session.character.id)
        end)

        LCore.RPC.register('inventory:use', {
            stage = 'playing', exclusive = true, rate = { max = 5, per = 5000 },
            schema = { item = { type = 'string', max = 32 } },
        }, function(src, session, p)
            return I.useItem(src, session, p.item)
        end)

        LCore.RPC.register('inventory:discard', {
            stage = 'playing', exclusive = true, rate = { max = 5, per = 5000 },
            schema = { item = { type = 'string', max = 32 }, count = { type = 'integer' } },
        }, function(_, session, p)
            local res = I.removeItem(session.character.id, p.item, p.count, 'discarded')
            if not res.ok then return res end
            return ok({ message = 'Discarded.' })
        end)
    end,
})
