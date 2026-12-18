-- Inventory key. The panel itself is drawn by lcore-core's page (until lcore-inventory has
-- its own); VI:MP runs client commands only from key bindings, so /inventory is a server command.

RegisterCommand('lcore_inventory_items', function()
    exports['lcore-core']:openPanel('inventory')
end, false)

RegisterKeyMapping('lcore_inventory_items', 'Open inventory', 'keyboard', LCore.Config.Inventory.key or 'I')
