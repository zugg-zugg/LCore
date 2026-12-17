-- Look and feel of the web UI. Every colour, the font, corner radius and HUD layout
-- are driven from here; the page reads them as CSS variables at start-up.

MyMod.Config.UI = {
    branding = {
        title = 'My Roleplay Server',
        tagline = 'A text-driven roleplay community',
        footer = 'Be respectful. Stay in character.',
    },

    theme = {
        font = "'Inter', 'Segoe UI', system-ui, sans-serif",
        backdrop = 'rgba(7, 8, 11, 0.94)',     -- full-screen layer behind login / character select
        surface = 'rgba(17, 19, 25, 0.96)',    -- cards and panels
        surfaceAlt = 'rgba(27, 30, 38, 0.96)', -- inputs, list rows
        border = 'rgba(255, 255, 255, 0.08)',
        text = '#e7e8ec',
        muted = '#8a8f9b',
        accent = '#7c9cff',
        accentText = '#0b0d12',
        danger = '#ff6b6b',
        success = '#4fd18b',
        warning = '#f2c46b',
        radius = '10px',
        blur = '10px',
        panelWidth = '420px',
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
