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
        scroll = { up = 'INPUT_CURSOR_SCROLL_UP', down = 'INPUT_CURSOR_SCROLL_DOWN' },
        -- Controls blocked while the menu shows, so E and the wheel don't also do their game action.
        block = { 'INPUT_CONTEXT', 'INPUT_WEAPON_WHEEL_NEXT', 'INPUT_WEAPON_WHEEL_PREV',
            'INPUT_SELECT_NEXT_WEAPON', 'INPUT_SELECT_PREV_WEAPON' },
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

    -- Timed actions: the key that stops one (also /cancel).
    actions = { cancelKey = 'X' },

    -- /coords: when the clipboard is blocked, open a box to copy from by hand.
    copy = { focusFallback = true },
}
