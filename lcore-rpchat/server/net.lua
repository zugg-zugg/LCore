-- Network boundary. Every client event is rate-limited and type-checked here before any
-- service sees it. Clients receive only display data (see clientConfig).
--
-- client -> server                         server -> client
--   lcore-rpchat:ready   ()                  lcore-rpchat:init      (clientConfig)
--   lcore-rpchat:send    (line, {channel,    lcore-rpchat:msg       (message payload)
--                         replyTo})          lcore-rpchat:presence  (typing / afk)
--   lcore-rpchat:typing  (bool)              lcore-rpchat:state     ({frequency, ...})
--   lcore-rpchat:prefs   ({shareTyping})     lcore-rpchat:needPos   (bool, intervalMs)
--   lcore-rpchat:vehicle (bool)
--   lcore-rpchat:pos     (x, y, z)
--   lcore-rpchat:active  ()

RPChat.Net = {}
local N = RPChat.Net
local E, U = RPChat.Engine, RPChat.Util
local Reg, Players, R, PL, Pr = RPChat.Registry, RPChat.Players, RPChat.RateLimit, RPChat.Pipeline, RPChat.Presence

local nativeRegistered = {}

-- The display subset of the config a client needs.
function N.clientConfig(src)
    local cfg = RPChat.Config
    local list = {}
    local needsVehicle = false
    for id, c in pairs(Reg.channels()) do
        if type(c.requires) == 'table' and c.requires.vehicleOrItem then needsVehicle = true end
        list[#list + 1] = {
            id = id, label = c.label, style = c.style, color = c.color, prefix = c.prefix,
            selectable = c.selectable == true, command = c.commands[1], tts = c.tts == true,
        }
    end
    table.sort(list, function(a, b) return a.label:lower() < b.label:lower() end)
    local ui = U.copy(cfg.ui)
    return {
        version = '1.3.0',
        you = src,
        channels = list,
        defaultChannel = cfg.defaultChannel,
        maxLength = cfg.limits.maxLength,
        typingEnabled = cfg.typing.enabled == true,
        afkEnabled = cfg.afk.enabled == true,
        needsVehicle = needsVehicle,
        ui = ui,
    }
end

local function isBool(v) return v == true or v == false end

function N.sendInit(src)
    E.toClient(src, 'lcore-rpchat:init', N.clientConfig(src))
    RPChat.Commands.pushState(src)
    local needs = RPChat.Position.needsReports(src)
    E.toClient(src, 'lcore-rpchat:needPos', needs, RPChat.Config.position.clientReportMs)
end

-- Registers /name with VI:MP so it also works when typed into the built-in chat or F8.
function N.registerNative(name)
    name = name:lower()
    if nativeRegistered[name] then return end
    nativeRegistered[name] = true
    E.registerCommand(name, function(src, rest)
        PL.command(src, name, rest, {}, '/' .. name .. ' ' .. rest, true)
    end)
end

function N.registerAllNative()
    for name in pairs(Reg.commands()) do N.registerNative(name) end
end

function N.start()
    E.onNet('lcore-rpchat:ready', function(src)
        if not R.take(src, 'control') then return end
        Players.get(src)
        N.sendInit(src)
    end)

    E.onNet('lcore-rpchat:send', function(src, line, opts)
        if type(line) ~= 'string' then return end
        if opts ~= nil and type(opts) ~= 'table' then opts = nil end
        local clean = {}
        if opts then
            if type(opts.channel) == 'string' and #opts.channel <= 32 then clean.channel = opts.channel end
            if opts.replyTo ~= nil then clean.replyTo = U.toInteger(opts.replyTo) end
        end
        PL.submit(src, line, clean)
    end)

    E.onNet('lcore-rpchat:typing', function(src, on)
        if not isBool(on) or not R.take(src, 'typing') then return end
        if on then Pr.activity(src) end
        Pr.setTyping(src, on)
    end)

    E.onNet('lcore-rpchat:prefs', function(src, prefs)
        if type(prefs) ~= 'table' or not R.take(src, 'control') then return end
        local st = Players.get(src)
        if not st then return end
        if isBool(prefs.shareTyping) then
            st.shareTyping = prefs.shareTyping
            if not st.shareTyping then Pr.setTyping(src, false) end
        end
    end)

    E.onNet('lcore-rpchat:vehicle', function(src, inVehicle)
        if not isBool(inVehicle) or not R.take(src, 'control') then return end
        local st = Players.get(src)
        if st then st.inVehicle = inVehicle end
    end)

    E.onNet('lcore-rpchat:pos', function(src, x, y, z)
        if not R.take(src, 'control') then return end
        RPChat.Position.report(src, tonumber(x), tonumber(y), tonumber(z))
    end)

    E.onNet('lcore-rpchat:active', function(src)
        if not R.take(src, 'control') then return end
        Pr.activity(src)
    end)

    -- State exists from the moment a player joins (AFK timing starts here).
    E.on('playerJoining', function(src)
        if src then Players.get(src) end
    end)

    E.on('playerDropped', function(src)
        if not src then return end
        Pr.forget(src)
        Players.remove(src)
        R.forget(src)
        RPChat.Integration.forget(src)
    end)

    -- VI:MP's built-in chat, if a server keeps it on: cancel the global broadcast and route
    -- the line through the pipeline as plain text in the default channel.
    if RPChat.Config.handleBuiltinChat then
        E.on('chatMessage', function(source, author, _, message)
            local src = tonumber(author) or source
            E.cancelEvent()
            if not src or type(message) ~= 'string' or message:sub(1, 1) == '/' then return end
            PL.submit(src, message, {})
        end)
    end

    -- Channels, commands and hooks another resource registered go when it stops.
    E.on('onResourceStop', function(_, resource)
        if resource and resource ~= E.resourceName() then Reg.removeOwner(resource) end
    end)
end
