-- UI commands. VI:MP sends typed /commands to the server, so these are server commands
-- that tell the player's client which panel to open (client-registered commands only run
-- from key bindings, not from the chat box).

LCore.Modules.register({
    name = 'ui',
    dependsOn = { 'characters' },
    onStart = function()
        local Commands, RPC = LCore.Commands, LCore.RPC

        Commands.player('uisettings', { help = 'Change the look of the interface' }, function(src)
            RPC.push(src, 'ui:panel', { panel = 'settings' })
        end)

        Commands.player('hud', { help = 'Show or hide the HUD' }, function(src)
            RPC.push(src, 'ui:hudToggle', {})
        end)

        -- One light/dark switch for every LCore page (from Dashing's dashing_utils /theme).
        -- lcore-ui keeps the choice on the player's machine.
        Commands.register('theme', {
            console = false,
            help = 'Switch every screen between light and dark',
            args = { { name = 'mode', type = 'choice', optional = true, choices = { 'light', 'dark' } } },
        }, function(src, args)
            TriggerClientEvent('lcore-ui:theme', src, args.mode or 'toggle')
        end)

        Commands.player('switchchar', { help = 'Save and go back to character select' }, function(src, session)
            LCore.Characters.unload(src, session, 'switch')
            RPC.push(src, 'session:stage', { stage = 'select' })
        end)
    end,
})
