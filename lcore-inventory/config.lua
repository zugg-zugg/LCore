-- Item registry. The key is the item id stored in the database (letters, digits, underscore).
-- weight is in grams. consume = true removes one on use and prints useText as an emote.

LCore.Config.Items = {
    bread = {
        label = 'Bread', weight = 250, maxStack = 20,
        usable = true, consume = true, useText = 'eats a piece of bread.',
        description = 'A fresh loaf from the corner store.',
    },
    water = {
        label = 'Water Bottle', weight = 500, maxStack = 20,
        usable = true, consume = true, useText = 'drinks from a bottle of water.',
        description = 'Still mineral water.',
    },
    coffee = {
        label = 'Coffee', weight = 300, maxStack = 10,
        usable = true, consume = true, useText = 'sips a hot coffee.',
        description = 'Black, no sugar.',
    },
    bandage = {
        label = 'Bandage', weight = 100, maxStack = 10,
        usable = true, consume = true, useText = 'wraps a bandage around a wound.',
        description = 'Sterile dressing for minor cuts.',
    },
    phone = {
        label = 'Phone', weight = 200, maxStack = 1,
        description = 'A prepaid smartphone.',
    },
    lockpick = {
        label = 'Lockpick', weight = 150, maxStack = 10,
        description = 'A thin piece of bent metal.',
    },
    repairkit = {
        label = 'Repair Kit', weight = 2000, maxStack = 2,
        description = 'Tools for basic vehicle repairs.',
    },
}

LCore.Config.Inventory = {
    maxWeight = 25000,      -- grams a character can carry
    maxPerOperation = 1000, -- largest count accepted by one add/remove call
    key = 'I',              -- default key for the inventory (players can rebind it)
}
