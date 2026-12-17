-- LCore RPChat: server configuration.
--
-- This file is a server script: clients never download it. The server sends each client
-- only what the UI needs to draw (channel labels, colours, themes, UI defaults).
--
-- Every value has a working default. Change what you need and restart the resource.
-- Distances are metres, times are as named (Ms = milliseconds, Sec = seconds).
-- Colours are '#RRGGBB' or '#RRGGBBAA'.
--
-- ACE permissions used (grant them in server.cfg with add_ace):
--   rpchat.admin               everything below
--   rpchat.logs                /chatlog (search and export the server chat log)
--   rpchat.mute                /chatmute and /chatunmute
--   rpchat.bypass              skips rate limits, the duplicate filter and ignore lists
--   rpchat.channel.<id>        only for channels whose `permission` names it
--   rpchat.department.<id>     department membership when no framework job grants it

RPChat = RPChat or {}

RPChat.Config = {
    -- Print extra diagnostics to the server console.
    debug = false,

    ---------------------------------------------------------------------------------------
    -- Framework integration
    ---------------------------------------------------------------------------------------
    framework = {
        -- 'auto'  : use the framework resource below when it is started, otherwise run standalone.
        -- 'my-mod': always expect it (logs a warning if it is missing).
        -- 'none'  : standalone. Names are player names, departments come from ACE only,
        --           and item requirements are never met (staff with rpchat.bypass skip them).
        mode = 'auto',
        resource = 'my-mod',
        -- With a framework: players who have not picked a character can neither send
        -- nor receive chat (keeps the login screen private).
        requireCharacter = true,
    },

    ---------------------------------------------------------------------------------------
    -- Input limits and anti-spam (all enforced server-side)
    ---------------------------------------------------------------------------------------
    limits = {
        maxLength = 300,            -- characters per message, after cleaning
        maxRepeatedChars = 6,       -- "nooooooooo" is cut to this many repeats
        maxCapsRatio = 0.7,         -- above this share of capitals (in messages of 12+ letters)...
        capsAction = 'lower',       -- ...'lower' converts to lower case, 'block' refuses, 'off' ignores
        stripZeroWidth = true,      -- remove zero-width and text-direction control characters
    },

    rateLimit = {
        -- Token buckets: at most `max` actions per `per` milliseconds, refilling smoothly.
        messages = { max = 5, per = 6000 },     -- chat lines of any channel
        commands = { max = 8, per = 6000 },     -- non-message commands (/radio, /ignore, ...)
        typing   = { max = 12, per = 6000 },    -- typing indicator updates
        control  = { max = 10, per = 5000 },    -- settings, position and vehicle reports
        duplicateWindowSec = 15,    -- refuse the exact same text again within this time (0 = off)
        -- Repeated refusals inside `violationWindowSec` trigger an automatic mute.
        violationsBeforeMute = 6,   -- 0 disables automatic muting
        violationWindowSec = 60,
        autoMuteMinutes = 2,
    },

    profanity = {
        enabled = false,
        mode = 'mask',              -- 'mask' replaces letters with `maskChar`, 'block' refuses the message
        maskChar = '*',
        -- Lower-case words or Lua patterns (whole-word match). Example: { 'badword', 'sl[u]+r' }
        words = {},
        channelsExempt = {},        -- channel ids the filter skips, e.g. { 'department' }
    },

    ---------------------------------------------------------------------------------------
    -- Positions and proximity
    ---------------------------------------------------------------------------------------
    position = {
        -- Positions come from the server (GetEntityCoords of the player's entity). If the
        -- server has none for a player, the client may report it instead (checked below).
        clientReports = true,
        clientReportMs = 2000,       -- how often a client reports when asked to
        maxSpeed = 120.0,            -- m/s; faster jumps in client reports are ignored (teleports excepted after 10 s)
        -- Players are bucketed in a grid so proximity lookups only scan nearby cells.
        gridCellSize = 64.0,
        gridRefreshMs = 1000,
        -- Sender position unknown: 'sender' echoes the line only to the sender,
        -- 'global' delivers it to everyone who can chat.
        unknownFallback = 'sender',
        -- Only players in the same routing bucket hear each other.
        respectRoutingBuckets = true,
    },

    ---------------------------------------------------------------------------------------
    -- Channels
    ---------------------------------------------------------------------------------------
    -- Plain text (no /command) goes to this channel unless the player picked another one in
    -- the chat window's channel menu.
    defaultChannel = 'local',

    -- How an addressed recipient ("@John hi", "@12 hi") is shown inside a format's {to}.
    targetFormat = ' (to {target})',

    -- Every channel and quick action is data. Add one by adding an entry; no code changes.
    --
    --   enabled      false hides the channel and its commands
    --   label        shown in the UI filter and channel menu
    --   kind         how recipients are chosen:
    --                  'proximity'  everyone within `radius` of the sender
    --                  'global'     everyone who can chat
    --                  'direct'     one player named in the first argument (/pm 12 hi)
    --                  'radio'      everyone tuned to the sender's frequency (see `radio`)
    --                  'department' members of the sender's department (see `departments`)
    --                  'scene'      like proximity, and the text stays at that spot for
    --                               players who walk up later (see `scenes`)
    --   radius       metres, for proximity and scene
    --   commands     slash commands that post to this channel (first is the main one)
    --   format       template; tokens: {name} {text} {to} {id} {freq} {dept} {result}
    --   style        UI style class: speech, whisper, low, shout, action, ooc, private,
    --                radio, department, megaphone, scene, system
    --   color        text colour in the UI (players may override it locally)
    --   prefix       short tag drawn before the line ('' for none)
    --   selectable   offered in the chat window's channel menu for plain text
    --   permission   ACE object needed to post (nil = anyone)
    --   departments  only members of these departments may post (nil = anyone)
    --   requires     { vehicleOrItem = true, item = 'megaphone' }: sender must be in a
    --                vehicle (client-reported) or carry the item (framework inventory)
    --   targeting    allow "@name" / "@id" addressing
    --   nameStyle    'character' (RP name) or 'player' (account name)
    --   transform    'shout' or 'try' (see server/format.lua; add more through the API)
    --   log          false keeps this channel out of the server log
    --   tts          true = eligible for the player's text-to-speech setting by default
    --   description  one line shown in the /chathelp window
    channels = {
        ['local'] = {
            enabled = true, label = 'Local', kind = 'proximity', radius = 15.0,
            description = 'Talk to people around you.',
            commands = { 'local', 'l', 'say' },
            format = '{name} says{to}: {text}',
            style = 'speech', color = '#E8E8E8', prefix = '',
            selectable = true, targeting = true, nameStyle = 'character', tts = true,
        },
        whisper = {
            enabled = true, label = 'Whisper', kind = 'proximity', radius = 2.0,
            description = 'Whisper to people right next to you.',
            commands = { 'whisper', 'w' },
            format = '{name} whispers{to}: {text}',
            style = 'whisper', color = '#B9B9C8', prefix = '',
            selectable = true, targeting = true, nameStyle = 'character', tts = true,
        },
        low = {
            enabled = true, label = 'Low', kind = 'proximity', radius = 6.0,
            description = 'Speak quietly so only people close by hear.',
            commands = { 'low', 'lo' },
            format = '{name} says quietly{to}: {text}',
            style = 'low', color = '#CFCFD6', prefix = '',
            selectable = true, targeting = true, nameStyle = 'character', tts = true,
        },
        shout = {
            enabled = true, label = 'Shout', kind = 'proximity', radius = 40.0,
            description = 'Shout so people far away hear you.',
            commands = { 'shout', 's' },
            format = '{name} shouts{to}: {text}',
            style = 'shout', color = '#FFFFFF', prefix = '',
            selectable = true, targeting = true, nameStyle = 'character', transform = 'shout', tts = true,
        },
        megaphone = {
            enabled = true, label = 'Megaphone', kind = 'proximity', radius = 90.0,
            description = 'Speak through a megaphone (in a vehicle or carrying one).',
            commands = { 'megaphone', 'mp' },
            format = '[Megaphone] {name}: {text}',
            style = 'megaphone', color = '#FFD24A', prefix = '',
            selectable = false, targeting = false, nameStyle = 'character', transform = 'shout',
            requires = { vehicleOrItem = true, item = 'megaphone' },
            -- Uncomment to limit to departments: departments = { 'police', 'ems' },
        },
        ooc = {
            enabled = true, label = 'OOC', kind = 'global',
            description = 'Out-of-character chat to everyone on the server.',
            commands = { 'ooc', 'o' },
            format = '(( {name} [{id}]: {text} ))',
            style = 'ooc', color = '#8FB8DE', prefix = '[OOC]',
            selectable = true, targeting = false, nameStyle = 'player',
        },
        looc = {
            enabled = true, label = 'Local OOC', kind = 'proximity', radius = 15.0,
            description = 'Out-of-character chat to people near you.',
            commands = { 'b', 'looc' },
            format = '(( {name} [{id}]: {text} ))',
            style = 'ooc', color = '#9FB0C0', prefix = '[LOOC]',
            selectable = true, targeting = false, nameStyle = 'character',
        },
        private = {
            enabled = true, label = 'Private', kind = 'direct',
            description = 'Private message to one player: /pm <id or name> <text>.',
            commands = { 'pm', 'dm', 'msg' },
            format = '{name} [{id}]{to}: {text}',
            style = 'private', color = '#F5A3E1', prefix = '[PM]',
            selectable = false, targeting = false, nameStyle = 'character',
        },
        radio = {
            enabled = true, label = 'Radio', kind = 'radio',
            description = 'Talk on your radio frequency (tune in with /radio).',
            commands = { 'r', 'radiosay' },
            format = '[{freq} MHz] {name}: {text}',
            style = 'radio', color = '#7FD4A8', prefix = '',
            selectable = true, targeting = false, nameStyle = 'character', tts = true,
        },
        department = {
            enabled = true, label = 'Department', kind = 'department',
            description = 'Talk to your department: /dep [department] <text>.',
            commands = { 'dep', 'd', 'department' },
            format = '[{dept}] {name}: {text}',
            style = 'department', color = '#6FA8FF', prefix = '',
            selectable = true, targeting = false, nameStyle = 'character', tts = true,
        },

        -- Quick actions: drawn in their own style so they never look like speech.
        me = {
            enabled = true, label = '/me', kind = 'proximity', radius = 15.0,
            description = 'Describe an action your character does.',
            commands = { 'me' },
            format = '* {name} {text}',
            style = 'action', color = '#C2A2F2', prefix = '',
            selectable = false, nameStyle = 'character',
        },
        ['do'] = {
            enabled = true, label = '/do', kind = 'proximity', radius = 15.0,
            description = 'Describe the scene or the result of an action.',
            commands = { 'do' },
            format = '* {text} (( {name} ))',
            style = 'action', color = '#A9C6F0', prefix = '',
            selectable = false, nameStyle = 'character',
        },
        ame = {
            -- "Action above head": a short visible action for people close by.
            enabled = true, label = '/ame', kind = 'proximity', radius = 10.0,
            description = 'Show a short action to people near you.',
            commands = { 'ame' },
            format = '> {name} {text}',
            style = 'action', color = '#D7B8FF', prefix = '',
            selectable = false, nameStyle = 'character',
        },
        try = {
            enabled = true, label = '/try', kind = 'proximity', radius = 15.0,
            description = 'Attempt an action; the result is random success or failure.',
            commands = { 'try' },
            format = '* {name} tries to {text} and {result}.',
            style = 'action', color = '#E3C08D', prefix = '',
            selectable = false, nameStyle = 'character', transform = 'try',
        },
        scene = {
            enabled = true, label = '/scene', kind = 'scene', radius = 15.0,
            description = 'Leave a scene description that people arriving later see.',
            commands = { 'scene' },
            format = '[Scene] {text}',
            style = 'scene', color = '#9BD3D0', prefix = '',
            selectable = false, nameStyle = 'character',
        },
    },

    -- Words used by the 'try' transform. successChance is 0..1.
    try = { successChance = 0.5, success = 'succeeds', failure = 'fails' },

    ---------------------------------------------------------------------------------------
    -- Radio
    ---------------------------------------------------------------------------------------
    radio = {
        minFrequency = 1.0,
        maxFrequency = 999.9,
        -- Item the sender must carry to tune in or talk (framework inventory). nil = none.
        requireItem = nil,          -- e.g. 'radio'
        -- Frequency ranges limited to departments. Members of any listed department may join.
        restricted = {
            { from = 900.0, to = 999.9, departments = { 'police', 'ems' } },
        },
        -- People standing next to someone talking on the radio hear their half (0 = off).
        overhearRadius = 2.5,
        overhearFormat = '{name} says (radio): {text}',
    },

    ---------------------------------------------------------------------------------------
    -- Departments
    ---------------------------------------------------------------------------------------
    -- A player belongs to a department if their framework job is in `jobs` (and they are on
    -- duty when `requireOnDuty`), or if they have the ACE `rpchat.department.<id>`.
    -- `hears` lists other departments whose members also receive this department's messages.
    departments = {
        police = { label = 'Police', jobs = { 'police' }, requireOnDuty = false, hears = {} },
        ems    = { label = 'EMS', jobs = { 'ems' }, requireOnDuty = false, hears = {} },
    },
    -- Membership is cached for this long, so department messages stay cheap.
    departmentCacheSec = 10,

    ---------------------------------------------------------------------------------------
    -- Scenes (/scene)
    ---------------------------------------------------------------------------------------
    scenes = {
        lifetimeMinutes = 60,
        maxPerPlayer = 3,           -- oldest scene is replaced
        maxTotal = 200,
        revealRadius = 12.0,        -- players walking within this distance later see it once
    },

    ---------------------------------------------------------------------------------------
    -- Conversation features
    ---------------------------------------------------------------------------------------
    replies = {
        -- Recent messages remembered server-side for replies and threads.
        remember = 2000,
        excerptLength = 80,
    },

    typing = {
        enabled = true,             -- admin switch; players can also opt out in settings
        radius = 12.0,
        timeoutSec = 10,            -- a "typing" state with no update expires after this
    },

    afk = {
        enabled = true,
        timeoutSec = 300,           -- no movement, chat or typing for this long = AFK
        checkIntervalSec = 5,
        moveThreshold = 1.0,        -- metres of movement that count as activity
        radius = 25.0,              -- who sees the AFK marker
        announce = true,            -- post "X is now AFK" / "X is back" to nearby players
    },

    ---------------------------------------------------------------------------------------
    -- Server chat log
    ---------------------------------------------------------------------------------------
    logging = {
        enabled = true,
        console = false,            -- also print each line to the server console
        retentionDays = 30,         -- rows older than this are deleted (0 = keep forever)
        maxRows = 1000000,          -- hard cap; oldest rows go first (0 = no cap)
        flushMs = 2000,             -- buffered rows are written in one transaction this often
        searchLimit = 30,           -- default and maximum rows /chatlog shows in game
        exportLimit = 100000,       -- max rows per /chatlog export file
        -- Exports are written with SaveResourceFile into <exportResource>/<exportFolder>/.
        -- nil = this resource. With `vimp_autoreload 1` writing into a started resource's
        -- folder may restart it, so point this at a resource that is not autoreloaded.
        exportResource = nil,
        exportFolder = 'logs',
    },

    mutes = {
        persist = true,             -- mutes survive reconnects and restarts (stored in vimp.db)
        maxMinutes = 10080,         -- one week
    },

    ---------------------------------------------------------------------------------------
    -- Built-in commands (handlers live in server/commands.lua). Rename or disable freely.
    -- `help` is the usage shown in /chathelp, `description` its one-line explanation.
    ---------------------------------------------------------------------------------------
    commands = {
        radio       = { enabled = true, aliases = { 'freq' }, help = '/radio <frequency|off>', description = "Tune your radio to a frequency, or turn it off." },
        ignore      = { enabled = true, aliases = {}, help = '/ignore <id|name>', description = "Hide messages from a player." },
        unignore    = { enabled = true, aliases = {}, help = '/unignore <id|name>', description = "Show a player's messages again." },
        ignorelist  = { enabled = true, aliases = {}, help = '/ignorelist', description = "List the players you ignore." },
        clearscenes = { enabled = true, aliases = {}, help = '/clearscenes', description = "Remove the scenes you placed." },
        chatmute    = { enabled = true, aliases = {}, help = '/chatmute <id> <minutes> [reason]', description = "Stop a player from chatting for some minutes.", permission = 'rpchat.mute' },
        chatunmute  = { enabled = true, aliases = {}, help = '/chatunmute <id|license>', description = "Let a muted player chat again.", permission = 'rpchat.mute' },
        chatlog     = { enabled = true, aliases = {}, help = '/chatlog [export] [ch=] [char=] [player=] [from=] [to=] [text=] [limit=]', description = "Search the server chat log, or export it to a file.", permission = 'rpchat.logs' },
        chathelp    = { enabled = true, aliases = {}, help = '/chathelp', description = "Open this list of commands." },
    },

    -- Slash commands the chat window does not know are passed to the server's command system
    -- as if typed into VI:MP's own chat (ExecutePlayerCommand), so other resources' commands
    -- keep working. Set false to refuse unknown commands instead.
    forwardUnknownCommands = true,

    -- Also handle lines typed into VI:MP's built-in chat (server event chatMessage), in case
    -- it is still enabled. They are treated as plain text in the default channel.
    handleBuiltinChat = true,

    ---------------------------------------------------------------------------------------
    -- Client UI defaults (players can change these in the settings panel)
    ---------------------------------------------------------------------------------------
    ui = {
        -- Key that opens the chat window. Players can rebind it; their choice is stored on
        -- their machine. Names: A-Z, 0-9, F1-F3, F11, F12, ENTER, TAB, SPACE, Y, T, ...
        -- VI:MP reserves F4-F10, INSERT and ` (backquote).
        openKey = 'T',
        -- false: players cannot change colours, fonts, layout or key (accessibility options stay).
        allowCustomization = true,

        -- Default for new players. Each player can switch timestamps on or off in settings
        -- or with /timestamps.
        timestamps = { enabled = false, format = 'HH:mm' },  -- tokens: HH H hh h mm ss A
        messageLifetimeSec = 15,    -- unfocused, a message fades out after this (0 = never)
        fadeSec = 2,
        maxScrollback = 600,        -- messages kept in the window for this session
        -- A chat log kept on the player's own computer, which they switch on in settings.
        -- Stored as LCRP1 lines (the server log's format) in the game's storage file
        -- vimp-kvp-lcore-rpchat.txt, so tools/logsearch.lua can read it after the game.
        -- Players search it in game with /search.
        localLog = {
            allowed = true,         -- false: the option is hidden and nothing is stored
            defaultOn = false,      -- whether new players start with it on
            maxLines = 5000,        -- oldest lines are dropped past this (about 150 bytes each)
        },
        -- Message tools players see on hover. Switch any of them off for the whole server.
        features = {
            replies = true,     -- reply to a message (the server also refuses replies when off)
            threads = true,     -- show a whole conversation
            bookmarks = true,   -- save messages (and the saved-only filter in the chat log window)
            copy = true,        -- copy a message
            search = true,      -- /search: the chat log window
        },
        -- Where the /chathelp and /search windows open (players can move and resize them).
        helpWindow = { width = 520, height = 440 },
        -- While the chat is open the game should not react to the mouse and keyboard, so
        -- moving or resizing the window does not swing the camera or move the character.
        --   keyboard  stop the game reading keys (VI:MP SetGameKeyboardBlocked)
        --   controls  game controls disabled every frame while the chat is open, by name
        --             (hashed like GetHashKey('INPUT_ENTER')) or by hash number. GTA VI's
        --             control names are not documented yet: with `debug 1`, the console
        --             command `controls` logs the active control ids for 15 s, so ids that
        --             still get through can be added here as numbers.
        -- If VI:MP refuses the native, the client logs it once and carries on without.
        -- Players can still move and resize the window from the keyboard (see README).
        blockGameInput = {
            enabled = true,
            keyboard = true,
            controls = {
                'INPUT_LOOK_LR', 'INPUT_LOOK_UD',            -- camera
                'INPUT_ATTACK', 'INPUT_AIM',                 -- clicks
                'INPUT_NEXT_WEAPON', 'INPUT_PREV_WEAPON',    -- mouse wheel
                'INPUT_SELECT_WEAPON', 'INPUT_NEXT_CAMERA', 'INPUT_LOOK_BEHIND',
            },
        },
        -- The window starts locked: no frame, no handles, just the messages and the input
        -- line. Players unlock it from settings or with /chatlayout to move or restyle it.
        startLocked = true,
        maxQueued = 10,             -- speech queue length
        snapping = { edgePx = 18, gridPx = 10 },

        defaultTheme = 'clear',
        fonts = { 'Segoe UI', 'Arial', 'Verdana', 'Tahoma', 'Consolas', 'Georgia' },
        -- Themes are data: add entries freely. Alpha values are 0..1.
        themes = {
            midnight = {
                label = 'Midnight',
                background = '#0E1016', backgroundAlpha = 0.62,
                text = '#E8E8EC', accent = '#7C9CFF', inputBackground = '#161A22', inputAlpha = 0.9,
            },
            paper = {
                label = 'Paper',
                background = '#F4F1EA', backgroundAlpha = 0.88,
                text = '#1E1E1E', accent = '#9B4D2E', inputBackground = '#FFFFFF', inputAlpha = 0.95,
            },
            clear = {
                label = 'Clear',
                background = '#000000', backgroundAlpha = 0.0,
                text = '#FFFFFF', accent = '#FFFFFF', inputBackground = '#000000', inputAlpha = 0.35,
            },
        },
        font = 'Segoe UI',
        fontScale = 1.0,
        window = { x = 24, y = 300, width = 560, height = 300 },  -- pixels, from the top left

        -- Text-to-speech uses the browser engine's speech synthesis (WebView2) when present.
        -- If it is absent, the client fires the event 'lcore-rpchat:tts' so another resource
        -- can speak instead. See README "Accessibility".
        ttsAllowed = true,

        systemColor = '#F2C46B',
        errorColor = '#FF7B7B',
    },
}
