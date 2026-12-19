-- Character appearance, client side: puts a character's look on at spawn and runs the
-- creator (lcore-core's page shows the menu, this file dresses the ped and moves the camera).
-- The server decides what may be saved (server/module.lua).

local P, RPC, Push, UI = LCoreClient.Platform, LCoreClient.RPC, LCoreClient.Push, LCoreClient.UI
local Outfit, Camera, Body = LCoreClient.Outfit, LCoreClient.Camera, LCoreClient.Body

local Appearance = {}
LCoreClient.Appearance = Appearance

-- What the current person wears before any choice: choices replace slots in this list.
local base = { model = nil, items = {} }
local editor = { open = false, pending = nil, working = false, turnPed = false, heading = 0.0, body = {}, height = nil, weight = nil }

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

-- Become `model` (nil: stay who we are). With `saved` the person wears that base outfit (the
-- face, skin and clothes rolled when the look was made); without, the game rolls a new one and
-- it is read back. Runs in a thread; takes a few seconds.
local function becomeFresh(model, saved)
    model = model or Outfit.currentModel()
    if not model then return false end
    if not P.setModel(model) then return false end
    if editor.open then P.freeze(true) end -- a new model is a new ped
    base.model = Outfit.currentModel()
    if saved and #saved > 0 then
        base.items = Outfit.fromSaved(saved)
    else
        base.items = Outfit.read(2500, 8)
    end
    return #base.items > 0
end

-- The game only rolls a new look when the model changes, so step through another person.
local function reroll(model, other)
    if other and other ~= model then P.setModel(other) end
    return becomeFresh(model)
end

local function previewBody()
    if Body then Body.preview(editor.body, editor.height, editor.weight) end
end

-- Dresses the current person in `choices` and returns the slots whose item did not go on
-- (it does not fit this body).
local function dress(choices)
    Outfit.dress(Outfit.compose(base.items, choices))
    if editor.open then previewBody() end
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
    if appearance.base then
        if becomeFresh(model, appearance.base) then dress(choices) end
        return
    end
    if becomeFresh(model) then
        if next(choices) then dress(choices) end
        if not appearance.creator and #base.items > 0 then
            RPC.call('appearance:pinBase', { base = json.encode(Outfit.toSaved(base.items)) })
        end
    end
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
            if req.reroll then
                fine = reroll(wanted, req.other)
            elseif wanted ~= base.model or #base.items == 0 then
                fine = becomeFresh(wanted)
            end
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
                bodyNames = Body and Body.controls() or nil,
            })
        end
        editor.working = false
    end)
end

local function close()
    editor.open = false
    if Body then Body.clearPreview() end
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
            local bodyOpts = res.data.body or {}
            editor.body = type(current.body) == 'table' and current.body or {}
            editor.height, editor.weight = tonumber(bodyOpts.height), tonumber(bodyOpts.weight)
            -- Start from the person's own outfit (the saved one if there is one), then the choices.
            becomeFresh(current.model, current.base)
            local misfit = dress(decode(current.choices))
            -- Without a scripted camera, dragging turns the character instead (the game camera stays put).
            editor.turnPed = not Camera.on('full')
            editor.heading = P.heading() or 0.0
            UI.send('creator:status', { busy = false, model = base.model, misfit = misfit, camera = not editor.turnPed,
                bodyNames = Body and Body.controls() or nil })
        end)
    end)
end

local function onCreator(data, cb)
    if not editor.open or type(data) ~= 'table' then return cb({ ok = false }) end
    local a = data.action
    if a == 'preview' then
        editor.pending = { model = data.model, choices = data.choices }
        work()
    elseif a == 'reroll' then
        editor.pending = { model = data.model, choices = data.choices, reroll = true, other = data.other }
        work()
    elseif a == 'body' then
        editor.body = type(data.body) == 'table' and data.body or {}
        previewBody()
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
        local body = type(data.body) == 'table' and data.body or {}
        RPC.call('appearance:save', {
            model = data.model,
            choices = json.encode(choices),
            base = (data.model == nil or base.model == data.model) and #base.items > 0 and json.encode(Outfit.toSaved(base.items)) or nil,
            body = json.encode(body),
        }, function(res)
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
