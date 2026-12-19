-- Characters: creation, selection, spawning, position persistence and deletion. Owns
-- lcore_core_characters and lcore_core_character_attributes.
--
-- Ported from Dashing's dashing_characters (used with his permission): nationality, height and
-- weight, short and long descriptions, attributes, staff approval of new characters,
-- /changechar, /examine, per-character data for other resources (meta), a session id per
-- loaded character, saved health, and the staff identity API (for lcore-admin).
--
-- Hooks emitted:
--   character:beforeCreate (accountId, input)    veto with `return false, reason`
--   character:creating     (character)           inside the create transaction
--   character:created      (character)           after commit
--   character:reviewed     (character, status, note, actor)   approved or denied by staff
--   character:loaded       (src, character)
--   character:spawn        filter (spawn, src, character)  return the client's spawn message with fields added
--   character:summary      filter (summary, characterId)   return the select-screen card with fields added
--   character:unloading    (src, character, reason)   before the final save: save your own data
--   character:unloaded     (src, character, reason)
--   character:updated      (characterId, changed, actor)   identity changed by staff
--   character:metaChanged  (src, characterId, key, value, old, actor)   src nil when offline
--   character:deleting     (character)           inside the delete transaction
--   character:deleted      (characterId, accountId)

local DB, U, V = LCore.DB, LCore.Util, LCore.Validate
local ok, err = LCore.ok, LCore.err

local C = {}
LCore.Characters = C

local function coreCfg() return LCore.Config.Core.characters end
local function serverCfg() return LCore.Config.Server end
local function metaCfg() return serverCfg().characterMeta end
local function coreLife() return LCore.Config.Core.life or {} end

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
        nationality = row.nationality,
        height = U.toInteger(row.height_cm),
        weight = U.toInteger(row.weight_kg),
        shortDescription = row.short_desc or '',
        longDescription = row.long_desc or '',
        backstory = row.backstory or '',
        status = row.status or 'active',
        reviewNote = row.review_note,
        health = U.toInteger(row.health),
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
        age = ch.age, sex = ch.sex, nationality = ch.nationality, height = ch.height, weight = ch.weight,
        shortDescription = ch.shortDescription, longDescription = ch.longDescription, backstory = ch.backstory,
        status = ch.status, reviewNote = ch.reviewNote,
        createdAt = ch.createdAt, lastPlayedAt = ch.lastPlayedAt, playTime = ch.playTime,
    }
end
C.publicCharacter = publicCharacter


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

function C.attributes(characterId, visibleOnly)
    local rows = DB.select('SELECT kind, location, text, visible FROM lcore_core_character_attributes WHERE character_id = ? ORDER BY id',
        { U.toInteger(characterId) })
    local out = {}
    for _, r in ipairs(rows) do
        local visible = U.toInteger(r.visible) == 1
        if visible or not visibleOnly then
            out[#out + 1] = { kind = r.kind, location = r.location or '', text = r.text, visible = visible }
        end
    end
    return out
end

function C.listForAccount(accountId)
    local rows = DB.select('SELECT * FROM lcore_core_characters WHERE account_id = ? ORDER BY last_played_at DESC, id ASC', { accountId })
    local list = {}
    for _, row in ipairs(rows) do
        local ch = fromRow(row)
        -- Other modules add fields to the select cards (cash, job, ...) with this filter.
        list[#list + 1] = LCore.Hooks.filter('character:summary', publicCharacter(ch), ch.id)
    end
    return list
end

function C.selectScreenData(accountId)
    local list = C.listForAccount(accountId)
    local max = coreCfg().maxPerAccount
    return { characters = list, max = max, canCreate = #list < max, allowDelete = coreCfg().allowDelete, approval = coreCfg().approval == true }
end

-- The select screen of everyone on that account who is looking at it.
local function refreshSelect(accountId)
    for _, s in ipairs(LCore.Sessions.all()) do
        if s.accountId == accountId and s.stage == 'select' then
            LCore.RPC.push(s.src, 'characters:refresh', C.selectScreenData(accountId))
        end
    end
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
    local status = coreCfg().approval and 'pending' or 'active'
    return DB.atomic(function()
        local id = DB.insertRow('lcore_core_characters', {
            account_id = accountId, first_name = c.firstName, last_name = c.lastName, full_name_lower = c.key,
            age = c.age, sex = c.sex, nationality = c.nationality, height_cm = c.height, weight_kg = c.weight,
            short_desc = c.shortDescription, long_desc = c.longDescription, backstory = c.backstory,
            status = status, created_at = U.now(),
        })
        for _, a in ipairs(c.attributes or {}) do
            DB.insertRow('lcore_core_character_attributes', {
                character_id = id, kind = a.kind, location = a.location, text = a.text, visible = a.visible and 1 or 0,
            })
        end
        local character = C.get(id)
        LCore.Hooks.run('character:creating', character)
        DB.afterCommit(function()
            LCore.Log.info('characters', 'account #%d created character #%d %s (%s)', accountId, id, character.fullName, status)
            if LCore.Logs then LCore.Logs.add('characters:create', nil, { account = accountId, character = id, name = character.fullName, status = status }) end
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
        DB.exec('DELETE FROM lcore_core_character_attributes WHERE character_id = ?', { ch.id })
        DB.exec('DELETE FROM lcore_core_characters WHERE id = ?', { ch.id })
        DB.afterCommit(function()
            LCore.Log.info('characters', 'account #%d deleted character #%d %s', accountId, ch.id, ch.fullName)
            if LCore.Logs then LCore.Logs.add('characters:delete', nil, { account = accountId, character = ch.id, name = ch.fullName }) end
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

-- Per-character data (meta) ---------------------------------------------------------------
--
-- Other resources keep small per-character values here instead of a table of their own:
--   registerMeta('res.key', { default = ..., client = true })   client: sent to the player
--   getMeta(src, key) / setMeta(src, key, value)                 a playing character
--   getMetaByCharacter(id, key) / setMetaByCharacter(id, key, value)   online or not
-- Keys are 'resource.name'. Values are JSON; the whole store is capped (config characterMeta).
-- Writes are saved shortly after (debounced) and on every character save.

local metaRegistry, metaWarned = {}, {}

local function validKey(key)
    return type(key) == 'string' and #key <= 64 and key:match('^[%w_%-]+%.[%w_.%-]+$') ~= nil
end

local function decodeMeta(text)
    if type(text) ~= 'string' or text == '' then return {} end
    local good, t = pcall(json.decode, text)
    return good and type(t) == 'table' and t or {}
end

local function encodeMeta(t)
    if next(t) == nil then return nil end
    return json.encode(t)
end

local function metaValue(store, key)
    local v = store[key]
    if v == nil and metaRegistry[key] then v = metaRegistry[key].default end
    return U.deepCopy(v)
end

local function metaCheck(key, value, store)
    if not validKey(key) then return false, 'invalid_key' end
    if not metaRegistry[key] and not metaWarned[key] and metaCfg().warnUnregistered then
        metaWarned[key] = true
        LCore.Log.warn('characters', 'meta key %s is not registered (registerMeta); it works, but has no default', key)
    end
    if value ~= nil then
        local good, text = pcall(json.encode, { value })
        if not good then return false, 'invalid_value' end
        if #text > metaCfg().maxValueBytes then return false, 'too_large' end
    end
    local was = store[key]
    store[key] = value
    local good, text = pcall(json.encode, store)
    store[key] = was
    if not good or #text > metaCfg().maxBytes then return false, 'too_large' end
    return true
end

local function metaClientView(store)
    local out = {}
    for key, r in pairs(metaRegistry) do
        if r.client then out[key] = metaValue(store, key) end
    end
    return out
end

local function flushMeta(src, characterId, sessionId)
    local s = LCore.Sessions.get(src)
    if not s or not s.character or s.character.id ~= characterId or s.characterSession ~= sessionId or not s.metaDirty then return end
    s.metaDirty = false
    DB.exec('UPDATE lcore_core_characters SET meta = ? WHERE id = ?', { encodeMeta(s.meta), characterId })
end

function C.registerMeta(key, opts, owner)
    if not validKey(key) then return false, 'invalid_key' end
    opts = type(opts) == 'table' and opts or {}
    metaRegistry[key] = { default = U.deepCopy(opts.default), client = opts.client == true, owner = owner }
    return true
end

function C.unregisterMetaOwner(owner)
    for key, r in pairs(metaRegistry) do
        if r.owner == owner then metaRegistry[key] = nil end
    end
end

local function playingSession(src)
    local s = LCore.Sessions.get(tonumber(src))
    if s and s.character then return s end
end

function C.getMeta(src, key)
    local s = playingSession(src)
    if not s then return nil end
    if key == nil then
        local out = {}
        for k in pairs(metaRegistry) do out[k] = metaValue(s.meta, k) end
        for k, v in pairs(s.meta) do out[k] = U.deepCopy(v) end
        return out
    end
    return metaValue(s.meta, key)
end

function C.setMeta(src, key, value, actor)
    local s = playingSession(src)
    if not s then return false, 'not_playing' end
    local good, why = metaCheck(key, value, s.meta)
    if not good then return false, why end
    local old = s.meta[key]
    s.meta[key] = U.deepCopy(value)
    s.metaDirty = true
    local id, sid = s.character.id, s.characterSession
    LCore.Timers.debounce('meta:' .. id, metaCfg().flushMs, flushMeta, s.src, id, sid)
    if metaRegistry[key] and metaRegistry[key].client then
        LCore.RPC.push(s.src, 'character:meta', { key = key, value = metaValue(s.meta, key) })
    end
    LCore.Hooks.emit('character:metaChanged', s.src, id, key, U.deepCopy(value), old, actor)
    return true
end

function C.getMetaByCharacter(characterId, key)
    local s = LCore.Sessions.findByCharacter(U.toInteger(characterId))
    if s then return C.getMeta(s.src, key) end
    local text = DB.value('SELECT meta FROM lcore_core_characters WHERE id = ?', { U.toInteger(characterId) }, 'meta')
    local store = decodeMeta(text)
    if key == nil then return store end
    return metaValue(store, key)
end

function C.setMetaByCharacter(characterId, key, value, actor)
    local id = U.toInteger(characterId)
    local s = LCore.Sessions.findByCharacter(id)
    if s then return C.setMeta(s.src, key, value, actor) end
    if not C.exists(id) then return false, 'not_found' end
    local store = decodeMeta(DB.value('SELECT meta FROM lcore_core_characters WHERE id = ?', { id }, 'meta'))
    local good, why = metaCheck(key, value, store)
    if not good then return false, why end
    local old = store[key]
    store[key] = U.deepCopy(value)
    DB.exec('UPDATE lcore_core_characters SET meta = ? WHERE id = ?', { encodeMeta(store), id })
    LCore.Hooks.emit('character:metaChanged', nil, id, key, U.deepCopy(value), old, actor)
    return true
end

-- Sessions ---------------------------------------------------------------------------------
--
-- Each loaded character gets a new session id. A resource that does something slow for a
-- character checks isSessionActive(src, id) afterwards, so it never acts on the next one.

local sessionSeq = 0

function C.sessionOf(src)
    local s = playingSession(src)
    return s and s.characterSession or nil
end

function C.isSessionActive(src, sessionId)
    local s = playingSession(src)
    return s ~= nil and sessionId ~= nil and s.characterSession == sessionId and not s.switching
end

-- Saving -----------------------------------------------------------------------------------

function C.save(src, session)
    local ch = session.character
    if not ch then return end
    local now = U.now()
    local played = math.max(0, now - (session.characterLoadedAt or now))
    session.characterLoadedAt = now
    DB.exec('UPDATE lcore_core_characters SET play_time = play_time + ? WHERE id = ?', { played, ch.id })
    local set = { last_played_at = now }
    local pos = C.positionOf(src)
    if pos then set.pos_x, set.pos_y, set.pos_z, set.heading = pos.x, pos.y, pos.z, pos.heading or 0.0 end
    if session.health then set.health = session.health end
    if session.metaDirty then
        session.metaDirty = false
        local text = encodeMeta(session.meta)
        if text then set.meta = text end
        DB.updateRow('lcore_core_characters', set, { id = ch.id }, text == nil and { 'meta' } or nil)
    else
        DB.updateRow('lcore_core_characters', set, { id = ch.id })
    end
end

C.select = LCore.guard('characters', function(src, session, characterId)
    local ch = C.get(characterId)
    if not ch or ch.accountId ~= session.accountId then
        return err('not_found', 'Character not found.')
    end
    if ch.status == 'pending' then
        return err('pending', 'That character is waiting for staff approval.')
    elseif ch.status ~= 'active' then
        return err('not_playable', 'That character cannot be played.' .. (ch.reviewNote and (' ' .. ch.reviewNote) or ''))
    end
    local other = LCore.Sessions.findByCharacter(ch.id)
    if other and other ~= session then
        return err('in_use', 'That character is currently in use.')
    end
    sessionSeq = sessionSeq + 1
    session.character = ch
    session.characterSession = sessionSeq
    session.characterLoadedAt = U.now()
    session.lastPosition = ch.position
    session.health = ch.health
    session.meta = decodeMeta(DB.value('SELECT meta FROM lcore_core_characters WHERE id = ?', { ch.id }, 'meta'))
    session.metaDirty = false
    LCore.Sessions.setStage(session, 'playing')
    DB.exec('UPDATE lcore_core_characters SET last_played_at = ? WHERE id = ?', { U.now(), ch.id })

    LCore.Platform.setBucket(src, serverCfg().spawn.bucket or 0)
    LCore.Platform.setDisplayName(src, ch.fullName)
    LCore.Platform.setState(src, 'lcore:character', { id = ch.id, name = ch.fullName, session = sessionSeq })
    if LCore.Players then LCore.Players.allowTeleport(src, 20000) end
    LCore.Log.info('characters', '%s (%d) is now playing #%d %s', session.name, src, ch.id, ch.fullName)
    if LCore.Logs then LCore.Logs.add('characters:login', src, { character = ch.id, name = ch.fullName }) end

    LCore.Hooks.emit('character:loaded', src, ch)
    LCore.RPC.push(src, 'hud:update', { name = ch.fullName })
    local spawn = {
        position = ch.position or C.spawnPoint(),
        model = serverCfg().models[ch.sex],
        character = publicCharacter(ch),
        session = sessionSeq,
        health = coreLife().saveHealth and ch.health or nil,
        meta = metaClientView(session.meta),
    }
    -- Modules may add to what the client gets (appearance adds the look, life the state).
    spawn = LCore.Hooks.filter('character:spawn', spawn, src, ch)
    LCore.RPC.push(src, 'character:spawn', spawn)
    return ok(publicCharacter(ch))
end)

-- Saves and detaches the active character. `reason` is 'switch', 'dropped' or 'resource_stop'.
function C.unload(src, session, reason)
    local ch = session.character
    if not ch then return end
    if LCore.Actions then pcall(LCore.Actions.cancel, src, 'unload') end
    LCore.Hooks.emit('character:unloading', src, ch, reason)
    local saved, e = pcall(C.save, src, session)
    if not saved then LCore.Log.error('characters', 'saving #%d failed: %s', ch.id, tostring(e)) end
    LCore.Hooks.emit('character:unloaded', src, ch, reason)
    session.character = nil
    session.characterSession = nil
    session.lastPosition = nil
    session.health = nil
    session.meta, session.metaDirty = nil, nil
    if reason == 'switch' then
        LCore.Platform.setDisplayName(src, '')
        LCore.Platform.setState(src, 'lcore:character', nil)
        LCore.Sessions.isolate(src)
        LCore.Sessions.setStage(session, 'select')
    end
end

-- Back to character select (/changechar, the settings panel, or another resource).
function C.change(src)
    local session = LCore.Sessions.get(tonumber(src))
    if not session or not session.character or session.switching then return false end
    session.switching = true
    LCore.RPC.push(src, 'character:switching', {})
    local done, e = pcall(C.unload, src, session, 'switch')
    session.switching = nil
    if not done then LCore.Log.error('characters', 'change for %d failed: %s', src, tostring(e)) end
    LCore.RPC.push(src, 'session:stage', { stage = 'select' })
    return true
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

-- Staff review --------------------------------------------------------------------------

function C.pending()
    local rows = DB.select("SELECT id, account_id, first_name, last_name, created_at FROM lcore_core_characters WHERE status = 'pending' ORDER BY id")
    local out = {}
    for _, r in ipairs(rows) do
        out[#out + 1] = { id = U.toInteger(r.id), accountId = U.toInteger(r.account_id),
            name = r.first_name .. ' ' .. r.last_name, createdAt = U.toInteger(r.created_at) or 0 }
    end
    return out
end

-- status 'active' (approve) or 'denied'.
function C.review(characterId, status, note, actor)
    local ch = C.get(characterId)
    if not ch or ch.status ~= 'pending' then return err('not_found', 'No pending character with that id.') end
    if status ~= 'active' and status ~= 'denied' then return err('invalid_status', 'Approve or deny.') end
    DB.updateRow('lcore_core_characters', { status = status, review_note = note }, { id = ch.id }, note == nil and { 'review_note' } or nil)
    local done = status == 'active' and 'approved' or 'denied'
    LCore.Log.info('characters', '#%d %s %s by %s', ch.id, ch.fullName, done, tostring(actor))
    if LCore.Logs then LCore.Logs.add(status == 'active' and 'characters:approve' or 'characters:deny', actor, { character = ch.id, name = ch.fullName, account = ch.accountId, note = note }) end
    for _, s in ipairs(LCore.Sessions.all()) do
        if s.accountId == ch.accountId then
            LCore.Notify.tip(s.src, ('%s was %s'):format(ch.fullName, done), status == 'active' and 'add' or 'error')
        end
    end
    refreshSelect(ch.accountId)
    LCore.Hooks.emit('character:reviewed', C.get(ch.id), status, note, actor)
    return ok({ id = ch.id, name = ch.fullName, status = status })
end

-- Staff identity API (from Dashing's GetIdentityFields / GetIdentity / UpdateIdentity) -----
--
-- The fields staff may edit, with their limits, for a form. lcore-admin builds its editor
-- from this list, so a field switched off in config is simply not offered.

local IDENTITY = {
    { key = 'firstName', label = 'First name', column = 'first_name', type = 'text' },
    { key = 'lastName', label = 'Last name', column = 'last_name', type = 'text' },
    { key = 'age', label = 'Age', column = 'age', type = 'number' },
    { key = 'sex', label = 'Sex', column = 'sex', type = 'choice' },
    { key = 'nationality', label = 'Nationality', column = 'nationality', type = 'choice' },
    { key = 'height', label = 'Height', column = 'height_cm', type = 'number' },
    { key = 'weight', label = 'Weight', column = 'weight_kg', type = 'number' },
    { key = 'shortDescription', label = 'Short description', column = 'short_desc', type = 'text' },
    { key = 'longDescription', label = 'Description', column = 'long_desc', type = 'longtext' },
    { key = 'backstory', label = 'Backstory', column = 'backstory', type = 'longtext' },
}

local function partOn(part) return type(part) == 'table' and part.enabled ~= false end

function C.identityFields()
    local cc, vr = coreCfg(), LCore.Config.Core.validation
    local out = {}
    for _, f in ipairs(IDENTITY) do
        local e = { key = f.key, label = f.label, type = f.type }
        local on = true
        if f.key == 'firstName' or f.key == 'lastName' then
            e.min, e.max = vr.namePart.min, vr.namePart.max
        elseif f.key == 'age' then
            e.min, e.max = vr.age.min, vr.age.max
        elseif f.key == 'sex' then
            e.choices = {}
            for _, s in ipairs(cc.sexes) do e.choices[#e.choices + 1] = s.id end
        elseif f.key == 'nationality' then
            on = partOn(cc.nationality)
            e.choices = cc.nationality.options
        elseif f.key == 'height' or f.key == 'weight' then
            on = partOn(cc[f.key])
            e.min, e.max, e.unit = cc[f.key].min, cc[f.key].max, cc[f.key].unit
        elseif f.key == 'shortDescription' or f.key == 'longDescription' then
            on = partOn(cc[f.key])
            e.min, e.max = 0, cc[f.key].max
        elseif f.key == 'backstory' then
            e.min, e.max = vr.backstory.min, vr.backstory.max
        end
        if on then out[#out + 1] = e end
    end
    return out
end

local function identityOf(ch)
    local out = { characterId = ch.id, accountId = ch.accountId, status = ch.status }
    local s = LCore.Sessions.findByCharacter(ch.id)
    out.online = s and s.src or nil
    for _, f in ipairs(C.identityFields()) do out[f.key] = ch[f.key] end
    out.attributes = C.attributes(ch.id)
    return out
end

function C.identity(characterId)
    local ch = C.get(characterId)
    return ch and identityOf(ch) or nil
end

local function validateField(key, value)
    if key == 'firstName' then return V.namePart(value, 'First name', 'firstName') end
    if key == 'lastName' then return V.namePart(value, 'Last name', 'lastName') end
    if key == 'age' then return V.age(value) end
    if key == 'sex' then return V.sex(value) end
    if key == 'nationality' then return V.nationality(value) end
    if key == 'height' or key == 'weight' then return V.measure(key, value) end
    if key == 'shortDescription' or key == 'longDescription' then return V.description(key, value) end
    if key == 'backstory' then return V.backstory(value) end
    return err('unknown_field', ('There is no field called %s.'):format(tostring(key)))
end

local function joinLabels(list)
    if #list <= 1 then return list[1] or '' end
    return table.concat(list, ', ', 1, #list - 1) .. ' and ' .. list[#list]
end

-- changes: { key = value } for keys from identityFields(). actor: the staff member's src.
function C.updateIdentity(characterId, changes, actor)
    local ch = C.get(characterId)
    if not ch then return err('not_found', 'That character does not exist.') end
    if type(changes) ~= 'table' or next(changes) == nil then return err('nothing', 'Nothing to change.') end
    local allowed = {}
    for _, f in ipairs(C.identityFields()) do allowed[f.key] = true end
    local new = {}
    for key, value in pairs(changes) do
        if not allowed[key] then return err('unknown_field', ('%s cannot be changed here.'):format(tostring(key))) end
        local r = validateField(key, value)
        if not r.ok then return r end
        new[key] = r.data
    end
    local first, last = new.firstName or ch.firstName, new.lastName or ch.lastName
    local name = V.characterName(first, last)
    if not name.ok then return name end
    if name.data.key ~= ch.fullName:lower() and DB.single('SELECT id FROM lcore_core_characters WHERE full_name_lower = ? AND id <> ?', { name.data.key, ch.id }) then
        return err('name_taken', 'A character with that name already exists.')
    end
    local set, changed, labels = {}, {}, {}
    for _, f in ipairs(IDENTITY) do
        local v = new[f.key]
        if v ~= nil and v ~= ch[f.key] then
            set[f.column] = v
            changed[f.key] = { from = ch[f.key], to = v }
            labels[#labels + 1] = f.label:lower()
        end
    end
    if not next(set) then return ok({ changed = {}, message = 'Nothing changed.' }) end
    if changed.firstName or changed.lastName then set.full_name_lower = name.data.key end
    DB.updateRow('lcore_core_characters', set, { id = ch.id })
    local fresh = C.get(ch.id)
    local what = joinLabels(labels)
    local s = LCore.Sessions.findByCharacter(ch.id)
    if s then
        s.character = fresh
        if changed.firstName or changed.lastName then
            LCore.Platform.setDisplayName(s.src, fresh.fullName)
            LCore.Platform.setState(s.src, 'lcore:character', { id = fresh.id, name = fresh.fullName, session = s.characterSession })
            LCore.RPC.push(s.src, 'hud:update', { name = fresh.fullName })
        end
        LCore.RPC.push(s.src, 'character:updated', { character = publicCharacter(fresh), changed = changed })
        LCore.Notify.tip(s.src, ('A staff member updated your %s.'):format(what), 'info')
    else
        refreshSelect(ch.accountId)
    end
    if LCore.Logs then LCore.Logs.add('characters:edit', actor, { character = ch.id, changed = changed }) end
    LCore.Hooks.emit('character:updated', ch.id, changed, actor)
    return ok({ changed = changed, message = ('Updated %s.'):format(what) })
end

-- /examine ------------------------------------------------------------------------------

function C.examineText(ch)
    local bits = {}
    if ch.age then bits[#bits + 1] = ('looks about %d'):format(U.round(ch.age / 5) * 5) end
    if ch.sex then
        for _, s in ipairs(coreCfg().sexes) do
            if s.id == ch.sex then bits[#bits + 1] = s.label:lower() end
        end
    end
    if partOn(coreCfg().height) and ch.height then bits[#bits + 1] = ('%d %s'):format(ch.height, coreCfg().height.unit) end
    if partOn(coreCfg().weight) and ch.weight then bits[#bits + 1] = ('%d %s'):format(ch.weight, coreCfg().weight.unit) end
    local lines = {}
    if #bits > 0 then lines[#lines + 1] = (table.concat(bits, ', '):gsub('^%l', string.upper)) end
    if ch.shortDescription ~= '' then lines[#lines + 1] = ch.shortDescription end
    for _, a in ipairs(C.attributes(ch.id, true)) do
        lines[#lines + 1] = ('%s%s: %s'):format(a.kind, a.location ~= '' and (' (' .. a.location .. ')') or '', a.text)
    end
    if #lines == 0 then lines[1] = 'Nothing stands out about them.' end
    return table.concat(lines, '\n')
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
        {
            version = 2,
            name = 'identity_descriptions_approval_meta',
            up = {
                'ALTER TABLE lcore_core_characters ADD COLUMN nationality VARCHAR(48) NULL',
                'ALTER TABLE lcore_core_characters ADD COLUMN height_cm INTEGER NULL',
                'ALTER TABLE lcore_core_characters ADD COLUMN weight_kg INTEGER NULL',
                'ALTER TABLE lcore_core_characters ADD COLUMN short_desc VARCHAR(255) NULL',
                'ALTER TABLE lcore_core_characters ADD COLUMN long_desc TEXT NULL',
                "ALTER TABLE lcore_core_characters ADD COLUMN status VARCHAR(12) NOT NULL DEFAULT 'active'",
                'ALTER TABLE lcore_core_characters ADD COLUMN review_note VARCHAR(255) NULL',
                'ALTER TABLE lcore_core_characters ADD COLUMN health INTEGER NULL',
                'ALTER TABLE lcore_core_characters ADD COLUMN meta TEXT NULL',
                [[CREATE TABLE IF NOT EXISTS lcore_core_character_attributes (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    character_id INTEGER NOT NULL,
                    kind VARCHAR(24) NOT NULL,
                    location VARCHAR(48) NULL,
                    text VARCHAR(255) NOT NULL,
                    visible INTEGER NOT NULL DEFAULT 1
                )]],
                'CREATE INDEX idx_lcore_core_character_attributes_char ON lcore_core_character_attributes (character_id)',
                'CREATE INDEX idx_lcore_core_characters_status ON lcore_core_characters (status)',
            },
        },
    },

    onStart = function()
        local cc = coreCfg()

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
                nationality = { type = 'string', max = 64, optional = true },
                height = { type = 'integer', optional = true },
                weight = { type = 'integer', optional = true },
                shortDescription = { type = 'string', max = 1000, optional = true },
                longDescription = { type = 'string', max = 8000, optional = true },
                attributes = { type = 'list', max = 50, optional = true },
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
            function(src)
                C.change(src)
                return ok()
            end)

        LCore.RPC.register('characters:position', {
            stage = 'playing', rate = { max = 4, per = 10000 },
            schema = {
                x = { type = 'number' }, y = { type = 'number' }, z = { type = 'number' },
                heading = { type = 'number', optional = true },
                health = { type = 'integer', optional = true },
            },
        }, function(src, session, p)
            if not validPosition(p) then return err('invalid_position', 'Position out of range.') end
            session.lastPosition = { x = p.x, y = p.y, z = p.z, heading = (p.heading or 0.0) % 360 }
            -- Health is only kept while alive (the life module clears it otherwise).
            if p.health and coreLife().saveHealth and LCore.Hooks.filter('character:keepHealth', true, src) == true then
                session.health = math.max(0, math.min(100000, p.health))
            end
            return ok()
        end)

        if cc.changeCommand then
            LCore.Commands.register(cc.changeCommand, {
                console = false, stage = 'playing', throttle = (cc.changeCooldownSeconds or 10) * 1000,
                help = 'Save and go back to character select',
            }, function(src)
                if not C.change(src) then return "You can't change character right now." end
            end)
        end

        if cc.examine and cc.examine.enabled ~= false then
            LCore.Commands.register(cc.examine.command or 'examine', {
                console = false, stage = 'playing', act = 'examine', throttle = 1000,
                args = { { name = 'player', type = 'player' } },
                help = "Read a nearby character's description",
            }, function(src, args)
                local target = playingSession(args.player)
                if not target then return 'They are not playing a character.' end
                if args.player ~= src and not LCore.Players.inRange(src, args.player, cc.examine.range or 5.0) then
                    return 'They are too far away.'
                end
                LCore.Notify.feed(src, C.examineText(C.get(target.character.id)), target.character.fullName, 12000)
            end)
        end

        LCore.Commands.register('charpending', { perm = 'characters.approve', help = 'Characters waiting for approval' }, function()
            local list = C.pending()
            if #list == 0 then return 'No characters are waiting for review.' end
            local lines = { 'Waiting for review:' }
            for _, r in ipairs(list) do
                lines[#lines + 1] = ('#%d %s (account %d, %s)'):format(r.id, r.name, r.accountId, os.date('%Y-%m-%d %H:%M', r.createdAt))
            end
            return table.concat(lines, '\n')
        end)

        LCore.Commands.register('charapprove', {
            perm = 'characters.approve', args = { { name = 'id', type = 'integer', min = 1 } }, help = 'Approve a character',
        }, function(src, args)
            local r = C.review(args.id, 'active', nil, src)
            return r.ok and ('%s approved.'):format(r.data.name) or r.message
        end)

        LCore.Commands.register('chardeny', {
            perm = 'characters.approve',
            args = { { name = 'id', type = 'integer', min = 1 }, { name = 'reason', type = 'rest', optional = true, default = 'No reason given', max = 255 } },
            help = 'Deny a character, with a reason',
        }, function(src, args)
            local r = C.review(args.id, 'denied', args.reason, src)
            return r.ok and ('%s denied.'):format(r.data.name) or r.message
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
