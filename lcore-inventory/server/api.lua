-- exports['lcore-inventory']:addItem(characterId, 'bread', 2, 'shop:general:buy')
-- Every call returns { ok, data | error, message } (count returns a plain number). Called
-- inside another resource's transaction, the change commits or rolls back with it.

local I = LCore.Inventory

local API = {
    addItem = I.addItem,
    removeItem = I.removeItem,
    transferItem = I.transferItem,
    getCount = I.getCount,
    count = I.count,
    getInventory = I.getInventory,
    itemName = I.itemName,
    -- The handler runs as handler(src, session, itemDef) and must not Wait().
    registerUsable = function(item, fn) return I.registerUsable(item, fn, GetInvokingResource()) end,
}

for name, fn in pairs(API) do exports(name, fn) end
