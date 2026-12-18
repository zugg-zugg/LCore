-- Character appearance, client side: puts a character's look on at spawn and runs the
-- creator (lcore-core's page shows the menu, this file dresses the ped and moves the camera).
-- The server decides what may be saved (server/module.lua).

local P, RPC, Push, UI = LCoreClient.Platform, LCoreClient.RPC, LCoreClient.Push, LCoreClient.UI
local Outfit, Camera = LCoreClient.Outfit, LCoreClient.Camera

local Appearance = {}
LCoreClient.Appearance = Appearance

-- What the current person wears before any choice: choices replace slots in this list.
local base = { model = nil, items = {} }
local editor = { open = false, pending = nil, working = false, turnPed = false, heading = 0.0 }

-- { ["864B03AE"] = hash } -> { [slot] = hash }
local function decode(choices)
    local out = {}
    for k, v in pairs(choices or {}) do
        local slot = type(k) == 'string' and tonumber(k, 16)
        local hash = math.tointeger(tonumber(v))
        if slot and hash then out[slot] = hash end
    end
    return out
end

-- Become `model` (nil: stay who we are) fresh, so the outfit read is the person's own.
-- Runs in a thread; takes a few seconds.
local function becomeFresh(model)
    model = model or Outfit.currentModel()
    if not model then return false end
    if not P.setModel(model) then return false end
    if editor.open then P.freeze(true) end -- a new model is a new ped
    base.model = Outfit.currentModel()
    base.items = Outfit.read(2500, 8)
    return #base.items > 0
end

-- Dresses the current person in `choices` and returns the slots whose item did not go on
-- (it does not fit this body).
local function dress(choices)
    Outfit.dress(Outfit.compose(base.items, choices))
    local after = Outfit.read(2000)
    local misfit = {}
    for slot, hash in pairs(choices) do
        if hash ~= 0 and not Outfit.wears(after, hash) then misfit[#misfit + 1] = ('%08X'):format(slot) end
    end
    return misfit
end

-- Runs while lcore-core spawns a character (in a thread, before it is shown).
function Appearance.applySpawn(model, appearance)
    if not appearance then
        if model then P.setModel(model) end
        return
    end
    local choices = decode(appearance.choices)
    if becomeFresh(model) and next(choices) then dress(choices) end
end

-- Creator ------------------------------------------------------------------------

-- Applies the newest preview the page asked for; requests made meanwhile are merged.
local function work()
    if editor.working then return end
    editor.working = true
    CreateThread(function()
        while editor.pending do
            local req = editor.pending
            editor.pending = nil
            UI.send('creator:status', { busy = true })
            local wanted = req.model or base.model
            local fine = true
            if wanted ~= base.model or #base.items == 0 then fine = becomeFresh(wanted) end
            local misfit = {}
            if fine then
                misfit = dress(decode(req.choices))
                Camera.refresh()
            end
            UI.send('creator:status', {
                busy = editor.pending ~= nil,
                model = base.model,
                failed = not fine,
                misfit = misfit,
            })
        end
        editor.working = false
    end)
end

local function close()
    editor.open = false
    Camera.off()
    P.freeze(false)
    UI.send('creator:close', {})
    UI.focus(false)
end

function Appearance.open()
    if editor.open then return end
    editor.open = true
    RPC.call('appearance:open', {}, function(res)
        if not res.ok then
            editor.open = false
            UI.send('toast', { message = res.message or 'The creator is not available.', kind = 'error' })
            return
        end
        CreateThread(function()
            P.freeze(true)
            UI.focus(true)
            UI.send('creator:open', res.data)
            local current = res.data.current or {}
            -- Start from the person's own outfit, then put the saved choices on.
            becomeFresh(current.model)
            local misfit = dress(decode(current.choices))
            -- Without a scripted camera, dragging turns the character instead (the game camera stays put).
            editor.turnPed = not Camera.on('full')
            editor.heading = P.heading() or 0.0
            UI.send('creator:status', { busy = false, model = base.model, misfit = misfit, camera = not editor.turnPed })
        end)
    end)
end

local function onCreator(data, cb)
    if not editor.open or type(data) ~= 'table' then return cb({ ok = false }) end
    local a = data.action
    if a == 'preview' then
        editor.pending = { model = data.model, choices = data.choices }
        work()
    elseif a == 'camera' then
        Camera.on(data.preset)
    elseif a == 'orbit' then
        local angle = tonumber(data.angle) or 0.0
        if editor.turnPed then
            local ped = P.ped()
            if ped then P.call('SetEntityHeading', ped, (editor.heading - angle) % 360.0) end
        else
            Camera.orbit(angle)
        end
    elseif a == 'zoom' then
        Camera.zoom(tonumber(data.value) or 1.0)
    elseif a == 'resetView' then
        if editor.turnPed then
            local ped = P.ped()
            if ped then P.call('SetEntityHeading', ped, editor.heading) end
        else
            Camera.reset()
        end
    elseif a == 'finish' then
        local choices = type(data.choices) == 'table' and data.choices or {}
        RPC.call('appearance:save', { model = data.model, choices = json.encode(choices) }, function(res)
            if res.ok then
                close()
                UI.send('toast', { message = 'Appearance saved.', kind = 'success' })
            end
            cb(res)
        end)
        return
    end
    cb({ ok = true })
end

Push.on('appearance:open', function()
    Appearance.open()
end)

-- lcore-core's spawn handshake (see its client/main.lua): dress, then say so.
AddEventHandler('lcore:spawn:dress', function(token, data)
    CreateThread(function()
        local ok, e = pcall(Appearance.applySpawn, data.model, data.appearance)
        if not ok then P.log('dressing failed: ' .. tostring(e)) end
        TriggerEvent('lcore:spawn:dressed', token)
    end)
end)

AddEventHandler('lcore:character:entered', function(data)
    if data and data.appearance and data.appearance.creator then Appearance.open() end
end)

-- Registered with lcore-core now and again whenever it restarts (it forgets them).
local function attach()
    exports['lcore-core']:claimSpawnDressing()
    UI.onNui('creator', onCreator)
end

attach()
AddEventHandler('onClientResourceStart', function(res)
    if res == 'lcore-core' then attach() end
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and editor.open then
        Camera.off()
        P.freeze(false)
    end
end)
