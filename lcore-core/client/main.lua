-- Client flow: login -> character select/create -> spawn -> play.
-- The client only displays and requests; every decision is made by the server.

local P, RPC, Push, UI = LCoreClient.Platform, LCoreClient.RPC, LCoreClient.Push, LCoreClient.UI

local state = {
    stage = 'boot',     -- boot | auth | select | playing
    panel = nil,        -- open side panel while playing (shop, settings)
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
    UI.send('init', {
        ui = LCore.Config.UI,
        serverName = core.serverName,
        validation = core.validation,
        sexes = core.characters.sexes,
        characters = core.characters,
        currency = core.economy.currency,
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

local reportGen = 0
local function startPositionReports()
    reportGen = reportGen + 1
    local my = reportGen
    CreateThread(function()
        while state.stage == 'playing' and reportGen == my do
            local x, y, z = P.coords()
            if x then
                local life = LCoreClient.Life
                RPC.call('characters:position', { x = x, y = y, z = z, heading = P.heading() or 0.0,
                    health = life and life.health() or nil })
            end
            Wait(15000)
        end
    end)
end

local function enterWorld(character, seq)
    state.stage = 'playing'
    state.character = character
    UI.send('characters:hide', { seq = seq })
    UI.focus(false)
    UI.send('hud:visible', { visible = true })
    startPositionReports()
end

local function handleStage(data)
    if type(data) ~= 'table' then return end
    if data.allowRegistration ~= nil then state.allowRegistration = data.allowRegistration end
    if data.stage == 'auth' or data.stage == 'select' then
        if LCoreClient.Life then LCoreClient.Life.stop() end
    end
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

-- Spawn dressing. A resource that dresses characters (lcore-appearance) claims it with the
-- claimSpawnDressing export; at spawn it gets the local event 'lcore:spawn:dress' (token,
-- data) and answers 'lcore:spawn:dressed' (token) when done. Exports cannot wait, so the
-- handshake is two events. Without a dresser (or after 20 s) only the model is set.
local dresser = nil
local dressedToken = nil
local nextToken = 0

AddEventHandler('lcore:spawn:dressed', function(token)
    if token == nextToken then dressedToken = token end
end)

local function dress(data)
    if not dresser then
        if data.model then P.setModel(data.model) end
        return
    end
    nextToken = nextToken + 1
    local token = nextToken
    TriggerEvent('lcore:spawn:dress', token, data)
    local deadline = GetGameTimer() + 20000
    while dressedToken ~= token and dresser and GetGameTimer() < deadline do Wait(50) end
end

local spawnSeq = 0

Push.on('character:spawn', function(data)
    spawnSeq = spawnSeq + 1
    local my, began, entered = spawnSeq, GetGameTimer(), false
    local function step(text) P.trace(('spawn: %s (%d ms)'):format(text, GetGameTimer() - began)) end
    local function enter(why)
        if spawnSeq ~= my or entered then return end
        entered = true
        P.screenIn()
        isolate(false)
        enterWorld(data.character, my)
        step('in the world' .. (why and (', ' .. why) or ''))
        -- Sent again in case a late message put the loading screen back.
        SetTimeout(1500, function() if spawnSeq == my and state.stage == 'playing' then UI.send('characters:hide', { seq = my }) end end)
        if LCoreClient.Life then pcall(LCoreClient.Life.start, data) end
        -- Resources react once the character is in the world (the creator opens here).
        TriggerEvent('lcore:character:entered', data)
    end
    -- Watchdog: whatever hangs, the player is in the world after 30 s.
    SetTimeout(30000, function() enter('after the 30 s limit') end)
    CreateThread(function()
        UI.send('characters:spawning', { seq = my })
        step('dressing')
        local okDress, e1 = pcall(dress, data)
        step(okDress and 'dressed' or ('dressing failed: ' .. tostring(e1)))
        local okMove, e2 = pcall(P.teleport, data.position)
        step(okMove and ('moved, arrived ' .. tostring(e2)) or ('teleport failed: ' .. tostring(e2)))
        Wait(250)
        enter()
    end)
end)

Push.on('ui:notify', function(data)
    UI.send('toast', data)
end)

Push.on('hud:update', function(data)
    UI.send('hud:update', data)
end)

-- /changechar: the server saves and sends session:stage select next.
Push.on('character:switching', function()
    if LCoreClient.Life then LCoreClient.Life.stop() end
    UI.send('hud:visible', { visible = false })
end)

-- Staff changed this character's identity.
Push.on('character:updated', function(data)
    if type(data) == 'table' and data.character then state.character = data.character end
end)

-- Staff approved or denied a character while the select screen is open.
Push.on('characters:refresh', function(data)
    if state.stage == 'select' then UI.send('characters:refresh', data) end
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

-- Exports for the other lcore-* client scripts. Panels and the creator are drawn by this
-- resource's page until each module has its own.
local nuiHandlers = {}

exports('openPanel', function(name, data) LCoreClient.openPanel(name, data) end)
exports('uiSend', function(kind, payload) UI.send(kind, payload) end)
exports('uiFocus', function(on) UI.focus(on) end)
exports('claimSpawnDressing', function() dresser = GetInvokingResource() end)

-- A page callback handled by another resource: fn(data, cb), and cb must be called once.
exports('onNui', function(name, fn)
    if type(name) ~= 'string' or type(fn) ~= 'function' and type(fn) ~= 'table' then return false end
    if not nuiHandlers[name] then
        RegisterNUICallback(name, function(data, cb)
            local h = nuiHandlers[name]
            if not h or not h.fn then return cb({ ok = false, error = 'unavailable' }) end
            local ok, e = pcall(h.fn, data, cb)
            if not ok then
                P.log(('page callback %s failed: %s'):format(name, tostring(e)))
                cb({ ok = false, error = 'internal_error' })
            end
        end)
    end
    nuiHandlers[name] = { fn = fn, owner = GetInvokingResource() }
    return true
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        UI.focus(false)
        isolate(false)
        return
    end
    -- That resource's function references stop working with it.
    for _, h in pairs(nuiHandlers) do
        if h.owner == resource then h.fn = nil end
    end
    if dresser == resource then dresser = nil end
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

-- F8: `lcore_ui_reset` clears the login/loading screen and gives the mouse back to the game.
RegisterCommand('lcore_ui_reset', function()
    if state.stage ~= 'playing' then return P.trace('ui reset: not playing yet (stage ' .. tostring(state.stage) .. ')') end
    UI.send('characters:hide', { seq = spawnSeq })
    UI.focus(false)
    P.screenIn()
    P.trace('ui reset: loading screen cleared')
end, false)
