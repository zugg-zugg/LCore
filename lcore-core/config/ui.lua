-- Look and feel of the web UI. Every colour, the font, corner radius and HUD layout
-- are driven from here; the page reads them as CSS variables at start-up.

LCore.Config.UI = {
    branding = {
        title = 'LCore Roleplay Test',
        -- Image shown in place of the title on the login / character screens, relative to web/.
        -- It must also be listed under `files` in fxmanifest.lua. nil shows the title text.
        logo = 'img/logo.png',
        tagline = 'A text-driven roleplay community',
        -- Login screen only: a small line above the tagline and a short intro under it.
        -- nil hides either one.
        kicker = 'After dark, the city talks',
        intro = 'Neon nights, ocean air and stories written one line at a time. '
            .. 'Log in to pick up where your character left off.',
        footer = 'Be respectful. Stay in character.',
    },

    -- Login screen options.
    login = {
        -- Shows "Remember username" under the password. The name is kept on the player's
        -- own computer (client KVP), never the password.
        rememberUsername = true,
        rememberByDefault = true,   -- the box starts ticked for players with nothing saved
    },

    -- The look comes from lcore-ui's kit (Dashing's glass, light and dark; /theme switches it
    -- on every LCore page). Any token of web/style.css may be overridden here: a key in
    -- camelCase becomes the CSS variable, e.g. accent = '#8FD3FF' sets --accent and
    -- panelWidth = '460px' sets --panel-width. Leave it empty to use the kit as it is.
    theme = {},

    hud = {
        enabled = true,
        position = 'bottom-right', -- top-left | top-right | bottom-left | bottom-right
        showName = true,
        showJob = true,
        showCash = true,
        showBank = true,
    },

    -- Lets each player change UI scale, HUD corner, HUD visibility and accent colour
    -- with /uisettings. Saved on their machine only.
    allowPlayerCustomization = true,

    toastMs = 4500,
}
