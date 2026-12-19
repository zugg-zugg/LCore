-- Copy of @lcore-core/config/core.lua for the client (VI:MP sends clients only the files inside a resource).
-- Do not edit: change the original and run node tools/client-libs/sync.js.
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

        -- The rest is from Dashing's dashing_characters, used with his permission. Each part
        -- can be switched off (enabled = false); a part that is off is not asked in the creator.
        nationality = {
            enabled = true,
            required = false,
            options = { 'American', 'Bahamian', 'Brazilian', 'Canadian', 'Colombian', 'Cuban', 'Dominican', 'Haitian',
                'Irish', 'Italian', 'Jamaican', 'Mexican', 'Puerto Rican', 'Russian', 'Venezuelan', 'Other' },
        },
        height = { enabled = true, min = 150, max = 210, default = 175, unit = 'cm' },
        weight = { enabled = true, min = 45, max = 160, default = 75, unit = 'kg' },
        -- What others read with /examine: one line, a longer text, and attributes (a scar, an
        -- accent...). Hidden attributes are kept for the player and staff only.
        shortDescription = { enabled = true, max = 160 },
        longDescription = { enabled = true, max = 2000 },
        attributes = {
            enabled = true,
            max = 12,
            textMax = 120,
            locationMax = 32,
            kinds = { 'Scar', 'Tattoo', 'Build', 'Voice', 'Accent', 'Smell', 'Jewellery', 'Other' },
        },
        -- New characters wait for staff (characters.approve: /charpending, /charapprove, /chardeny).
        approval = false,
        examine = { enabled = true, command = 'examine', range = 5.0 },
        -- /changechar saves and goes back to character select (false removes the command).
        changeCommand = 'changechar',
        changeCooldownSeconds = 10,
    },

    -- Downed, dead and respawn (from Dashing's dashing_characters). The lcore-core `life`
    -- module; switch it off in `modules` (life = false) to leave death to the game.
    life = {
        downed = true,              -- false: a death is final until /respawn
        bleedOutSeconds = 300,      -- downed -> dead
        giveUpSeconds = 180,        -- a downed player may /respawn after this; false = never
        respawnDelaySeconds = 0,    -- wait before /respawn when dead
        returnToSpot = true,        -- after the game's own death screen, back to where they fell
        respawnCommand = 'respawn',
        reviveCommand = 'revive',   -- staff, characters.revive
        -- Where /respawn sends players: the nearest point. Empty = the game's hospital, else
        -- the spawn point. { label = 'Hospital', x = 0.0, y = 0.0, z = 0.0, heading = 0.0 }
        respawnPoints = {},
        allow = {},                 -- actions still allowed while downed or dead: { talk = true }
        text = {
            downed = 'You are downed. Wait for help.',
            dead = 'You are dead.',
            bleedOut = 'Bleeding out in %s',
            respawnIn = '/%s in %s',
            respawnNow = 'Type /%s to respawn',
        },
        -- Health is saved with the character. regen: 0.0 none, 1.0 the game's own, false = leave it.
        saveHealth = true,
        healthRegen = 0.0,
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
