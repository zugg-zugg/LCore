-- Ground piles: an interaction point (lcore-ui) at each pile and a prop when close. Based on
-- Dashing's dashing_inventory (client/drops.lua), used with his permission.

local Push = LCoreClient.Push
local cfg = LCore.Config.Inventory.drops
local ui = exports['lcore-ui']

local drops, props = {}, {}

local function pointId(id) return 'lcore-inventory:drop:' .. id end

local function label(d)
    return d.count == 1 and 'Ground · 1 item' or ('Ground · %d items'):format(d.count)
end

local function clearProps(id)
    for _, obj in ipairs(props[id] or {}) do Game.removeProp(obj) end
    props[id] = nil
end

local function spawnProps(d)
    if props[d.id] then return end
    local list = {}
    for i, model in ipairs(d.props or {}) do
        local a = (i - 1) * 2.4
        local r = i == 1 and 0.0 or 0.35
        local obj = Game.spawnProp(model, { x = d.x + math.cos(a) * r, y = d.y + math.sin(a) * r, z = d.z })
        if obj then list[#list + 1] = obj end
    end
    props[d.id] = list
end

local function search() OpenInventory('ground') end

Push.on('inventory:drops', function(data)
    local keep = {}
    for _, d in ipairs(type(data) == 'table' and data.list or {}) do
        keep[d.id] = true
        local def = { label = label(d), coords = vector3(d.x, d.y, d.z), radius = cfg.interactRadius, distance = cfg.showDistance }
        if drops[d.id] then
            pcall(function() ui:updatePoint(pointId(d.id), def) end)
            if props[d.id] and #props[d.id] ~= #(d.props or {}) then clearProps(d.id) end
        else
            def.id = pointId(d.id)
            def.options = { { label = cfg.searchLabel, onSelect = search } }
            pcall(function() ui:addPoint(def) end)
        end
        drops[d.id] = d
    end
    for id in pairs(drops) do
        if not keep[id] then
            pcall(function() ui:removePoint(pointId(id)) end)
            clearProps(id)
            drops[id] = nil
        end
    end
end)

if Game.canSpawnProps() then
    CreateThread(function()
        while true do
            Wait(1000)
            local me = Game.coords()
            for id, d in pairs(drops) do
                if Game.distance(me, d) <= 50.0 then spawnProps(d) elseif props[id] then clearProps(id) end
            end
        end
    end)
end

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for id in pairs(props) do clearProps(id) end
end)
