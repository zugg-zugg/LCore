-- Staff tools in the game world: teleports, freeze, noclip, spectate. Ported from Dashing's
-- dashing_admin (client/game.lua), used with his permission.

local cfg = LCore.Config.Admin.noclip
local Game = {}
LCoreClient.AdminGame = Game

local function ped()
    return PlayerPedId()
end

local function try(name, fn, ...)
    local ok, a, b = pcall(fn, ...)
    if not ok then LCoreClient.Platform.log(('%s failed: %s'):format(name, tostring(a))) end
    return ok, a, b
end

local function control(name)
    return GetHashKey(name)
end

function Game.Position()
    local p = ped()
    local c = GetEntityCoords(p, false)
    return { x = c.x, y = c.y, z = c.z, h = GetEntityHeading(p) }
end

function Game.Ground(x, y, z)
    for _, start in ipairs({ z or 1000.0, 1000.0, 500.0, 200.0 }) do
        local found, gz = GetGroundZFor_3dCoord(x, y, start)
        if found then return gz end
    end
    return z
end

local function place(pos)
    return (try('teleport', function()
        local p = ped()
        local v = vector3(pos.x, pos.y, pos.z)
        RequestCollisionAtCoord(v)
        SetEntityCoords(p, v, false, false, false, false, 0.0)
        if pos.h then SetEntityHeading(p, pos.h + 0.0) end
    end))
end

local function streamed(pos)
    if type(StartPlayerTeleport) ~= 'function' then return place(pos) end
    local ok = pcall(StartPlayerTeleport, PlayerId(), vector3(pos.x + 0.0, pos.y + 0.0, pos.z + 0.0), (pos.h or GetEntityHeading(ped())) + 0.0, true, true, true, false, false, false)
    if not ok then return place(pos) end
    return true
end

local function arrived(pos)
    local c = GetEntityCoords(ped())
    local dx, dy = c.x - pos.x, c.y - pos.y
    return dx * dx + dy * dy <= 25.0
end

function Game.Teleport(pos, quick)
    local ok = place(pos)
    if quick or not coroutine.isyieldable() then return ok end
    Wait(500)
    for i = 1, 6 do
        if arrived(pos) then return true end
        if i % 2 == 1 then streamed(pos) else place(pos) end
        Wait(1500)
    end
    return arrived(pos)
end

function Game.Freeze(on)
    return (try('freeze', FreezeEntityPosition, ped(), on == true))
end

function Game.Visible(on)
    return (try('visible', function()
        SetEntityVisible(ped(), on == true)
        if on then ResetEntityAlpha(ped()) else SetEntityAlpha(ped(), 0, false) end
    end))
end

function Game.Invincible(on)
    return (try('invincible', SetEntityInvincible, ped(), on == true))
end

function Game.Collision(on)
    return (try('collision', SetEntityCollision, ped(), on == true, on == true, false))
end

function Game.Heal()
    return (try('heal', function()
        local p = ped()
        SetEntityHealth(p, GetEntityMaxHealth(p, false), 0, false, false)
    end))
end

function Game.Revive()
    return (try('revive', function()
        local pos = Game.Position()
        NetworkResurrectLocalPlayer(vector3(pos.x, pos.y, pos.z), pos.h, 0, false, 0, false)
        local p = ped()
        SetEntityHealth(p, GetEntityMaxHealth(p, false), 0, false, false)
    end))
end

function Game.Waypoint()
    local ok, active = try('waypoint', IsWaypointActive)
    if not ok or not active then return nil end
    local okC, c = try('waypoint coords', GetWaypointCoords)
    if not okC or not c then return nil end
    return { x = c.x, y = c.y, z = Game.Ground(c.x, c.y, 1000.0) or c.z }
end

function Game.PlayerPed(serverId)
    local idx = GetPlayerFromServerId(serverId)
    if not idx or idx == -1 then return nil end
    local p = GetPlayerPed(idx)
    if not p or p == 0 then return nil end
    return p
end

local noclip = { on = false, speed = cfg.defaultSpeed }

local held = {}

local function speedStep(by)
    if noclip.on then noclip.speed = math.max(1, math.min(#cfg.speeds, noclip.speed + by)) end
end

for action, key in pairs(cfg.keys) do
    local name = 'lcore_noclip_' .. action
    RegisterCommand('+' .. name, function()
        held[action] = true
        if action == 'faster' then speedStep(1) elseif action == 'slower' then speedStep(-1) end
    end, false)
    RegisterCommand('-' .. name, function() held[action] = false end, false)
    RegisterKeyMapping('+' .. name, 'Noclip: ' .. action, 'keyboard', key)
end

function Game.Noclip(on)
    if on == noclip.on then return true end
    noclip.on = on
    local p = ped()
    Game.Freeze(on)
    Game.Collision(not on)
    Game.Invincible(on)
    if not on then return true end
    local wheel = {}
    for k, name in pairs(cfg.wheelControls or {}) do wheel[k] = control(name) end
    local blocked = {}
    for _, name in ipairs(cfg.block or {}) do blocked[#blocked + 1] = control(name) end
    CreateThread(function()
        while noclip.on do
            Wait(0)
            local ok = pcall(function()
                if wheel.faster and IsControlJustPressed(0, wheel.faster) then speedStep(1) end
                if wheel.slower and IsControlJustPressed(0, wheel.slower) then speedStep(-1) end
                for _, h in ipairs(blocked) do Citizen.InvokeNative(0xF863094301664992, 0, h, true) end
                local rot = GetGameplayCamRot(2)
                local yaw, pitch = math.rad(rot.z), math.rad(rot.x)
                local fx, fy, fz = -math.sin(yaw) * math.cos(pitch), math.cos(yaw) * math.cos(pitch), math.sin(pitch)
                local rx, ry = math.cos(yaw), math.sin(yaw)
                local dx, dy, dz = 0.0, 0.0, 0.0
                if held.forward then dx, dy, dz = dx + fx, dy + fy, dz + fz end
                if held.back then dx, dy, dz = dx - fx, dy - fy, dz - fz end
                if held.right then dx, dy = dx + rx, dy + ry end
                if held.left then dx, dy = dx - rx, dy - ry end
                if held.up then dz = dz + 1.0 end
                if held.down then dz = dz - 1.0 end
                local speed = cfg.speeds[noclip.speed]
                if held.fast then speed = speed * cfg.fastMultiplier end
                local step = speed * GetFrameTime()
                local c = GetEntityCoords(p, false)
                SetEntityCoordsNoOffset(p, vector3(c.x + dx * step, c.y + dy * step, c.z + dz * step), false, false, false, 0.0)
                SetEntityHeading(p, rot.z)
            end)
            if not ok then
                LCoreClient.Platform.log('noclip stopped after an error')
                Game.Noclip(false)
            end
        end
    end)
    return true
end

local spec = { cam = nil, target = nil, home = nil }

local function stopSpectate()
    if spec.cam then
        pcall(RenderScriptCams, false, false, 0, true, false, 0)
        pcall(DestroyCam, spec.cam, false)
    end
    pcall(ClearFocus)
    spec.cam, spec.target = nil, nil
    if spec.home then
        Game.Teleport(spec.home, true)
        spec.home = nil
    end
    Game.Freeze(false)
    Game.Collision(true)
    Game.Visible(true)
    Game.Invincible(false)
end

function Game.Spectate(target, pos)
    if not target then
        stopSpectate()
        return true
    end
    if spec.target then stopSpectate() end
    spec.home = Game.Position()
    spec.target = target
    Game.Visible(false)
    Game.Invincible(true)
    Game.Collision(false)
    Game.Teleport({ x = pos.x, y = pos.y, z = pos.z + 15.0 }, true)
    Game.Freeze(true)
    CreateThread(function()
        local waited = 0
        local tp = Game.PlayerPed(target)
        while spec.target == target and not tp and waited < 3000 do
            Wait(100)
            waited = waited + 100
            tp = Game.PlayerPed(target)
        end
        if spec.target ~= target then return end
        if not tp then
            LCoreClient.Platform.log('spectate: target ped not in scope')
            stopSpectate()
            return
        end
        local ok, cam = try('spectate camera', CreateCamera, GetHashKey('DEFAULT_SCRIPTED_CAMERA'), true)
        if not ok or not cam then stopSpectate() return end
        spec.cam = cam
        try('spectate attach', function()
            AttachCamToEntity(cam, tp, vector3(0.0, -4.0, 1.6), true)
            PointCamAtEntity(cam, tp, vector3(0.0, 0.0, 0.4), true)
            SetCamActive(cam, true)
            RenderScriptCams(true, false, 0, true, false, 0)
            SetFocusEntity(tp)
        end)
        while spec.target == target do
            Wait(1000)
            local now = Game.PlayerPed(target)
            if now and DoesEntityExist(now) then
                local tc, mc = GetEntityCoords(now, false), GetEntityCoords(ped(), false)
                if #(tc - mc) > 100.0 then
                    Game.Freeze(false)
                    Game.Teleport({ x = tc.x, y = tc.y, z = tc.z + 15.0 }, true)
                    Game.Freeze(true)
                end
            end
        end
    end)
    return true
end

function Game.IsSpectating()
    return spec.target ~= nil
end
