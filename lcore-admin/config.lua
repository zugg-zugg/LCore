-- lcore-admin settings (shared with clients: no secrets). Ported from Dashing's
-- dashing_admin config, used with his permission.

LCore.Config.Admin = {
    -- Identifier kinds a ban blocks at connect. The account is blocked at login too.
    banIdentifiers = { 'license', 'license2', 'fivem', 'discord' },
    banMessage = 'Banned: %s (#%d, %s)',
    appealText = '',
    maxReasonLength = 200,
    historyLimit = 8,

    tickets = {
        commands = { 'report', 'helpme' },
        maxOpenPerPlayer = 3,
        bodyMaxChars = 1000,
        responseMaxChars = 1000,
        allowEditWhenClaimed = false,
        cooldownMs = 30000,
        reminderMinutes = 10,
        reminderAgeMinutes = 10,
        listLimit = 20,
        keepClosedDays = 7,
        categories = {
            { name = 'question',     label = 'Question',         minSeverity = 3, maxSeverity = 5 },
            { name = 'playerreport', label = 'Player report',    minSeverity = 1, maxSeverity = 5 },
            { name = 'bugreport',    label = 'Bug report',       minSeverity = 2, maxSeverity = 5 },
            { name = 'adminrequest', label = 'Admin request',    minSeverity = 2, maxSeverity = 5 },
            { name = 'property',     label = 'Property request', minSeverity = 2, maxSeverity = 5 },
        },
    },

    help = { maxTitle = 80, maxCategory = 40, maxContent = 200000, chatLines = 30 },

    panel = {
        command = 'staff',
        key = 'F11',
        refreshMs = 5000,
        logPageSize = 100,
        banPresets = {
            { label = '1 hour', length = '1h' },
            { label = '1 day', length = '1d' },
            { label = '3 days', length = '3d' },
            { label = '1 week', length = '1w' },
            { label = '30 days', length = '30d' },
            { label = 'Permanent', length = 'perm' },
        },
    },

    -- Key names as RegisterKeyMapping takes them; players can rebind.
    noclip = {
        speeds = { 1.0, 3.0, 8.0, 20.0, 50.0, 120.0 },
        defaultSpeed = 3,
        fastMultiplier = 4.0,
        keys = {
            forward = 'W', back = 'S', left = 'A', right = 'D',
            up = 'SPACE', down = 'LCONTROL', fast = 'LSHIFT',
            faster = 'PAGEUP', slower = 'PAGEDOWN',
        },
        wheelControls = { faster = 'INPUT_PREV_WEAPON', slower = 'INPUT_NEXT_WEAPON' },
        block = { 'INPUT_JUMP', 'INPUT_DROP_AMMO', 'INPUT_SPRINT', 'INPUT_PREV_WEAPON', 'INPUT_NEXT_WEAPON', 'INPUT_ATTACK',
            'INPUT_AIM', 'INPUT_COVER', 'INPUT_PICKUP' },
    },

    hints = {
        tp_to_player = 'Go to: teleports you to {name}. Back to last spot on the Self tab returns you.',
        bring_player = 'Bring: teleports {name} to you. Send back returns them afterwards.',
        return_player = 'Send back: returns {name} to where they were before you brought them.',
        spectate = 'Spectate: watch {name} while you are hidden. Press it again to stop.',
        freeze_player = 'Freeze: stops {name} moving until you unfreeze them.',
        revive_player = 'Revive: brings {name} back up where they are.',
        heal_player = 'Heal: restores {name}\'s health.',
        warn = 'Warn: shows {name} a warning on screen and adds it to their record.',
        kick = 'Kick: removes {name} from the server. They can rejoin straight away.',
        ban = 'Ban: removes {name} and blocks their account and every identifier for the length you pick.',
        note = 'Note: a staff-only note on {name}\'s record. They never see it.',
        noclip = 'Fly freely. W A S D to move, Space and Ctrl for up and down, Page Up/Down or the mouse wheel for speed, Shift to go faster.',
        invisible = 'Hides you from other players.',
        godmode = 'You can\'t be hurt.',
        selfheal = 'Restores your health.',
        selfrevive = 'Revives you where you are.',
        tp_waypoint = 'Teleports you to your map waypoint.',
        tp_coords = 'Teleports you to the coordinates you typed.',
        return_self = 'Back to last spot: returns you to where you were before your last teleport.',
        copy_coords = 'Copies your position as vector4(x, y, z, heading).',
        ticket_claim = 'Takes the ticket so you can reply and close it. The player is told.',
        ticket_unclaim = 'Puts the ticket back in the queue for someone else.',
        ticket_reply = 'Saves your reply. The player gets a Tip.',
        ticket_close = 'Closes the ticket. Any text in the reply box is sent to the player.',
        ticket_go = 'Teleports you to the player who sent the ticket.',
        ticket_player = 'Opens this player\'s page on the Players tab.',
        identity_save = 'Saves only the fields you changed. They are checked with the creator\'s own rules, and {name} gets a Tip.',
        inv_give = 'Gives {name} an item. Checks it fits in their pockets first.',
        inv_items = 'Removes every item except weapons, ammo and cash. Bags go with their contents.',
        inv_weapons = 'Removes every weapon and all ammo, including inside bags.',
        inv_cash = 'Removes all of {name}\'s cash, including inside bags.',
    },
}
