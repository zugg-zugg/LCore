-- Server-only settings. Listed under server_scripts, so clients never receive this file.

MyMod.Config.Server = {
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

    economy = {
        startingCash = 500,
        startingBank = 2500,
        maxTransaction = 10000000,
        maxBalance = 2000000000,
        payRange = 4.0, -- metres for /pay when positions are known
    },

    chat = {
        sayRange = 20.0,
        shoutRange = 45.0,
        whisperRange = 3.0,
        emoteRange = 20.0,
        maxLength = 220,
        -- If the sender's position is unknown, deliver local chat to everyone playing
        -- (true) or only echo it back to the sender (false).
        globalFallback = true,
        logToConsole = true,
    },

    rpc = {
        defaultRate = { max = 10, per = 10000 }, -- requests per window (ms) per player per RPC
    },

    saveIntervalMinutes = 5,
}
