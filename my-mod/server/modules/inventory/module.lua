-- Inventory: per-character item counts backed by the item registry in config/items.lua.
-- Add/remove are atomic, weight- and stack-limited, and logged to the shared ledger.
--
-- Hook emitted after commit: item:changed (characterId, item, delta, newCount, reason)

local DB, U, V = MyMod.DB, MyMod.Util, MyMod.Validate
local ok, err = MyMod.ok, MyMod.err

local I = {}
MyMod.Inventory = I

local usables = {}

local function items() return MyMod.Config.Items end
local function cfg() return MyMod.Config.Inventory end

local function resolveCharacter(characterId)
    local id = U.toInteger(characterId)
    if not id or not MyMod.Characters.exists(id) then
        return err('unknown_character', 'Character not found.')
    end
    return ok(id)
end

local function countOf(characterId, item)
    return U.toInteger(DB.value('SELECT count AS n FROM mymod_inventory WHERE character_id = ? AND item = ?', { characterId, item }, 'n')) or 0
end

function I.weightOf(characterId)
    local total = 0
    for _, row in ipairs(DB.select('SELECT item, count FROM mymod_inventory WHERE character_id = ?', { characterId })) do
        local def = items()[row.item]
        if def then total = total + (def.weight or 0) * (U.toInteger(row.count) or 0) end
    end
    return total
end

local function notifyChange(characterId, item, delta, newCount, reason)
    MyMod.Hooks.emit('item:changed', characterId, item, delta, newCount, reason)
    local s = MyMod.Sessions.findByCharacter(characterId)
    if s then MyMod.RPC.push(s.src, 'inventory:changed', { item = item, count = newCount }) end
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
        DB.exec('INSERT INTO mymod_inventory (character_id, item, count) VALUES (?, ?, ?)', { characterId, item, newCount })
    elseif newCount == 0 then
        DB.exec('DELETE FROM mymod_inventory WHERE character_id = ? AND item = ?', { characterId, item })
    else
        local res = DB.exec('UPDATE mymod_inventory SET count = ? WHERE character_id = ? AND item = ? AND count = ?',
            { newCount, characterId, item, current })
        if res.affectedRows ~= 1 then DB.abort('conflict', 'Inventory changed, please try again.') end
    end
    MyMod.Economy.log(characterId, 'item', item, delta, newCount, reason, relatedId)
    DB.afterCommit(function() notifyChange(characterId, item, delta, newCount, reason) end)
    return newCount
end

function I.addItem(characterId, item, count, reason)
    return DB.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local name = DB.must(V.itemName(item))
        local n = DB.must(V.count(count, cfg().maxPerOperation))
        return ok({ item = name, count = adjust(id, name, n, reason) })
    end)
end

function I.removeItem(characterId, item, count, reason)
    return DB.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local name = DB.must(V.itemName(item))
        local n = DB.must(V.count(count, cfg().maxPerOperation))
        return ok({ item = name, count = adjust(id, name, -n, reason) })
    end)
end

function I.transferItem(fromId, toId, item, count, reason)
    return DB.atomic(function()
        local from = DB.must(resolveCharacter(fromId))
        local to = DB.must(resolveCharacter(toId))
        if from == to then DB.abort('invalid_target', 'Cannot give items to yourself.') end
        local name = DB.must(V.itemName(item))
        local n = DB.must(V.count(count, cfg().maxPerOperation))
        adjust(from, name, -n, reason, to)
        adjust(to, name, n, reason, from)
        return ok({ item = name, count = n })
    end)
end

I.getCount = MyMod.guard('inventory', function(characterId, item)
    local r = resolveCharacter(characterId)
    if not r.ok then return r end
    local name = V.itemName(item)
    if not name.ok then return name end
    return ok({ item = name.data, count = countOf(r.data, name.data) })
end)

-- Convenience for other modules: plain integer, 0 on any problem.
function I.count(characterId, item)
    local r = I.getCount(characterId, item)
    return r.ok and r.data.count or 0
end

I.getInventory = MyMod.guard('inventory', function(characterId)
    local r = resolveCharacter(characterId)
    if not r.ok then return r end
    local list, weight = {}, 0
    for _, row in ipairs(DB.select('SELECT item, count FROM mymod_inventory WHERE character_id = ? ORDER BY item', { r.data })) do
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
function I.registerUsable(item, fn)
    usables[item] = fn
end

function I.useItem(src, session, item)
    local name = V.itemName(item)
    if not name.ok then return name end
    local def = items()[name.data]
    if countOf(session.character.id, name.data) < 1 then
        return err('not_enough_items', ("You don't have any %s."):format(def.label))
    end
    local handler = usables[name.data]
    if handler then return handler(src, session, def) end
    if not def.usable then return err('not_usable', def.label .. ' cannot be used.') end
    if def.consume then
        local res = I.removeItem(session.character.id, name.data, 1, 'used')
        if not res.ok then return res end
    end
    if def.useText and MyMod.Modules.isStarted('chat') then MyMod.Chat.emote(src, def.useText) end
    return ok({ message = 'Used ' .. def.label .. '.' })
end

MyMod.Modules.register({
    name = 'inventory',
    dependsOn = { 'economy' },
    after = { 'chat' },  -- optional: item use emotes in chat when it runs
    migrations = {
        {
            version = 1,
            name = 'create_inventory',
            up = {
                [[CREATE TABLE IF NOT EXISTS mymod_inventory (
                    character_id INTEGER NOT NULL,
                    item TEXT NOT NULL,
                    count INTEGER NOT NULL CHECK (count > 0),
                    PRIMARY KEY (character_id, item)
                )]],
            },
        },
    },

    onStart = function()
        MyMod.Hooks.on('character:deleting', function(character)
            DB.exec('DELETE FROM mymod_inventory WHERE character_id = ?', { character.id })
        end)

        MyMod.RPC.register('inventory:get', { stage = 'playing' }, function(_, session)
            return I.getInventory(session.character.id)
        end)

        MyMod.RPC.register('inventory:use', {
            stage = 'playing', exclusive = true, rate = { max = 5, per = 5000 },
            schema = { item = { type = 'string', max = 32 } },
        }, function(src, session, p)
            return I.useItem(src, session, p.item)
        end)

        MyMod.RPC.register('inventory:discard', {
            stage = 'playing', exclusive = true, rate = { max = 5, per = 5000 },
            schema = { item = { type = 'string', max = 32 }, count = { type = 'integer' } },
        }, function(_, session, p)
            local res = I.removeItem(session.character.id, p.item, p.count, 'discarded')
            if not res.ok then return res end
            return ok({ message = 'Discarded.' })
        end)
    end,
})
