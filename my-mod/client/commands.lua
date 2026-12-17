-- Player-facing UI entry points.
--
-- VI:MP sends anything typed in chat as /command to the server, so /inventory, /shop,
-- /uisettings, /hud and /switchchar are server commands (server/modules/ui, shops) that
-- push 'ui:panel' / 'ui:hudToggle' here. Client-registered commands only run from key
-- bindings, which is how the inventory key works.

local Push, UI = MyModClient.Push, MyModClient.UI

-- Key-only command: the name differs from the server's /inventory so the two never clash.
RegisterCommand('mymod_inventory', function()
    MyModClient.openPanel('inventory')
end, false)
RegisterKeyMapping('mymod_inventory', 'Open inventory', 'keyboard', MyMod.Config.UI.keys.inventory)

Push.on('ui:panel', function(data)
    if type(data) ~= 'table' or type(data.panel) ~= 'string' then return end
    MyModClient.openPanel(data.panel, data.data)
end)

Push.on('ui:hudToggle', function()
    UI.send('hud:toggle', {})
end)
