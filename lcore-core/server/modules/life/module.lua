-- Life: alive, downed and dead, saved across relog. Ported from Dashing's dashing_characters
-- (server/life.lua), used with his permission. Owns lcore_core_character_life (one row per
-- character that is not alive).
--
-- A death in game (VI:MP's playerDied) downs the character; after bleedOutSeconds a downed
-- character dies. Downed and dead players are held in place and can't act (player:canAct).
-- /respawn after giveUpSeconds (downed) or respawnDelaySeconds (dead); staff /revive.
--
-- Hooks emitted: life:downed, life:died, life:revived, life:respawned  (src, characterId, data)
-- Filter: life:canRespawn (true, src, characterId, state) - return a reason to refuse.
-- Config: LCore.Config.Core.life.

local DB, U = LCore.DB, LCore.Util
local ok, err = LCore.ok, LCore.err

local L = {}
LCore.Life = L

local function cfg() return LCore.Config.Core.life end
local function now() return U.now() end

local Labels = { downed = 'You are downed.', dead = 'You are dead.' }
local Hooks = { downed = 'life:downed', dead = 'life:died', alive = 'life:revived' }

local function playing(src)
    local s = LCore.Sessions.get(tonumber(src))
    if s and s.character then return s end
end

local function lifeOf(s)
    s.life = s.life or { state = 'alive' }
    return s.life
end

local function dist(a, b)
    if not a or not b then return math.huge end
    local dx, dy, dz = a.x - b.x, a.y - b.y, (a.z or 0) - (b.z or 0)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- What the client needs to show the state and count down.
function L.clientInfo(s)
    local life = lifeOf(s)
    local info = { state = life.state }
    if life.state == 'alive' then return info end
    local c = cfg()
    local elapsed = now() - (life.since or now())
    if life.state == 'downed' then
        info.bleedOut = math.max(0, c.bleedOutSeconds - elapsed)
        info.respawnIn = c.giveUpSeconds and math.max(0, c.giveUpSeconds - elapsed) or nil
    else
        info.respawnIn = math.max(0, (c.respawnDelaySeconds or 0) - elapsed)
    end
    info.spot = c.returnToSpot and life.deathPos or nil
    info.command = c.respawnCommand
    info.text = c.text
    return info
end

local function persist(characterId, life)
    DB.exec('DELETE FROM lcore_core_character_life WHERE character_id = ?', { characterId })
    if life.state == 'alive' then return end
    local p = life.deathPos or {}
    DB.insertRow('lcore_core_character_life', {
        character_id = characterId, state = life.state, since = life.since, death_x = p.x, death_y = p.y, death_z = p.z,
    })
end

local function respawnPoint(s)
    local life = lifeOf(s)
    local best, bestD
    for _, pt in ipairs(cfg().respawnPoints or {}) do
        local d = dist(pt, life.deathPos)
        if not bestD or d < bestD then best, bestD = pt, d end
    end
    if best then return { x = best.x, y = best.y, z = best.z, heading = best.heading or 0.0 } end
    if life.hospital then return { x = life.hospital.x, y = life.hospital.y, z = life.hospital.z, heading = 0.0 } end
    return LCore.Characters.spawnPoint()
end

local function setState(src, state, data, effect)
    local s = playing(src)
    if not s then return false, 'That player is not playing a character.' end
    local life = lifeOf(s)
    local from = life.state
    if from == state then return false, ('Already %s.'):format(state) end
    data = data or {}
    life.state = state
    life.since = now()
    s.health = nil
    if state ~= 'alive' and from == 'alive' then
        life.deathPos = data.pos or LCore.Characters.positionOf(src) or life.deathPos
        life.hospital = nil
    end
    if state == 'alive' then life.deathPos, life.hospital = nil, nil end
    persist(s.character.id, life)
    local logData = { character = s.character.id, from = from }
    for k, v in pairs(data) do if k ~= 'pos' and k ~= 'point' then logData[k] = v end end
    if LCore.Logs then LCore.Logs.add(effect == 'respawn' and 'life:respawned' or Hooks[state], src, logData) end
    local info = L.clientInfo(s)
    info.effect = effect
    info.point = data.point
    LCore.RPC.push(src, 'life:state', info)
    LCore.Hooks.emit(Hooks[state], src, s.character.id, data)
    if effect == 'respawn' then LCore.Hooks.emit('life:respawned', src, s.character.id, data) end
    return true
end

function L.state(src)
    local s = playing(src)
    if not s then return nil end
    local life = lifeOf(s)
    return life.state, life.since
end

function L.down(src, data)
    if not cfg().downed then return setState(src, 'dead', data) end
    return setState(src, 'downed', data)
end

function L.kill(src, data)
    return setState(src, 'dead', data)
end

function L.revive(src, actor)
    local s = playing(src)
    if not s then return false, 'That player is not playing a character.' end
    if lifeOf(s).state == 'alive' then
        LCore.RPC.push(src, 'life:state', { state = 'alive', effect = 'heal' })
        return true, 'Healed.'
    end
    local done, why = setState(src, 'alive', { actor = actor }, 'revive')
    if done and actor and actor ~= src and actor ~= 0 then LCore.Notify.tip(src, 'You were revived', 'info') end
    return done, done and 'Revived.' or why
end

function L.respawn(src, actor, point)
    local s = playing(src)
    if not s then return false, 'That player is not playing a character.' end
    if lifeOf(s).state == 'alive' then return false, 'You are not downed or dead.' end
    local at = point or respawnPoint(s)
    LCore.Players.allowTeleport(src, 20000)
    return setState(src, 'alive', { actor = actor, point = at }, 'respawn')
end

local function remaining(sec)
    sec = math.max(0, math.ceil(sec))
    return sec >= 60 and ('%d:%02d'):format(sec // 60, sec % 60) or (sec .. ' s')
end

function L.tick()
    if not cfg().downed then return end
    local t = now()
    for _, s in ipairs(LCore.Sessions.playing()) do
        local life = s.life
        if life and life.state == 'downed' and t - (life.since or t) >= cfg().bleedOutSeconds then
            L.kill(s.src, { reason = 'bled out' })
        end
    end
end

LCore.Modules.register({
    name = 'life',
    dependsOn = { 'characters' },
    migrations = {
        {
            version = 1,
            name = 'create_character_life',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_core_character_life (
                    character_id INTEGER PRIMARY KEY,
                    state VARCHAR(8) NOT NULL,
                    since INTEGER NOT NULL,
                    death_x REAL NULL,
                    death_y REAL NULL,
                    death_z REAL NULL
                )]],
            },
        },
    },

    onStart = function()
        local c = cfg()

        LCore.Hooks.on('character:loaded', function(src, ch)
            local s = playing(src)
            if not s then return end
            local row = DB.single('SELECT * FROM lcore_core_character_life WHERE character_id = ?', { ch.id })
            s.life = { state = 'alive' }
            if row and (row.state == 'downed' or row.state == 'dead') then
                local x, y, z = tonumber(row.death_x), tonumber(row.death_y), tonumber(row.death_z)
                s.life = { state = row.state, since = U.toInteger(row.since), deathPos = (x and y and z) and { x = x, y = y, z = z } or nil }
            end
        end, 5)

        -- The client gets the state with its spawn, so it is held again after a relog.
        LCore.Hooks.on('character:spawn', function(spawn, src)
            local s = playing(src)
            if s then
                spawn.life = L.clientInfo(s)
                if spawn.life.state ~= 'alive' then spawn.health = nil end
            end
            return spawn
        end)

        LCore.Hooks.on('character:keepHealth', function(keep, src)
            local s = playing(src)
            if s and s.life and s.life.state ~= 'alive' then return false end
        end)

        LCore.Hooks.on('character:deleting', function(ch)
            DB.exec('DELETE FROM lcore_core_character_life WHERE character_id = ?', { ch.id })
        end)

        LCore.Hooks.on('character:unloaded', function(src)
            local s = LCore.Sessions.get(src)
            if s then s.life = nil end
        end)

        LCore.Hooks.on('player:canAct', function(allowed, src, action)
            if allowed ~= true or not src or src == 0 then return nil end
            local s = playing(src)
            if not s or not s.life or s.life.state == 'alive' then return nil end
            if c.allow and c.allow[action] then return nil end
            return Labels[s.life.state] or "You can't do that right now."
        end, 2)

        AddEventHandler('playerDied', function(id, killer, weapon)
            local src = tonumber(id) or tonumber(source)
            local s = src and playing(src)
            if not s or lifeOf(s).state ~= 'alive' then return end
            L.down(src, { killer = tonumber(killer) ~= 0 and tonumber(killer) or nil, weapon = tonumber(weapon), pos = LCore.Characters.positionOf(src) })
        end)

        -- The game's own death screen ends at its hospital: remember it as a respawn point.
        RegisterNetEvent('lcore-core:life:hospital', function()
            local src = tonumber(source)
            local s = src and playing(src)
            if not s or lifeOf(s).state == 'alive' or s.life.hospital then return end
            s.life.hospital = LCore.Characters.positionOf(src)
            LCore.Players.allowTeleport(src, 20000)
        end)

        L._timer = LCore.Timers.interval(5000, L.tick)

        if c.respawnCommand then
            LCore.Commands.register(c.respawnCommand, { console = false, stage = 'playing', throttle = 3000, help = 'Respawn when downed or dead' },
                function(src)
                    local s = playing(src)
                    if not s then return end
                    local life = lifeOf(s)
                    if life.state == 'alive' then return 'You are not downed or dead.' end
                    if life.state == 'downed' and not c.giveUpSeconds then return 'You have to wait for help.' end
                    local info = L.clientInfo(s)
                    if (info.respawnIn or 0) > 0 then return ('You can respawn in %s.'):format(remaining(info.respawnIn)) end
                    local allowed = LCore.Hooks.filter('life:canRespawn', true, src, s.character.id, life.state)
                    if allowed ~= true then return type(allowed) == 'string' and allowed or "You can't respawn right now." end
                    L.respawn(src, src)
                end)
        end

        if c.reviveCommand then
            LCore.Commands.register(c.reviveCommand, {
                perm = 'characters.revive', args = { { name = 'player', type = 'player', optional = true } },
                help = 'Revive a player where they are (heals the living); no player = you',
            }, function(src, args)
                local target = args.player or src
                if target == 0 then return 'Name a player.' end
                local done, msg = L.revive(target, src)
                return done and msg or (msg or 'Could not revive.')
            end)
        end

        LCore.Hooks.on('devtools:diag', function(lines)
            local downed, dead = 0, 0
            for _, s in ipairs(LCore.Sessions.playing()) do
                if s.life and s.life.state == 'downed' then downed = downed + 1 elseif s.life and s.life.state == 'dead' then dead = dead + 1 end
            end
            lines[#lines + 1] = ('Life: %d downed, %d dead; approval %s'):format(downed, dead, LCore.Config.Core.characters.approval and 'on' or 'off')
            return lines
        end)
    end,

    onStop = function()
        if L._timer then LCore.Timers.clear(L._timer) L._timer = nil end
    end,
})
