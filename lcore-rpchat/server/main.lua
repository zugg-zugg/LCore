-- Boot: load data from config, open the log, wire the network, start the timers.

local E = RPChat.Engine
local started = false

function RPChat.boot()
    if started then return end
    started = true
    local cfg = RPChat.Config

    local channels = RPChat.Registry.loadConfig()
    if not RPChat.Registry.channel(cfg.defaultChannel) then
        E.log('error', 'defaultChannel "%s" is not an enabled channel; plain text will be refused', tostring(cfg.defaultChannel))
    end
    local commands = RPChat.Commands.loadConfig()

    local logOk = RPChat.LogStore.init()
    if logOk then
        local mutes = RPChat.LogStore.loadMutes()
        local okPrune, pruned = pcall(RPChat.LogStore.prune)
        if not okPrune then E.log('error', 'log prune failed: %s', tostring(pruned)) end
        if mutes > 0 then E.log('info', '%d active mute(s) loaded', mutes) end
    end

    RPChat.Net.start()
    RPChat.Net.registerAllNative()
    RPChat.API.exportAll()

    local P, A = cfg.position, cfg.afk
    E.every(P.gridRefreshMs or 1000, 'grid', RPChat.Spatial.rebuild)
    E.every(1000, 'typing', RPChat.Presence.expireTyping)
    E.every((A.checkIntervalSec or 5) * 1000, 'afk', RPChat.Presence.checkAfk)
    E.every(2000, 'scenes', RPChat.Presence.revealScenes)
    E.every(cfg.logging.flushMs or 2000, 'log flush', RPChat.LogStore.flush)
    E.every(3600 * 1000, 'log prune', RPChat.LogStore.prune)

    -- After a restart, players already connected get the config again (their client also
    -- asks with lcore-rpchat:ready when the resource starts on their side).
    for _, src in ipairs(E.players()) do
        RPChat.Players.get(src)
        RPChat.Net.sendInit(src)
    end

    local fw = RPChat.Integration.framework()
    E.log('info', 'started: %d channels, %d commands, log %s, framework %s', channels, commands,
        logOk and 'on' or 'off', fw and cfg.framework.resource or 'none (standalone)')
end

E.on('onResourceStop', function(_, resource)
    if resource == E.resourceName() then RPChat.LogStore.flush() end
end)

E.thread(RPChat.boot)
