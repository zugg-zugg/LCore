-- Characters: creation (first/last name, age, sex, backstory), selection, spawning,
-- position persistence and deletion. Owns lcore_core_characters.
--
-- Hooks emitted:
--   character:beforeCreate (accountId, input)    veto with `return false, reason`
--   character:creating     (character)           inside the create transaction
--   character:created      (character)           after commit
--   character:loaded       (src, character)
--   character:spawning     (src, character, spawn)  add fields to the client's spawn message
--   character:unloaded     (src, character, reason)
--   character:deleting     (character)           inside the delete transaction
--   character:deleted      (characterId, accountId)

local DB, U, V = LCore.DB, LCore.Util, LCore.Validate
local ok, err = LCore.ok, LCore.err

local C = {}
LCore.Characters = C

local summaryProviders = {}

local function coreCfg() return LCore.Config.Core.characters end
local function serverCfg() return LCore.Config.Server end

local function toNumberOrNil(v)
    if v == nil then return nil end
    return tonumber(v)
end

local function fromRow(row)
    local x, y, z = toNumberOrNil(row.pos_x), toNumberOrNil(row.pos_y), toNumberOrNil(row.pos_z)
    return {
        id = U.toInteger(row.id),
        accountId = U.toInteger(row.account_id),
        firstName = row.first_name,
        lastName = row.last_name,
        fullName = row.first_name .. ' ' .. row.last_name,
        age = U.toInteger(row.age),
        sex = row.sex,
        backstory = row.backstory or '',
        position = (x and y and z) and { x = x, y = y, z = z, heading = toNumberOrNil(row.heading) or 0.0 } or nil,
        createdAt = U.toInteger(row.created_at) or 0,
        lastPlayedAt = U.toInteger(row.last_played_at) or 0,
        playTime = U.toInteger(row.play_time) or 0,
    }
end

-- What the client may see about its own character.
local function publicCharacter(ch)
    return {
        id = ch.id, firstName = ch.firstName, lastName = ch.lastName, fullName = ch.fullName,
        age = ch.age, sex = ch.sex, backstory = ch.backstory,
        createdAt = ch.createdAt, lastPlayedAt = ch.lastPlayedAt, playTime = ch.playTime,
    }
end
C.publicCharacter = publicCharacter

-- Other modules add fields to the character select cards (cash, job, ...):
--   Characters.addSummaryProvider(function(characterId, summary) summary.cash = 10 end)
function C.addSummaryProvider(fn)
    summaryProviders[#summaryProviders + 1] = fn
end

function C.get(characterId)
    local id = U.toInteger(characterId)
    if not id then return nil end
    local row = DB.single('SELECT * FROM lcore_core_characters WHERE id = ?', { id })
    return row and fromRow(row) or nil
end

function C.exists(characterId)
    local id = U.toInteger(characterId)
    return id ~= nil and DB.single('SELECT id FROM lcore_core_characters WHERE id = ?', { id }) ~= nil
end

function C.countForAccount(accountId)
    return U.toInteger(DB.value('SELECT COUNT(*) AS n FROM lcore_core_characters WHERE account_id = ?', { accountId }, 'n')) or 0
end

function C.listForAccount(accountId)
    local rows = DB.select('SELECT * FROM lcore_core_characters WHERE account_id = ? ORDER BY last_played_at DESC, id ASC', { accountId })
    local list = {}
    for _, row in ipairs(rows) do
        local ch = fromRow(row)
        local summary = publicCharacter(ch)
        for _, provider in ipairs(summaryProviders) do
            local okP, e = pcall(provider, ch.id, summary)
            if not okP then LCore.Log.error('characters', 'summary provider failed: %s', tostring(e)) end
        end
        list[#list + 1] = summary
    end
    return list
end

function C.selectScreenData(accountId)
    local list = C.listForAccount(accountId)
    local max = coreCfg().maxPerAccount
    return { characters = list, max = max, canCreate = #list < max, allowDelete = coreCfg().allowDelete }
end

C.create = LCore.guard('characters', function(accountId, input)
    local v = V.character(input)
    if not v.ok then return v end
    local c = v.data
    local max = coreCfg().maxPerAccount
    if C.countForAccount(accountId) >= max then
        return err('character_limit', ('You can have at most %d characters.'):format(max))
    end
    if DB.single('SELECT id FROM lcore_core_characters WHERE full_name_lower = ?', { c.key }) then
        return err('name_taken', 'A character with that name already exists.', { field = 'firstName' })
    end
    local allowed, reason = LCore.Hooks.ask('character:beforeCreate', accountId, U.deepCopy(c))
    if not allowed then
        return err('rejected', reason or 'That character cannot be created.')
    end
    return DB.atomic(function()
        local id = DB.insert([[INSERT INTO lcore_core_characters
            (account_id, first_name, last_name, full_name_lower, age, sex, backstory, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)]],
            { accountId, c.firstName, c.lastName, c.key, c.age, c.sex, c.backstory, U.now() })
        local character = C.get(id)
        LCore.Hooks.run('character:creating', character)
        DB.afterCommit(function()
            LCore.Log.info('characters', 'account #%d created character #%d %s', accountId, id, character.fullName)
            LCore.Hooks.emit('character:created', character)
        end)
        return ok(character)
    end)
end)

C.delete = LCore.guard('characters', function(accountId, characterId, confirmName)
    if not coreCfg().allowDelete then
        return err('delete_disabled', 'Character deletion is disabled on this server.')
    end
    local ch = C.get(characterId)
    if not ch or ch.accountId ~= accountId then
        return err('not_found', 'Character not found.')
    end
    if LCore.Sessions.findByCharacter(ch.id) then
        return err('in_use', 'That character is currently in use.')
    end
    if type(confirmName) ~= 'string' or U.collapseSpaces(U.trim(confirmName)):lower() ~= ch.fullName:lower() then
        return err('confirm_mismatch', 'Type the full character name to confirm deletion.')
    end
    return DB.atomic(function()
        LCore.Hooks.run('character:deleting', ch)
        DB.exec('DELETE FROM lcore_core_characters WHERE id = ?', { ch.id })
        DB.afterCommit(function()
            LCore.Log.info('characters', 'account #%d deleted character #%d %s', accountId, ch.id, ch.fullName)
            LCore.Hooks.emit('character:deleted', ch.id, accountId)
        end)
        return ok({ id = ch.id })
    end)
end)

-- Best known position of a playing character: the server's own view if available,
-- otherwise the last position the client reported.
function C.positionOf(src)
    local s = LCore.Sessions.get(src)
    if not s or not s.character then return nil end
    local pos = LCore.Platform.getServerCoords(src)
    if pos then
        pos.heading = s.lastPosition and s.lastPosition.heading or 0.0
        return pos
    end
    return s.lastPosition
end

function C.distanceBetween(srcA, srcB)
    local a, b = C.positionOf(srcA), C.positionOf(srcB)
    if not a or not b then return nil end
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function C.distanceTo(src, point)
    local a = C.positionOf(src)
    if not a or not point then return nil end
    local dx, dy, dz = a.x - point.x, a.y - point.y, a.z - (point.z or a.z)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function C.save(src, session)
    local ch = session.character
    if not ch then return end
    local now = U.now()
    local played = math.max(0, now - (session.characterLoadedAt or now))
    session.characterLoadedAt = now
    local pos = C.positionOf(src)
    if pos then
        DB.exec('UPDATE lcore_core_characters SET pos_x = ?, pos_y = ?, pos_z = ?, heading = ?, play_time = play_time + ?, last_played_at = ? WHERE id = ?',
            { pos.x, pos.y, pos.z, pos.heading or 0.0, played, now, ch.id })
    else
        DB.exec('UPDATE lcore_core_characters SET play_time = play_time + ?, last_played_at = ? WHERE id = ?', { played, now, ch.id })
    end
end

C.select = LCore.guard('characters', function(src, session, characterId)
    local ch = C.get(characterId)
    if not ch or ch.accountId ~= session.accountId then
        return err('not_found', 'Character not found.')
    end
    local other = LCore.Sessions.findByCharacter(ch.id)
    if other and other ~= session then
        return err('in_use', 'That character is currently in use.')
    end
    session.character = ch
    session.characterLoadedAt = U.now()
    session.lastPosition = ch.position
    LCore.Sessions.setStage(session, 'playing')
    DB.exec('UPDATE lcore_core_characters SET last_played_at = ? WHERE id = ?', { U.now(), ch.id })

    LCore.Platform.setBucket(src, serverCfg().spawn.bucket or 0)
    LCore.Platform.setDisplayName(src, ch.fullName)
    LCore.Platform.setState(src, 'lcore:character', { id = ch.id, name = ch.fullName })
    LCore.Log.info('characters', '%s (%d) is now playing #%d %s', session.name, src, ch.id, ch.fullName)

    LCore.Hooks.emit('character:loaded', src, ch)
    LCore.RPC.push(src, 'hud:update', { name = ch.fullName })
    local spawn = {
        position = ch.position or C.spawnPoint(),
        model = serverCfg().models[ch.sex],
        character = publicCharacter(ch),
    }
    -- Modules may add to what the client gets (appearance adds the look).
    LCore.Hooks.emit('character:spawning', src, ch, spawn)
    LCore.RPC.push(src, 'character:spawn', spawn)
    return ok(publicCharacter(ch))
end)

-- Saves and detaches the active character. `reason` is 'switch', 'dropped' or 'resource_stop'.
function C.unload(src, session, reason)
    local ch = session.character
    if not ch then return end
    local saved, e = pcall(C.save, src, session)
    if not saved then LCore.Log.error('characters', 'saving #%d failed: %s', ch.id, tostring(e)) end
    LCore.Hooks.emit('character:unloaded', src, ch, reason)
    session.character = nil
    session.lastPosition = nil
    session.onDuty = nil
    if reason == 'switch' then
        LCore.Platform.setDisplayName(src, '')
        LCore.Platform.setState(src, 'lcore:character', nil)
        LCore.Sessions.isolate(src)
        LCore.Sessions.setStage(session, 'select')
    end
end

-- Config spawn if it has coordinates, else server.cfg's vimp_spawn, else the fallback.
function C.spawnPoint()
    local s = serverCfg().spawn
    if s.x and s.y and s.z then
        return { x = s.x, y = s.y, z = s.z, heading = s.heading or 0.0 }
    end
    return LCore.Platform.positionConvar('vimp_spawn') or U.deepCopy(serverCfg().fallbackSpawn)
end

local function validPosition(p)
    return math.abs(p.x) <= 20000 and math.abs(p.y) <= 20000 and p.z >= -2000 and p.z <= 5000
end

LCore.Modules.register({
    name = 'characters',
    required = true,  -- core: cannot be switched off
    dependsOn = { 'accounts' },
    migrations = {
        {
            version = 1,
            name = 'create_characters',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_core_characters (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    account_id INTEGER NOT NULL,
                    first_name TEXT NOT NULL,
                    last_name TEXT NOT NULL,
                    full_name_lower TEXT NOT NULL UNIQUE,
                    age INTEGER NOT NULL,
                    sex TEXT NOT NULL,
                    backstory TEXT NOT NULL DEFAULT '',
                    pos_x REAL,
                    pos_y REAL,
                    pos_z REAL,
                    heading REAL,
                    created_at INTEGER NOT NULL,
                    last_played_at INTEGER NOT NULL DEFAULT 0,
                    play_time INTEGER NOT NULL DEFAULT 0
                )]],
                'CREATE INDEX IF NOT EXISTS idx_lcore_core_characters_account ON lcore_core_characters (account_id)',
            },
        },
    },

    onStart = function()
        LCore.RPC.register('characters:list', { stage = 'select' }, function(_, session)
            return ok(C.selectScreenData(session.accountId))
        end)

        LCore.RPC.register('characters:create', {
            stage = 'select', exclusive = true, rate = { max = 5, per = 60000 },
            schema = {
                firstName = { type = 'string', max = 64 },
                lastName = { type = 'string', max = 64 },
                age = { type = 'integer' },
                sex = { type = 'string', max = 32 },
                backstory = { type = 'string', max = 8000 },
            },
        }, function(_, session, p)
            local res = C.create(session.accountId, p)
            if not res.ok then return res end
            return ok({ character = publicCharacter(res.data), screen = C.selectScreenData(session.accountId) })
        end)

        LCore.RPC.register('characters:delete', {
            stage = 'select', exclusive = true, rate = { max = 5, per = 60000 },
            schema = { id = { type = 'integer' }, confirmName = { type = 'string', max = 80 } },
        }, function(_, session, p)
            local res = C.delete(session.accountId, p.id, p.confirmName)
            if not res.ok then return res end
            return ok({ screen = C.selectScreenData(session.accountId) })
        end)

        LCore.RPC.register('characters:select', {
            stage = 'select', exclusive = true, schema = { id = { type = 'integer' } },
        }, function(src, session, p)
            return C.select(src, session, p.id)
        end)

        LCore.RPC.register('characters:switch', { stage = 'playing', exclusive = true, rate = { max = 3, per = 30000 } },
            function(src, session)
                C.unload(src, session, 'switch')
                LCore.RPC.push(src, 'session:stage', { stage = 'select' })
                return ok()
            end)

        LCore.RPC.register('characters:position', {
            stage = 'playing', rate = { max = 4, per = 10000 },
            schema = {
                x = { type = 'number' }, y = { type = 'number' }, z = { type = 'number' },
                heading = { type = 'number', optional = true },
            },
        }, function(_, session, p)
            if not validPosition(p) then return err('invalid_position', 'Position out of range.') end
            session.lastPosition = { x = p.x, y = p.y, z = p.z, heading = (p.heading or 0.0) % 360 }
            return ok()
        end)

        LCore.Hooks.on('session:closing', function(src, session, reason)
            C.unload(src, session, reason)
        end, 10)

        -- Periodic save so a crash loses at most a few minutes of position/playtime.
        C._saving = true
        CreateThread(function()
            while C._saving do
                Wait(serverCfg().saveIntervalMinutes * 60000)
                if not C._saving then break end
                for _, s in ipairs(LCore.Sessions.playing()) do
                    local saved, e = pcall(C.save, s.src, s)
                    if not saved then LCore.Log.error('characters', 'autosave failed: %s', tostring(e)) end
                end
            end
        end)
    end,

    onStop = function()
        C._saving = false
    end,
})
