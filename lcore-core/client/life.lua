-- Downed and dead on the client, saved health and the per-character data the server shares.
-- Ported from Dashing's dashing_characters (client/life.lua, client/vitals.lua), used with his
-- permission. The server decides the state (server/modules/life); this only holds the player
-- still, blocks firing, shows the objective line and brings them back.

local P, Push = LCoreClient.Platform, LCoreClient.Push
local call = P.call

local Life = {}
LCoreClient.Life = Life

local UNARMED = 0xA2719263
local held, token = nil, 0
local meta = {}

local function cfg() return LCore.Config.Core.life or {} end

local function objective(text)
    TriggerEvent('lcore-ui:notify', text and 'objective' or 'clearObjective', text, 0)
end

-- Natives (FiveM names; VERIFY in VI:MP like the rest of client/platform.lua).
local function isDead()
    local ped = P.ped()
    if ped and call('IsEntityDead', ped) == true then return true end
    return call('IsPlayerDead', call('PlayerId')) == true
end

local function heal()
    local ped = P.ped()
    if not ped then return end
    local max = call('GetEntityMaxHealth', ped, false)
    if tonumber(max) and max > 0 then call('SetEntityHealth', ped, max, 0, false, false) end
end

function Life.health()
    if not cfg().saveHealth or held or isDead() then return nil end
    local h = call('GetEntityHealth', P.ped())
    return tonumber(h) and math.floor(h) or nil
end

local function setHealth(h)
    local ped = P.ped()
    if not ped then return end
    local max = call('GetEntityMaxHealth', ped, false)
    if tonumber(max) and max > 0 then h = math.min(h, max) end
    call('SetEntityHealth', ped, math.floor(h), 0, false, false)
end

local function resurrect(at)
    if isDead() then
        local x, y, z = P.coords()
        at = at or (x and { x = x, y = y, z = z, heading = P.heading() }) or nil
        if at then
            call('NetworkResurrectLocalPlayer', vector3(at.x + 0.0, at.y + 0.0, at.z + 0.0), (at.heading or 0.0) + 0.0, 0, false, 0, false)
        end
        local deadline = GetGameTimer() + 3000
        while isDead() and GetGameTimer() < deadline do Wait(100) end
    end
    heal()
end

local function hold(on)
    local ped = P.ped()
    if not ped then return end
    call('FreezeEntityPosition', ped, on)
    call('SetEntityInvincible', ped, on)
    if on then
        call('SetCurrentPedWeapon', ped, UNARMED, true, 0, false, false, 0)
        call('HidePedWeapons', ped, 2, true)
    end
end

local function remaining(ms)
    local s = math.max(0, math.ceil(ms / 1000))
    return s >= 60 and ('%d:%02d'):format(s // 60, s % 60) or (s .. ' s')
end

local function text(h)
    local t = h.text or cfg().text
    local lines = { h.state == 'downed' and t.downed or t.dead }
    local now = GetGameTimer()
    if h.bleedAt then lines[#lines + 1] = t.bleedOut:format(remaining(h.bleedAt - now)) end
    if h.respawnAt and h.command then
        if h.respawnAt > now then
            lines[#lines + 1] = t.respawnIn:format(h.command, remaining(h.respawnAt - now))
        else
            lines[#lines + 1] = t.respawnNow:format(h.command)
        end
    end
    return table.concat(lines, '~n~')
end

local function run(my)
    CreateThread(function()
        local wasDead = isDead()
        local lastText, nextText = nil, 0
        while held and token == my do
            if isDead() then
                wasDead = true
                Wait(250)
            else
                -- The game's death screen ended (at its hospital): tell the server, then
                -- go back to where they fell.
                if wasDead then
                    wasDead = false
                    TriggerServerEvent('lcore-core:life:hospital')
                    Wait(1500)
                    if held and token == my and held.spot then P.teleport(held.spot) end
                end
                hold(true)
                call('DisablePlayerFiring', call('PlayerId'), true)
                if GetGameTimer() >= nextText then
                    local t = text(held)
                    if t ~= lastText then
                        objective(t)
                        lastText = t
                    end
                    nextText = GetGameTimer() + 1000
                end
                Wait(0)
            end
        end
    end)
end

function Life.set(info)
    if type(info) ~= 'table' then return end
    token = token + 1
    if info.state == 'alive' or info.state == nil then
        local was = held
        held = nil
        hold(false)
        if was then objective(nil) end
        if info.effect == 'respawn' then
            resurrect(info.point)
            if info.point then P.teleport(info.point) end
        elseif info.effect == 'revive' or info.effect == 'heal' or was then
            resurrect()
        end
        return
    end
    local now = GetGameTimer()
    held = {
        state = info.state,
        spot = info.spot,
        command = info.command,
        text = info.text,
        bleedAt = info.bleedOut and now + info.bleedOut * 1000 or nil,
        respawnAt = info.respawnIn and now + info.respawnIn * 1000 or nil,
    }
    run(token)
end

function Life.clear()
    token = token + 1
    if held then
        held = nil
        hold(false)
        objective(nil)
    end
end

-- Health regeneration: refreshed every 10 s because the game resets it.
local regenOn = false
local function holdRegen()
    local mult = cfg().healthRegen
    if mult == nil or mult == false or regenOn then return end
    regenOn = true
    CreateThread(function()
        while regenOn do
            call('SetPlayerHealthRechargeMultiplier', call('PlayerId'), mult + 0.0)
            Wait(10000)
        end
    end)
end

-- Called by main.lua once the character is in the world.
function Life.start(spawn)
    meta = type(spawn.meta) == 'table' and spawn.meta or {}
    holdRegen()
    local life = spawn.life
    if cfg().saveHealth and spawn.health and (not life or life.state == 'alive') then
        setHealth(math.max(1, spawn.health))
    end
    if life and life.state ~= 'alive' then Life.set(life) end
end

function Life.stop()
    Life.clear()
    meta = {}
    if regenOn then
        regenOn = false
        call('SetPlayerHealthRechargeMultiplier', call('PlayerId'), 1.0)
    end
end

Push.on('life:state', function(info)
    CreateThread(function() Life.set(info) end)
end)

Push.on('character:meta', function(data)
    if type(data) ~= 'table' or type(data.key) ~= 'string' then return end
    meta[data.key] = data.value
    TriggerEvent('lcore:character:metaChanged', data.key, data.value)
end)

-- Values registered with { client = true } (exports['lcore-core']:getCharacterMeta(key)).
exports('getCharacterMeta', function(key)
    if key == nil then return meta end
    return meta[key]
end)
exports('getLifeState', function() return held and held.state or 'alive' end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and held then
        hold(false)
        objective(nil)
    end
end)
