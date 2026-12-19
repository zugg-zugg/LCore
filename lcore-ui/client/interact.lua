-- Interaction points: walk up to one and a menu of options shows; E (or the scroll wheel and
-- arrow keys) picks one. Based on Dashing's dashing_utils (client/interact.lua), used with
-- his permission.
--
--   local id = exports['lcore-ui']:addPoint({
--       id = 'bank_counter',            -- optional; generated if absent
--       label = 'Bank',                 -- group heading in the menu
--       coords = vector3(x, y, z),      -- or { x, y, z }
--       radius = 1.5, distance = 6.0,   -- use range and dot range (config defaults)
--       canInteract = function(id) return true end,
--       options = {
--           { label = 'Open account', serverEvent = 'bank:open', args = 'counter' },
--           { label = 'Rob', event = 'bank:rob', canInteract = function(id, args) return true end },
--           { label = 'Help', command = 'help bank' },
--           { label = 'Local', onSelect = function(data) end },   -- data = { id, coords, args }
--       },
--   })
--   exports['lcore-ui']:updatePoint(id, patch) / removePoint(id) / setPointEnabled(id, on) / hasPoint(id)
--
-- Points belong to the resource that added them and go away when it stops. serverEvent
-- handlers get { id, args } and must check everything themselves: the client is not trusted.

local cfg = LCoreUI.Config.interact
local Game = LCoreUI.Game
local resourceName = GetCurrentResourceName()

local points = {}
local nextId = 0

local entries = {}
local selectedKey = nil
local activePoint = nil
local nearby = {}
local visible = false
local lastMenu = nil
local lastSelect = 0
local frameRunning = false

local blockList = {}
for _, name in ipairs(cfg.block) do
    if name ~= cfg.scroll.up and name ~= cfg.scroll.down then
        blockList[#blockList + 1] = name
    end
end

local function toVector(c)
    if type(c) == 'vector3' then return c end
    if type(c) == 'vector4' then return vector3(c.x, c.y, c.z) end
    if type(c) == 'table' then
        return vector3((c.x or c[1]) + 0.0, (c.y or c[2]) + 0.0, (c.z or c[3]) + 0.0)
    end
    error('lcore-ui: point coords must be a vector3 or {x, y, z}')
end

local function cleanOptions(list)
    assert(type(list) == 'table' and #list > 0, 'lcore-ui: a point needs at least one option')
    local out = {}
    for i, o in ipairs(list) do
        assert(type(o) == 'table' and o.label, 'lcore-ui: every option needs a label')
        out[i] = o
    end
    return out
end

local function applyPatch(p, def)
    if def.coords ~= nil then p.coords = toVector(def.coords) end
    if def.label ~= nil then p.label = def.label or nil end
    if def.radius ~= nil then p.radius = def.radius + 0.0 end
    if def.distance ~= nil then p.distance = def.distance + 0.0 end
    if def.options ~= nil then p.options = cleanOptions(def.options) end
    if def.enabled ~= nil then p.enabled = def.enabled and true or false end
    if def.canInteract ~= nil then p.canInteract = def.canInteract or nil end
    if p.distance < p.radius then p.distance = p.radius end
end

local function AddPoint(def)
    assert(type(def) == 'table', 'lcore-ui: AddPoint expects a table')
    local id = def.id
    if id == nil then
        nextId = nextId + 1
        id = ('p%d'):format(nextId)
    end
    local p = {
        id = id,
        owner = GetInvokingResource() or resourceName,
        radius = cfg.radius + 0.0,
        distance = cfg.showDistance + 0.0,
        enabled = true,
    }
    applyPatch(p, def)
    assert(p.coords and p.options, 'lcore-ui: AddPoint needs coords and options')
    points[id] = p
    return id
end

local function UpdatePoint(id, def)
    local p = points[id]
    if not p then return false end
    applyPatch(p, def or {})
    return true
end

local function RemovePoint(id)
    if points[id] == nil then return false end
    points[id] = nil
    return true
end

local function SetPointEnabled(id, enabled)
    return UpdatePoint(id, { enabled = enabled and true or false })
end

local function HasPoint(id)
    return points[id] ~= nil
end

exports('addPoint', AddPoint)
exports('updatePoint', UpdatePoint)
exports('removePoint', RemovePoint)
exports('setPointEnabled', SetPointEnabled)
exports('hasPoint', HasPoint)

AddEventHandler('onResourceStop', function(res)
    if res == resourceName then return end
    for id, p in pairs(points) do
        if p.owner == res then points[id] = nil end
    end
end)

local function allowed(fn, p, o)
    if fn == nil then return true end
    local ok, result = pcall(fn, p.id, o.args)
    return ok and result and true or false
end

local function selectedIndex()
    for i, e in ipairs(entries) do
        if e.key == selectedKey then return i end
    end
    return nil
end

local function sendMenu(groups)
    local payload = json.encode({ groups = groups, selected = selectedKey })
    if payload == lastMenu then return end
    lastMenu = payload
    SendNUIMessage({ action = 'menu', groups = groups, selected = selectedKey })
end

local function hide()
    entries = {}
    activePoint = nil
    if visible then
        visible = false
        lastMenu = nil
        SendNUIMessage({ action = 'menu', groups = {}, selected = nil })
    end
end

local startFrame

local function scan()
    if not cfg.enabled or Game.Blocked(cfg.inVehicle) then
        nearby = {}
        hide()
        return
    end

    local here = Game.Coords()
    local near, inRange = {}, {}
    for _, p in pairs(points) do
        if p.enabled then
            local d = #(here - p.coords)
            if d <= p.distance then
                near[#near + 1] = { point = p, dist = d }
                if d <= p.radius and allowed(p.canInteract, p, {}) then
                    inRange[#inRange + 1] = { point = p, dist = d }
                end
            end
        end
    end
    table.sort(inRange, function(a, b) return a.dist < b.dist end)
    nearby = near

    local list, groups = {}, {}
    for _, hit in ipairs(inRange) do
        local p = hit.point
        local opts = {}
        for i, o in ipairs(p.options) do
            if allowed(o.canInteract, p, o) then
                local key = ('%s:%d'):format(p.id, i)
                list[#list + 1] = { key = key, point = p, option = o }
                opts[#opts + 1] = { key = key, label = tostring(o.label) }
            end
        end
        if #opts > 0 then
            groups[#groups + 1] = { label = p.label and tostring(p.label) or nil, options = opts }
        end
    end

    if #list == 0 then
        hide()
    else
        entries = list
        if not selectedIndex() then selectedKey = list[1].key end
        activePoint = entries[selectedIndex()].point
        visible = true
        sendMenu(groups)
    end

    if visible or (cfg.dots and #nearby > 0) then startFrame() end
end

local function move(dir)
    if not visible or #entries < 2 then return end
    local i = (selectedIndex() or 1) + dir
    if i < 1 then i = cfg.wrap and #entries or 1 end
    if i > #entries then i = cfg.wrap and 1 or #entries end
    selectedKey = entries[i].key
    activePoint = entries[i].point
    lastMenu = nil
    SendNUIMessage({ action = 'select', key = selectedKey })
end

local function run()
    if not visible then return end
    local now = GetGameTimer()
    if now - lastSelect < cfg.cooldownMs then return end
    local i = selectedIndex()
    if not i then return end
    lastSelect = now

    local e = entries[i]
    local p, o = e.point, e.option
    local data = { id = p.id, coords = p.coords, args = o.args }

    SendNUIMessage({ action = 'pulse', key = e.key })

    if o.onSelect then
        local ok, err = pcall(o.onSelect, data)
        if not ok then print(('[lcore-ui] onSelect error on %s: %s'):format(p.id, err)) end
    end
    if o.event then TriggerEvent(o.event, data) end
    if o.serverEvent then TriggerServerEvent(o.serverEvent, { id = p.id, args = o.args }) end
    if o.command then ExecuteCommand(o.command) end

    SetTimeout(50, scan)
end

local function screenPos()
    if cfg.followPoint and activePoint then
        local x, y = Game.Project(activePoint.coords)
        if x then return x + cfg.offset.x, y + cfg.offset.y, true end
    end
    return cfg.anchor.x, cfg.anchor.y, false
end

startFrame = function()
    if frameRunning then return end
    frameRunning = true
    CreateThread(function()
        local lastPush = 0
        while visible or (cfg.dots and #nearby > 0) do
            if visible then
                Game.DisableControls(blockList)
                if Game.ControlJustPressed(cfg.scroll.up) then move(-1) end
                if Game.ControlJustPressed(cfg.scroll.down) then move(1) end
            end

            local now = GetGameTimer()
            if now - lastPush >= 33 then
                lastPush = now
                local dots = {}
                if cfg.dots and Game.CanProject() then
                    for _, hit in ipairs(nearby) do
                        if hit.point ~= activePoint or not visible then
                            local x, y = Game.Project(hit.point.coords)
                            if x then dots[#dots + 1] = { x = x, y = y, d = hit.dist / hit.point.distance } end
                        end
                    end
                end
                local x, y, follow = screenPos()
                SendNUIMessage({ action = 'frame', x = x, y = y, follow = follow, dots = dots })
            end
            Wait(0)
        end
        SendNUIMessage({ action = 'frame', dots = {} })
        frameRunning = false
    end)
end

CreateThread(function()
    while true do
        scan()
        Wait(cfg.scanMs)
    end
end)

RegisterCommand('+lcore_interact', run, false)
RegisterCommand('-lcore_interact', function() end, false)
RegisterCommand('+lcore_interact_up', function() move(-1) end, false)
RegisterCommand('-lcore_interact_up', function() end, false)
RegisterCommand('+lcore_interact_down', function() move(1) end, false)
RegisterCommand('-lcore_interact_down', function() end, false)

RegisterKeyMapping('+lcore_interact', 'Interact: use', 'keyboard', cfg.keys.select)
RegisterKeyMapping('+lcore_interact_up', 'Interact: previous option', 'keyboard', cfg.keys.up)
RegisterKeyMapping('+lcore_interact_down', 'Interact: next option', 'keyboard', cfg.keys.down)

SendNUIMessage({ action = 'keys', use = cfg.keys.select })
