-- lcore-ui settings: the HUD (interaction menu, notifications, progress bar) and the theme.
-- Based on Dashing's dashing_utils config, used with his permission. Client only.

LCoreUI = LCoreUI or {}

LCoreUI.Config = {
    -- 'dark' or 'light' for players who never chose (/theme switches and remembers).
    theme = { default = 'dark' },

    -- Interaction points (exports addPoint / updatePoint / removePoint).
    interact = {
        enabled = true,
        keys = { select = 'E', up = 'UP', down = 'DOWN' },
        -- The mouse wheel reaches GTA VI as these (found with /keyprobe). Read before they are blocked.
        scroll = { up = 'INPUT_PREV_WEAPON', down = 'INPUT_NEXT_WEAPON' },
        -- Controls blocked while the menu shows, so E, the wheel and the arrows don't also do their
        -- game action (Up opens the phone, Down drops the weapon).
        block = { 'INPUT_CONTEXT', 'INPUT_TALK', 'INPUT_DETONATE', 'INPUT_QUICK_USE_ITEM', 'INPUT_PHONE',
            'INPUT_WEAPON_SPECIAL', 'INPUT_DROP_WEAPON', 'INPUT_PREV_WEAPON', 'INPUT_NEXT_WEAPON' },
        radius = 1.5,          -- metres to use a point
        showDistance = 6.0,    -- metres to show its dot
        scanMs = 250,
        cooldownMs = 400,
        wrap = true,
        inVehicle = false,
        dots = true,
        followPoint = true,    -- the menu sits next to the point; else at anchor
        anchor = { x = 0.58, y = 0.5 },
        offset = { x = 0.012, y = 0.0 },
    },

    -- Positions are fractions of the screen; durations in ms.
    notify = {
        feed = { duration = 7000, max = 4, left = 0.017, top = 0.5 },
        tip = { duration = 3500, max = 5, right = 0.017, bottom = 0.15 },
        objective = { bottom = 0.08 },
        big = { duration = 5000 },
        banner = { duration = 4500, top = 0.08 },
        progress = { bottom = 0.14 },
    },

    -- Timed actions: the keys that stop one (also /cancel). X is jump in GTA VI, so Backspace and
    -- Esc. While an action runs (and blockAfterMs after) Esc doesn't open the pause menu and the
    -- blockWhileBusy controls are off (Backspace is also reload and a light melee kick).
    actions = {
        cancelKeys = { 'BACK', 'ESCAPE' },
        blockPause = true,
        blockWhileBusy = { 'INPUT_RELOAD', 'INPUT_MELEE_ATTACK_LIGHT' },
        blockAfterMs = 600,
    },

    -- /coords: when the clipboard is blocked, open a box to copy from by hand.
    copy = { focusFallback = true },
}
