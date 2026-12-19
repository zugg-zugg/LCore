-- lcore-inventory exports. The container, cash and staff calls come from Dashing's
-- dashing_inventory (server/main.lua exports), used with his permission.
--
-- exports['lcore-inventory']:addItem(characterId, 'bread', 2, 'shop:general:buy')
-- Results are { ok, data | error, message } unless noted. Called inside another resource's
-- transaction, a change commits or rolls back with it. Handlers passed in must not Wait().

local I = LCore.Inventory
local U = LCore.Util

local function pocketsOfSrc(src)
    local s = LCore.Sessions.get(tonumber(src))
    return s and s.character and I.pockets(s.character.id).id or nil
end

local function inv(fn) return function(...) return I.atomic(fn, ...) end end

local API = {
    -- By character id, on their pockets.
    addItem = I.addItem,
    removeItem = I.removeItem,
    transferItem = I.transferItem,
    getCount = I.getCount,
    count = I.countOf,                   -- plain number
    getInventory = I.getInventory,
    itemName = I.itemName,
    getCash = I.getCash,                 -- plain number
    addCash = I.addCash,
    removeCash = I.removeCash,

    -- handler(src, session, itemDef, slotRow) returns nothing, a message table or an ok/err
    -- result. opts = { duration, label, cancelOnMove } makes it timed. nil fn removes it.
    registerUsable = function(item, fn, opts) return I.registerUsable(item, fn, opts, GetInvokingResource()) end,

    -- Containers for other resources (trunks, stashes): register a type once, then get a
    -- container per owner id and add, remove or list.
    registerContainerType = function(ownerType, opts) return I.registerType(ownerType, opts, GetInvokingResource()) end,
    getContainer = function(ownerType, ownerId, opts)
        if type(ownerType) ~= 'string' or ownerId == nil then return nil end
        local r = I.atomic(function()
            local c = I.find(ownerType, ownerId)
            if c then return c.id end
            if ownerType ~= 'character' and not I.types[ownerType] then
                local slots = type(opts) == 'table' and U.toInteger(opts.slots)
                if not slots or slots < 1 then I.fail('notype', 'Register the container type first, or pass slots.') end
                return I.ensure(ownerType, ownerId, { slots = slots, weight = math.max(0, math.floor(tonumber(opts.weight) or 0)) }).id
            end
            return I.ensure(ownerType, ownerId).id
        end)
        return r.ok and r.data or nil
    end,
    getCapacity = function(cid)
        local c = I.container(cid)
        if not c then return nil end
        local slots, weight = I.capacity(c)
        return { slots = slots, weight = weight, used = I.used(c.id), carried = I.weight(c.id) }
    end,
    getItems = function(cid) return I.items(U.toInteger(cid)) end,
    addToContainer = inv(function(cid, name, amount, metadata, note)
        return I.addTo(U.toInteger(cid), name, amount, metadata, note or GetInvokingResource())
    end),
    removeFromContainer = inv(function(cid, name, amount, note)
        return I.removeFrom(U.toInteger(cid), name, amount, note or GetInvokingResource())
    end),
    moveItem = inv(function(src, fromCid, fromSlot, toCid, toSlot, amount)
        return I.move(tonumber(src) or 0, U.toInteger(fromCid), fromSlot, U.toInteger(toCid), toSlot, amount)
    end),

    -- By player (their loaded character's pockets).
    getPockets = pocketsOfSrc,
    getPlayerItemCount = function(src, name)
        local cid = pocketsOfSrc(src)
        return cid and I.count(cid, name) or 0
    end,
    canCarry = function(src, name, amount)
        local cid = pocketsOfSrc(src)
        if not cid then return false end
        local d = LCore.Config.Items[name]
        if not d then return false end
        -- A trial add that is always rolled back.
        local r = I.atomic(function()
            I.addTo(cid, name, amount)
            I.fail('trial')
        end)
        return r.error == 'trial'
    end,
    removeFromSlot = function(src, slot, amount, note)
        local cid = pocketsOfSrc(src)
        if not cid then return I.error('nocharacter') end
        return I.atomic(function()
            local it = I.atSlot(cid, slot)
            if not it then I.fail('empty') end
            local n = U.toInteger(amount) or 1
            if n < 1 or n > it.amount then I.fail('amount') end
            I.take(it, n, note or GetInvokingResource())
        end)
    end,
    getMode = function(src) return I.mode(LCore.Sessions.get(tonumber(src))) end,
    isEquipped = function(itemId) return I.Weapons.isEquipped(itemId) end,

    -- Staff (lcore-admin).
    getContents = I.Admin.contents,
    getItemList = I.Admin.itemList,
    giveItem = I.Admin.give,
    clearContents = I.Admin.clear,
}

for name, fn in pairs(API) do exports(name, fn) end
