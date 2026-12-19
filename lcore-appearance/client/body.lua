-- Body shape on every ped in range (from Dashing's dashing_characters, used with his
-- permission). Each player's body comes from their 'lcoreBody' state bag; the creator previews
-- the local player's own. SetPedBodyShape only changes what this client sees, so every
-- client applies everyone's, and again whenever a ped is rebuilt.

local BAG = 'lcoreBody'
local BodyLook = {}
LCoreClient.Body = BodyLook

local preview = nil
local applied = {}

local function supported()
    return LCore.Body.enabled() and type(SetPedBodyShape) == 'function' and type(SetPedBodyScale) == 'function'
end

local function same(a, b)
    if a == b then return true end
    if type(a) ~= 'table' or type(b) ~= 'table' or a.scale ~= b.scale then return false end
    for k, v in pairs(a.shape or {}) do if (b.shape or {})[k] ~= v then return false end end
    for k, v in pairs(b.shape or {}) do if (a.shape or {})[k] ~= v then return false end end
    return true
end

local function wear(ped, look)
    local okS, resS, whyS = pcall(SetPedBodyShape, ped, look and look.shape or {})
    local okC = pcall(SetPedBodyScale, ped, look and look.scale or 1.0)
    if not okS or not okC then return false end
    return not (resS == false and whyS == 'not ready')
end

local function lookFor(player)
    if player == PlayerId() and preview then return preview end
    local sid = GetPlayerServerId(player)
    if not sid or sid == 0 then return nil end
    local ok, v = pcall(function() return Player(sid).state[BAG] end)
    return ok and v or nil
end

function BodyLook.preview(shape, height, weight)
    if not supported() then return end
    local s, scale = LCore.Body.final(shape, height, weight)
    preview = { shape = s, scale = scale }
    local ped = PlayerPedId()
    if wear(ped, preview) then applied[ped] = preview end
end

function BodyLook.clearPreview()
    preview = nil
end

-- The body controls the current person has: { name = true }.
function BodyLook.controls()
    if type(GetPedBodyControls) ~= 'function' then return nil end
    local ok, list = pcall(GetPedBodyControls, PlayerPedId())
    if not ok or type(list) ~= 'table' then return nil end
    local names = {}
    for _, c in ipairs(list) do
        if c.name then names[c.name] = true end
    end
    return names
end

CreateThread(function()
    while true do
        if supported() then
            local seen = {}
            for _, player in ipairs(GetActivePlayers()) do
                local ped = GetPlayerPed(player)
                if ped and ped ~= 0 then
                    seen[ped] = true
                    local look = lookFor(player)
                    local last = applied[ped]
                    if look and not same(last, look) then
                        if wear(ped, look) then applied[ped] = look end
                    elseif not look and last then
                        wear(ped, nil)
                        applied[ped] = nil
                    end
                end
            end
            for ped in pairs(applied) do
                if not seen[ped] then applied[ped] = nil end
            end
        end
        Wait(preview and 100 or 1000)
    end
end)
