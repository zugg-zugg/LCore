-- Player-facing UI entry points.
--
-- VI:MP sends anything typed in chat as /command to the server, so /uisettings, /hud,
-- /switchchar (server/modules/ui), /inventory and /shop (lcore-inventory, lcore-shops) are
-- server commands that push 'ui:panel' / 'ui:hudToggle' here. Client-registered commands
-- only run from key bindings (lcore-inventory's key calls the openPanel export).

local Push, UI = LCoreClient.Push, LCoreClient.UI

Push.on('ui:panel', function(data)
    if type(data) ~= 'table' or type(data.panel) ~= 'string' then return end
    LCoreClient.openPanel(data.panel, data.data)
end)

Push.on('ui:hudToggle', function()
    UI.send('hud:toggle', {})
end)
