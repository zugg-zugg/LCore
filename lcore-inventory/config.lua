-- Items and inventory settings. Based on Dashing's dashing_inventory (config.lua,
-- shared/items.lua), used with his permission.
--
-- Item fields (the key is the id stored in the database: letters, digits, underscore):
--   label, weight (grams), stack (most in one slot; 1 = never stacks), unique (stack 1)
--   description                         shown in the inventory
--   image = 'bread.png'                 a file in web/images/ (add 'web/images/*' to the
--                                       manifest's files); without one the label shows
--   useTime, useLabel, useMove          timed use: ms, bar text, stop when moving (default true)
--   consume, useText                    built-in use: remove one and emote useText
--   container = { slots, weight }       a bag: open it and put things inside
--   type = 'weapon', weapon = 'WEAPONSPEC_...', ammo = 'ammo_x', ammoMax, serial = true
--   type = 'ammo'                        loads the equipped weapon that takes it
--   prop = 'model'                      what lies on the ground when dropped

LCore.Config.Items = {
    -- Cash is an item: it sits in pockets, can be given, dropped and put in a bag. lcore-economy
    -- counts the cash in pockets as the character's cash. Keep weight 0 and a big stack.
    cash = { label = 'Cash', weight = 0, stack = 10000000, description = 'Paper money.' },

    bread = {
        label = 'Bread', weight = 250, stack = 20, useTime = 3000, useLabel = 'Eating',
        consume = true, useText = 'eats a piece of bread.', description = 'A fresh loaf from the corner store.',
    },
    sandwich = {
        label = 'Sandwich', weight = 250, stack = 10, useTime = 4000, useLabel = 'Eating',
        consume = true, useText = 'eats a sandwich.', description = 'Ham and cheese.',
    },
    water = {
        label = 'Water bottle', weight = 500, stack = 20, useTime = 3000, useLabel = 'Drinking',
        consume = true, useText = 'drinks from a bottle of water.', description = 'Still mineral water.',
    },
    coffee = {
        label = 'Coffee', weight = 300, stack = 10, useTime = 3000, useLabel = 'Drinking',
        consume = true, useText = 'sips a hot coffee.', description = 'Black, no sugar.',
    },
    bandage = {
        label = 'Bandage', weight = 100, stack = 10, useTime = 5000, useLabel = 'Bandaging', useMove = false,
        consume = true, useText = 'wraps a bandage around a wound.', description = 'Sterile dressing for minor cuts.',
    },
    lighter = { label = 'Lighter', weight = 50, stack = 5, description = 'A cheap plastic lighter.' },
    phone = { label = 'Phone', weight = 200, unique = true, description = 'A prepaid smartphone.' },
    id_card = { label = 'ID card', weight = 10, unique = true, description = 'State identification.' },
    lockpick = { label = 'Lockpick', weight = 150, stack = 10, description = 'A thin piece of bent metal.' },
    repairkit = { label = 'Repair kit', weight = 2000, stack = 2, description = 'Tools for basic vehicle repairs.' },

    backpack = { label = 'Backpack', weight = 800, unique = true, container = { slots = 12, weight = 20000 } },
    duffel = { label = 'Duffel bag', weight = 1200, unique = true, container = { slots = 20, weight = 35000 } },

    pistol = {
        label = 'Pistol', type = 'weapon', weight = 1100, unique = true, serial = true,
        weapon = 'WEAPONSPEC_PISTOL_CIVILIAN_DEFAULT', ammo = 'ammo_pistol', ammoMax = 120,
    },
    knife = { label = 'Knife', type = 'weapon', weight = 250, unique = true, weapon = 'WEAPONSPEC_MELEE_KNIFE_DEFAULT' },
    bat = { label = 'Baseball bat', type = 'weapon', weight = 900, unique = true, weapon = 'WEAPONSPEC_MELEE_BAT_DEFAULT' },
    ammo_pistol = { label = 'Pistol ammo', type = 'ammo', weight = 10, stack = 250 },
}

LCore.Config.Inventory = {
    pockets = { slots = 10, weight = 25000 },   -- weight in grams
    hotbar = 5,                                  -- pocket slots 1..n get the keys below
    hotbarKeys = { '1', '2', '3', '4', '5' },
    key = 'I',                                   -- opens the inventory (players can rebind it)
    defaultMode = 'gui',                         -- 'gui' or 'chat'; each player picks with /invmode
    maxPerOperation = 1000,                      -- largest count one add/remove accepts (not cash)
    cashItem = 'cash',
    giveRadius = 3.0,

    -- Things dropped on the ground: a pile per spot, gone after expiryMinutes.
    drops = {
        slots = 20,
        weight = 0,                 -- 0 = no limit
        radius = 2.5,               -- how near a pile has to be to use it
        expiryMinutes = 30,
        purgeEverySeconds = 60,
        prop = 'cardboard_box',
        showDistance = 3.0,
        interactRadius = 1.0,
        searchLabel = 'Search the ground',
    },

    -- Items every new character starts with. Starting cash is lcore-economy's startingCash.
    starter = {
        enabled = true,
        items = {
            { 'phone', 1 },
            { 'id_card', 1 },
            { 'water', 2 },
        },
    },

    weapons = {
        reportSeconds = 30,         -- how often the client reports the rounds left
        unequipOnDeath = true,
        unreadAmmo = 'keep',        -- rounds the game didn't report when put away: 'keep' or 'lose'
        enforce = 'log',            -- a weapon not from the inventory in hand: 'log' or 'remove'
        -- Off while armed: Down and Ctrl drop the weapon and its ammo in GTA VI (found with /keyprobe).
        blockControls = { 'INPUT_DROP_WEAPON', 'INPUT_DROP_AMMO' },
        drawTimeout = 3000,
    },

    -- Chat mode colours (r, g, b).
    chat = {
        head = { 255, 126, 182 },
        text = { 230, 225, 245 },
    },
}

for name, def in pairs(LCore.Config.Items) do
    def.name = name
    def.stack = def.stack or def.maxStack
    if def.unique then def.stack = 1 end
    def.stack = def.stack or 1
    def.maxStack = def.stack
    def.weight = def.weight or 0
    def.usable = def.usable or def.consume == true or nil
end

-- GTA's name hash (joaat), for weapon specs.
function LCore.joaat(text)
    local h = 0
    text = text:lower()
    for i = 1, #text do
        h = (h + text:byte(i)) & 0xFFFFFFFF
        h = (h + (h << 10)) & 0xFFFFFFFF
        h = h ~ (h >> 6)
    end
    h = (h + (h << 3)) & 0xFFFFFFFF
    h = h ~ (h >> 11)
    h = (h + (h << 15)) & 0xFFFFFFFF
    return h
end
