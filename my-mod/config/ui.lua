-- Look and feel of the web UI. Every colour, the font, corner radius and HUD layout
-- are driven from here; the page reads them as CSS variables at start-up.

MyMod.Config.UI = {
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

    -- Graphite theme (see "ui references/" and the design canvas). The four brand colours at
    -- the end are the nightlife accents: used only on the full-screen login / character /
    -- loading screens, never on in-game overlays.
    theme = {
        font = "'Inter', 'Segoe UI', system-ui, sans-serif",
        backdrop = 'rgba(11, 12, 18, 0.94)',   -- full-screen layer behind login / character select
        surface = 'rgba(23, 26, 32, 0.86)',    -- cards and panels
        surfaceAlt = 'rgba(34, 39, 49, 0.92)', -- inputs, list rows
        border = 'rgba(53, 60, 72, 0.9)',
        text = '#e8eaf0',
        muted = '#929aa8',
        accent = '#8baedc',
        accentText = '#101216',
        danger = '#c98282',
        success = '#8dab9c',
        warning = '#c6a477',
        radius = '10px',
        blur = '10px',
        panelWidth = '420px',
        brandTeal = '#6fe3d6',
        brandPink = '#e86aa6',
        brandSunset = '#f4a06b',
        brandDusk = '#6b4bb8',
    },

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

    keys = {
        inventory = 'I',
    },
}
