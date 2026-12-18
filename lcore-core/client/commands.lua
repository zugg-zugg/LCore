-- Player-facing UI entry points.
--
-- VI:MP sends anything typed in chat as /command to the server, so /inventory, /shop,
-- /uisettings, /hud and /switchchar are server commands (server/modules/ui, shops) that
-- push 'ui:panel' / 'ui:hudToggle' here. Client-registered commands only run from key
-- bindings, which is how the inventory key works.

local Push, UI = LCoreClient.Push, LCoreClient.UI

-- Key-only command: the name differs from the server's /inventory so the two never clash.
RegisterCommand('lcore_inventory_items', function()
    LCoreClient.openPanel('inventory')
end, false)
RegisterKeyMapping('lcore_inventory_items', 'Open inventory', 'keyboard', LCore.Config.UI.keys.inventory)

Push.on('ui:panel', function(data)
    if type(data) ~= 'table' or type(data.panel) ~= 'string' then return end
    LCoreClient.openPanel(data.panel, data.data)
end)

Push.on('ui:hudToggle', function()
    UI.send('hud:toggle', {})
end)
