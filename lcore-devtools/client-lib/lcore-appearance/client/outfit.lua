-- Copy of @lcore-appearance/client/outfit.lua for the client (VI:MP sends clients only the files inside a resource).
-- Do not edit: change the original and run node tools/client-libs/sync.js.
-- Shared client helpers for appearance: reading and dressing MetaPed outfits, and a
-- scripted camera around the player. Used by the creator (client/appearance.lua) and the
-- appearance lab (client/applab.lua).

local P = LCoreClient.Platform

local Outfit = {}
LCoreClient.Outfit = Outfit

-- The item's slot (0: none). GetPlayerOutfit's category is 0 on current builds, so ask the
-- game: VI:MP's own outfit sync uses this command (outfitsync.h, kSlot).
function Outfit.slotOf(hash)
    local v = P.call('N_0xdd880d8f2b9452e2', hash & 0xFFFFFFFF)
    return math.type(v) == 'integer' and (v & 0xFFFFFFFF) or nil
end

function Outfit.currentModel()
    local ped = P.ped()
    local m = ped and P.call('GetEntityModel', ped)
    if math.type(m) ~= 'integer' or m == 0 then return nil end
    return ('0x%016X'):format(m)
end

-- What the player wears: { {hash, variant, category, slot} }. GetPlayerOutfit is refreshed
-- once a second, so after a change wait (waitMs) before reading.
function Outfit.read(waitMs, tries)
    if waitMs and waitMs > 0 then Wait(waitMs) end
    for _ = 1, tries or 5 do
        local list = P.call('GetPlayerOutfit')
        if type(list) == 'table' and #list > 0 then
            local out = {}
            for _, it in ipairs(list) do
                local hash = it.hash & 0xFFFFFFFF
                out[#out + 1] = { hash = hash, variant = it.variant, category = it.category, slot = Outfit.slotOf(hash) }
            end
            return out
        end
        Wait(1000)
    end
    return {}
end

function Outfit.hashes(list)
    local out = {}
    for _, it in ipairs(list) do out[#out + 1] = it.hash end
    return out
end

function Outfit.wears(list, hash)
    for _, it in ipairs(list) do
        if it.hash == hash then return true end
    end
    return false
end

-- A person's own outfit with some slots replaced. `choices` maps slot -> item hash, or 0 to
-- leave the slot empty. Returns the hashes and variants for SetPlayerOutfit.
function Outfit.compose(base, choices)
    local out, variants = {}, {}
    for _, it in ipairs(base) do
        if it.slot == nil or choices[it.slot] == nil then
            out[#out + 1] = it.hash
            variants[#out] = it.variant or 0
        end
    end
    for _, hash in pairs(choices) do
        if hash ~= 0 then
            out[#out + 1] = hash
            variants[#out] = 0
        end
    end
    return out, variants
end

-- Saved base [{h, v}] -> the same list shape Outfit.read gives.
function Outfit.fromSaved(list)
    local out = {}
    for _, it in ipairs(list or {}) do
        local hash = math.tointeger(tonumber(it.h))
        if hash then
            hash = hash & 0xFFFFFFFF
            out[#out + 1] = { hash = hash, variant = math.tointeger(tonumber(it.v)) or 0, slot = Outfit.slotOf(hash) }
        end
    end
    return out
end

function Outfit.toSaved(items)
    local out = {}
    for _, it in ipairs(items or {}) do out[#out + 1] = { h = it.hash, v = it.variant or 0 } end
    return out
end

-- SetPlayerOutfit must not be called more often than about every 1.5 s.
local lastDress = -100000
function Outfit.dress(hashes, variants)
    local wait = lastDress + 1500 - GetGameTimer()
    if wait > 0 then Wait(wait) end
    lastDress = GetGameTimer()
    if variants then return P.call('SetPlayerOutfit', hashes, variants) end
    return P.call('SetPlayerOutfit', hashes)
end

-- Camera -----------------------------------------------------------------------

local Camera = {}
LCoreClient.Camera = Camera

local cam = nil
local view = { preset = 'full', angle = 0.0, zoom = 1.0, front = nil }

-- Which way the ped faces, from its forward vector (its heading read back unreliably in game).
local function facing()
    local ped = P.ped()
    local f = ped and P.call('GetEntityForwardVector', ped)
    local ok, fx, fy = pcall(function() return f.x, f.y end)
    if ok and type(fx) == 'number' and (fx ~= 0 or fy ~= 0) then return math.deg(math.atan(-fx, fy)) end
    return P.heading() or 0.0
end

local function presets() return LCore.Config.Appearance.cameras end

local function place()
    local p = presets()[view.preset] or presets().full
    local x, y, z = P.coords()
    if not x or not cam then return end
    local r = math.rad((view.front or facing()) + view.angle)
    local dist = p.dist * view.zoom
    P.call('SetCamCoord', cam, vector3(x - math.sin(r) * dist, y + math.cos(r) * dist, z + p.z), false)
    P.call('PointCamAtCoord', cam, vector3(x, y, z + p.look))
    P.call('SetCamFov', cam, p.fov)
end

function Camera.on(preset)
    if not (cam and P.call('DoesCamExist', cam)) then
        local name = type(GetHashKey) == 'function' and GetHashKey('DEFAULT_SCRIPTED_CAMERA') or 'DEFAULT_SCRIPTED_CAMERA'
        cam = P.call('CreateCamera', name, true)
        if not cam or cam == 0 then cam = nil; return false end
        P.call('SetCamActive', cam, true)
        P.call('RenderScriptCams', true, false, 0, true, false, 0)
        view.front = facing()
    end
    if preset and presets()[preset] then view.preset = preset end
    place()
    return true
end

-- Turn the view around the ped (degrees) and move in or out (1 = preset distance).
function Camera.orbit(angle) view.angle = angle % 360.0; place() end
function Camera.zoom(z) view.zoom = math.max(0.5, math.min(2.0, z)); place() end
function Camera.reset() view.angle, view.zoom, view.front = 0.0, 1.0, facing(); place() end
function Camera.refresh() place() end
function Camera.active() return cam ~= nil end
function Camera.handle() return cam end

function Camera.off()
    if not cam then return end
    P.call('RenderScriptCams', false, false, 0, true, false, 0)
    P.call('DestroyCam', cam, false)
    cam = nil
    view.angle, view.zoom, view.front = 0.0, 1.0, nil
end

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then Camera.off() end
end)
