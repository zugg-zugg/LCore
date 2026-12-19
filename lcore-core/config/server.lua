-- Server-only settings. Listed under server_scripts, so clients never receive this file.

LCore.Config.Server = {
    debug = false,

    accounts = {
        allowRegistration = true,
        -- PBKDF2-HMAC-SHA256 rounds. Pure-Lua hashing is slow, so this is far below what a
        -- native library would use; hashing yields every few thousand rounds so the server
        -- never stalls. Raising it later is safe: older hashes are upgraded on next login.
        pbkdf2Iterations = 20000,
        maxAccountsPerLicense = 3,         -- 0 disables the limit
        maxFailedLoginsPerConnection = 5,  -- then the player is kicked
        lockAfterFailedLogins = 8,         -- per account, across connections
        lockMinutes = 15,
    },

    -- Where new characters appear, and the bucket characters play in. Leave x/y/z out to use
    -- server.cfg's `vimp_spawn` (VI:MP's own spawn point, a Vice City beach by default).
    -- Find coordinates in game with the built-in /pos command.
    spawn = { bucket = 0 },
    fallbackSpawn = { x = -2283.9, y = -5936.5, z = 2.9, heading = 0.0 },

    -- Players who are logging in or choosing a character are moved to their own routing
    -- bucket (base + server id) so they neither see nor are seen by anyone.
    isolationBucketBase = 50000,

    -- Ped model per sex id. nil keeps the game's own character. GTA VI models are 64-bit keys
    -- written as '0x' + 16 hex digits (names don't work), e.g. '0x6B13B6B43F959856' (Lucia).
    models = {
        male = nil,
        female = nil,
    },

    rpc = {
        defaultRate = { max = 10, per = 10000 }, -- requests per window (ms) per player per RPC
    },

    saveIntervalMinutes = 5,

    -- Staff roles (from Dashing's dashing_utils). A role is given in server.cfg:
    --   add_principal identifier.license:<license> group.admin
    -- lcore-core links each group.<role> to its role at start, which needs
    --   add_ace resource.lcore-core command.add_ace allow
    -- A role gets the permissions of every role it `includes`, and the permissions in `grants`.
    -- A permission listed under `restricted` is held only by the roles named there, directly.
    -- Any permission in neither list is checked as a plain ACE (add_ace ... allow).
    roles = {
        acePrefix = 'lcore.staff.',
        list = {
            { key = 'manager', label = 'Management', color = '#d64545', level = 100, includes = { 'leaddev', 'leadadmin' } },
            { key = 'leaddev', label = 'Lead Developer', color = '#9b59b6', level = 90, includes = { 'dev', 'leadadmin' } },
            { key = 'leadadmin', label = 'Lead Admin', color = '#3cc864', level = 80, includes = { 'admin' } },
            { key = 'lorelead', label = 'Lore Lead', color = '#ffa500', level = 70, includes = { 'leadadmin', 'gamemaster' } },
            { key = 'admin', label = 'Admin', color = '#3cc864', level = 60, includes = { 'moderator' } },
            { key = 'dev', label = 'Developer', color = '#9b59b6', level = 50 },
            { key = 'gamemaster', label = 'Game Master', color = '#ffa500', level = 45, includes = { 'moderator' } },
            { key = 'moderator', label = 'Moderator', color = '#3d80cc', level = 40, includes = { 'support' } },
            { key = 'support', label = 'Support', color = '#3d80cc', level = 20 },
        },
        grants = {
            support = { 'characters.approve', 'tickets.view', 'tickets.cat.question', 'admin.notes.view' },
            moderator = { 'admin.players', 'admin.kick', 'admin.warn', 'admin.notes.add', 'tickets.cat.playerreport',
                'tickets.cat.adminrequest', 'help.edit', 'inventory.giveitem', 'inventory.view', 'admin.teleport',
                'admin.bring', 'admin.revive', 'admin.noclip', 'admin.invisible', 'characters.revive' },
            admin = { 'lcore.admin', 'admin.ban', 'admin.permban', 'admin.unban', 'tickets.all', 'dev.tools', 'admin.freeze',
                'admin.godmode', 'characters.edit', 'inventory.clear' },
            leadadmin = { 'help.purge', 'admin.spectate' },
            dev = { 'dev.tools', 'tickets.view', 'tickets.cat.bugreport' },
        },
        restricted = {
            ['tickets.manage'] = { manager = true },
            ['admin.log'] = { manager = true },
        },
        -- Warn once in the console when a dotted permission is in neither list.
        warnUnlisted = true,
    },

    -- Player-to-server requests (RPC) across all names, per player (Dashing's callback limit).
    -- Each RPC keeps its own `rate` as well; this one catches a client flooding many names.
    requests = { perSecond = 15, burst = 30, floodLogSeconds = 60 },

    -- Server-to-player questions (RPC.ask): how long to wait for the answer.
    askTimeoutMs = 10000,

    -- Timed actions (progress bar, cancel on move, Backspace or Esc).
    actions = {
        checkMs = 250,
        moveTolerance = 1.5,          -- metres
        busyMessage = "You're busy.",
        allowWhileBusy = {},          -- action names allowed during a timed action: { eat = true }
        cancelCommand = 'cancel',     -- false removes /cancel
    },

    -- Per-character data for other resources (LCore.Characters.setMeta / exports setMeta).
    characterMeta = { maxBytes = 16384, maxValueBytes = 4096, flushMs = 5000, warnUnregistered = true },

    -- Script teleports (VI:MP 0.3.5+ reports fast movement as suspicious).
    movement = { teleportGraceMs = 15000, logSeconds = 60 },

    -- The lcore_core_logs table: batched writes, and error reports from clients and servers.
    logs = {
        flushMs = 2000,
        maxBatch = 100,
        maxDataLength = 8000,
        console = false,              -- true, or { ['category'] = true } to also print
        retainDays = 30,              -- default; 0 keeps rows forever
        purgeEveryMinutes = 60,
        purgeChunk = 1000,            -- rows per DELETE, so a purge never holds the database long
        -- Severity (info, notice, warn, high, critical) and retention by category. A family
        -- ('admin:*') covers every category that starts with it; an exact name wins over it.
        categories = {
            ['admin:*'] = { severity = 'notice', retainDays = 365 },
            ['command:denied'] = { severity = 'notice', retainDays = 90 },
            ['account:loginFailed'] = { severity = 'notice', retainDays = 90 },
            ['account:locked'] = { severity = 'warn', retainDays = 90 },
            ['account:*'] = { retainDays = 90 },
            ['money:changed'] = { retainDays = 90 },
            ['error:*'] = { severity = 'warn', retainDays = 14 },
            ['rpc:flood'] = { severity = 'warn' },
            ['player:moveSuspicious'] = { severity = 'warn', retainDays = 90 },
            ['inventory:weaponmismatch'] = { severity = 'high', retainDays = 90 },
            ['devtools:*'] = { retainDays = 7 },
        },
        errorRepeatMs = 60000,        -- the same error is logged once per this window
        errorMaxLength = 1500,
        clientErrorsPerMinute = 10,
    },

    -- Messages for commands registered with LCore.Commands.register.
    commandText = {
        denied = "You can't use that.",
        throttled = 'Slow down.',
        notReady = 'Not available right now, try again shortly.',
        failed = 'Something went wrong.',
        cantAct = "You can't do that right now.",
    },
}
