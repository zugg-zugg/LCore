-- UI commands. VI:MP sends typed /commands to the server, so these are server commands
-- that tell the player's client which panel to open (client-registered commands only run
-- from key bindings, not from the chat box).

MyMod.Modules.register({
    name = 'ui',
    dependsOn = { 'characters' },
    onStart = function()
        local Commands, RPC = MyMod.Commands, MyMod.RPC

        Commands.player('inventory', { help = 'Open your inventory (or press I)' }, function(src)
            RPC.push(src, 'ui:panel', { panel = 'inventory' })
        end)

        Commands.player('uisettings', { help = 'Change the look of the interface' }, function(src)
            RPC.push(src, 'ui:panel', { panel = 'settings' })
        end)

        Commands.player('hud', { help = 'Show or hide the HUD' }, function(src)
            RPC.push(src, 'ui:hudToggle', {})
        end)

        Commands.player('switchchar', { help = 'Save and go back to character select' }, function(src, session)
            MyMod.Characters.unload(src, session, 'switch')
            RPC.push(src, 'session:stage', { stage = 'select' })
        end)
    end,
})
