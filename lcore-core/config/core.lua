-- Shared core settings (sent to clients, so never put secrets here; see config/server.lua).

LCore.Config.Core = {
    serverName = 'My Roleplay Server',

    -- Switch modules off by name (missing = on). Each feature runs in its own lcore-* resource,
    -- so leaving its `ensure` out of server.cfg also switches it off. accounts and characters
    -- are core and always run. A module that needs a switched-off one does not start either
    -- (see the server log). server.cfg can also switch modules off: set lcore_modules_off "shops,jobs"
    modules = {
        -- Developer tool for the character creator (/lab, needs command.lab). Turn off on a live server.
        applab = true,
    },

    characters = {
        maxPerAccount = 3,
        allowDelete = true,
        -- Options shown in the character creator. Add entries freely; `id` is what is stored.
        sexes = {
            { id = 'male', label = 'Male' },
            { id = 'female', label = 'Female' },
        },
    },

    validation = {
        username = { min = 3, max = 20 },
        password = { min = 8, max = 72, requireLetter = true, requireDigit = true },
        -- Applies to first and last name separately. Letters plus internal hyphens/apostrophes.
        namePart = { min = 2, max = 16, maxSeparators = 2 },
        -- SetPlayerDisplayName accepts at most 32 bytes.
        fullNameMax = 32,
        age = { min = 18, max = 90 },
        backstory = { min = 30, max = 1500 },
        blockedNames = {
            'admin', 'administrator', 'moderator', 'mod', 'staff', 'owner',
            'server', 'console', 'system', 'null', 'undefined', 'nil',
        },
    },

    economy = {
        currency = '$',
    },
}
