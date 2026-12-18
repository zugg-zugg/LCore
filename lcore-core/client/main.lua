-- Client flow: login -> character select/create -> spawn -> play.
-- The client only displays and requests; every decision is made by the server.

local P, RPC, Push, UI = LCoreClient.Platform, LCoreClient.RPC, LCoreClient.Push, LCoreClient.UI

local state = {
    stage = 'boot',     -- boot | auth | select | playing
    panel = nil,        -- open side panel while playing (inventory, shop, settings)
    character = nil,
    allowRegistration = true,
}
LCoreClient.state = state

-- Player UI preferences (scale, HUD corner, accent) stored on this machine.
local SETTINGS_KEY = 'lcore:core:ui-settings'
local settings = {}

local function loadSettings()
    local raw = P.kvpGet(SETTINGS_KEY)
    if raw then
        local ok, decoded = pcall(json.decode, raw)
        if ok and type(decoded) == 'table' then settings = decoded end
    end
end

function LCoreClient.saveSettings(data)
    if not LCore.Config.UI.allowPlayerCustomization or type(data) ~= 'table' then return end
    local clean = {}
    local scale = tonumber(data.scale)
    if scale then clean.scale = math.max(0.75, math.min(1.5, scale)) end
    if data.hudPosition == 'top-left' or data.hudPosition == 'top-right'
        or data.hudPosition == 'bottom-left' or data.hudPosition == 'bottom-right' then
        clean.hudPosition = data.hudPosition
    end
    if type(data.hudVisible) == 'boolean' then clean.hudVisible = data.hudVisible end
    if type(data.accent) == 'string' and data.accent:match('^#%x%x%x%x%x%x$') then clean.accent = data.accent end
    settings = clean
    P.kvpSet(SETTINGS_KEY, json.encode(settings))
end

-- "Remember username" on the login screen: only the name, on this machine.
local USERNAME_KEY = 'lcore:core:last-username'

local function rememberedUsername()
    local login = LCore.Config.UI.login
    if not (login and login.rememberUsername) then return nil end
    local name = P.kvpGet(USERNAME_KEY)
    if type(name) == 'string' and name ~= '' then return name end
    return nil
end

function LCoreClient.rememberUsername(data)
    local login = LCore.Config.UI.login
    if not (login and login.rememberUsername) or type(data) ~= 'table' then return end
    local name = data.remember == true and type(data.username) == 'string' and data.username or ''
    local v = LCore.Config.Core.validation
    local max = v and v.username and v.username.max or 20
    if #name > max or name:find('[%c]') then return end
    P.kvpSet(USERNAME_KEY, name)  -- '' forgets it
end

-- Players in auth/select are frozen, hidden and invulnerable (and isolated server-side).
local function isolate(on)
    P.freeze(on)
    P.visible(not on)
    P.invincible(on)
end

local function initUi()
    local core = LCore.Config.Core
    local items = {}
    for id, def in pairs(LCore.Config.Items) do items[id] = { label = def.label } end
    UI.send('init', {
        ui = LCore.Config.UI,
        serverName = core.serverName,
        validation = core.validation,
        sexes = core.characters.sexes,
        currency = core.economy.currency,
        items = items,
        settings = settings,
        rememberedUsername = rememberedUsername(),
    })
end

local function showAuth(message)
    state.stage = 'auth'
    state.panel = nil
    isolate(true)
    UI.focus(true)
    UI.send('auth:show', { message = message, allowRegistration = state.allowRegistration })
end

local function showSelect()
    state.stage = 'select'
    state.panel = nil
    isolate(true)
    UI.focus(true)
    UI.send('hud:visible', { visible = false })
    RPC.call('characters:list', nil, function(res)
        if res.ok then
            UI.send('characters:show', res.data)
        else
            UI.send('toast', { message = res.message or 'Could not load characters.', kind = 'error' })
        end
    end)
end

local function startPositionReports()
    CreateThread(function()
        while state.stage == 'playing' do
            local x, y, z = P.coords()
            if x then RPC.call('characters:position', { x = x, y = y, z = z, heading = P.heading() or 0.0 }) end
            Wait(15000)
        end
    end)
end

local function enterWorld(character)
    state.stage = 'playing'
    state.character = character
    UI.send('characters:hide', {})
    UI.focus(false)
    UI.send('hud:visible', { visible = true })
    startPositionReports()
end

local function handleStage(data)
    if type(data) ~= 'table' then return end
    if data.allowRegistration ~= nil then state.allowRegistration = data.allowRegistration end
    if data.stage == 'auth' then
        showAuth()
    elseif data.stage == 'select' then
        showSelect()
    elseif data.stage == 'playing' and data.character then
        isolate(false)
        enterWorld(data.character)
    end
end

local function requestSession(attempt)
    RPC.call('session:ready', {}, function(res)
        if res.ok then return handleStage(res.data) end
        -- Server still booting or busy: retry with a short back-off.
        SetTimeout(math.min(10000, 1500 * (attempt + 1)), function() requestSession(attempt + 1) end)
    end)
end

Push.on('session:stage', function(data)
    handleStage(data)
end)

Push.on('character:spawn', function(data)
    CreateThread(function()
        UI.send('characters:spawning', {})
        if LCoreClient.Appearance then
            LCoreClient.Appearance.applySpawn(data.model, data.appearance)
        elseif data.model then
            P.setModel(data.model)
        end
        P.teleport(data.position)
        Wait(250)
        isolate(false)
        enterWorld(data.character)
        if data.appearance and data.appearance.creator and LCoreClient.Appearance then
            LCoreClient.Appearance.open()
        end
    end)
end)

Push.on('ui:notify', function(data)
    UI.send('toast', data)
end)

Push.on('hud:update', function(data)
    UI.send('hud:update', data)
end)

Push.on('inventory:changed', function(data)
    if state.panel == 'inventory' then UI.send('inventory:refresh', data) end
end)

-- Side panels while playing ----------------------------------------------

function LCoreClient.openPanel(name, data)
    if state.stage ~= 'playing' then return end
    state.panel = name
    UI.focus(true)
    UI.send('panel:open', { panel = name, data = data })
end

function LCoreClient.onPanelClosed()
    if state.stage == 'playing' then
        state.panel = nil
        UI.focus(false)
    end
end

function LCoreClient.onUiReady()
    -- The page reloaded (e.g. dev tools refresh): send config again and restore the view.
    initUi()
    if state.stage ~= 'boot' then requestSession(0) end
end

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        UI.focus(false)
        isolate(false)
    end
end)

-- Boot ------------------------------------------------------------------

CreateThread(function()
    loadSettings()
    initUi() -- SendNUIMessage is queued until the page has loaded
    P.disableVoice()
    local deadline = GetGameTimer() + 30000
    while not P.sessionStarted() and GetGameTimer() < deadline do Wait(250) end
    isolate(true)
    requestSession(0)
end)
