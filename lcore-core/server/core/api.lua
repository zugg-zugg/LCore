-- Public API for the other lcore-* resources (and any other resource) through VI:MP exports:
--   exports['lcore-core']:getCharacterId(src)
--   exports['lcore-core']:on('character:loaded', function(src, character) ... end)
-- Feature APIs live in their own resource: exports['lcore-economy']:addMoney(...), and so on.
--
-- Everything returns plain data or { ok, data | error, message }. Tables are copies on the
-- other side. Handlers, RPCs and modules registered by another resource are removed when it
-- stops (see boot.lua). Inside this resource, use the LCore.* tables directly.

local Sessions = LCore.Sessions
local U = LCore.Util

LCore.API = {}
local API = LCore.API

local function invoker()
    if type(GetInvokingResource) == 'function' then return GetInvokingResource() end
    return nil
end

local function chars() return LCore.Characters end

-- Framework -------------------------------------------------------------------

function API.isReady() return LCore.ready == true end
function API.getVersion() return LCore.version end
function API.hasPermission(src, object) return LCore.Permissions.has(tonumber(src), object) end
function API.roleHasPermission(key, object) return LCore.Permissions.roleHas(key, object) end
function API.notify(src, message, kind) LCore.RPC.notify(tonumber(src), tostring(message), kind) end

-- Sessions and characters ------------------------------------------------------

function API.getSession(src)
    local s = Sessions.get(tonumber(src))
    return s and Sessions.publicView(s) or nil
end

function API.listSessions()
    local out = {}
    for _, s in ipairs(Sessions.all()) do out[#out + 1] = Sessions.publicView(s) end
    return out
end

function API.listPlaying()
    local out = {}
    for _, s in ipairs(Sessions.playing()) do out[#out + 1] = Sessions.publicView(s) end
    return out
end

function API.getCharacter(src)
    local s = Sessions.get(tonumber(src))
    return s and s.character and chars().publicCharacter(s.character) or nil
end

function API.getCharacterId(src) return Sessions.characterId(tonumber(src)) end

function API.getPlayerByCharacterId(characterId)
    local s = Sessions.findByCharacter(U.toInteger(characterId))
    return s and s.src or nil
end

function API.isolatePlayer(src) Sessions.isolate(tonumber(src)) end

function API.characterExists(characterId) return chars().exists(characterId) end

function API.getCharacterById(characterId)
    local ch = chars().get(characterId)
    if not ch then return nil end
    local out = chars().publicCharacter(ch)
    out.accountId = ch.accountId
    return out
end

function API.listCharacters(accountId) return chars().listForAccount(U.toInteger(accountId)) end
function API.distanceBetween(srcA, srcB) return chars().distanceBetween(tonumber(srcA), tonumber(srcB)) end
function API.distanceTo(src, point) return chars().distanceTo(tonumber(src), point) end

-- Accounts (staff tools) -------------------------------------------------------

function API.findAccount(username)
    local row = LCore.Accounts.findByUsername(username)
    return row and { id = U.toInteger(row.id), username = row.username } or nil
end

function API.setAccountPassword(accountId, password) return LCore.Accounts.setPassword(U.toInteger(accountId), password) end

function API.setAccountBanned(accountId, on)
    LCore.Accounts.setBanned(U.toInteger(accountId), on == true)
    return LCore.ok()
end

function API.unlockAccount(accountId)
    LCore.DB.exec('UPDATE lcore_core_accounts SET failed_attempts = 0, locked_until = 0 WHERE id = ?', { U.toInteger(accountId) })
    return LCore.ok()
end

-- Hooks --------------------------------------------------------------------------

function API.on(name, fn, priority) return LCore.Hooks.on(name, fn, priority or 50, invoker()) end
function API.off(id) return LCore.Hooks.off(id) end
function API.emit(name, ...) LCore.Hooks.emit(name, ...) end
function API.run(name, ...) LCore.Hooks.run(name, ...) end
function API.ask(name, ...) return LCore.Hooks.ask(name, ...) end
function API.filter(name, value, ...) return LCore.Hooks.filter(name, value, ...) end

-- RPC and modules ------------------------------------------------------------------

function API.registerRpc(name, opts, fn)
    opts = opts or {}
    opts.owner = invoker()
    LCore.RPC.register(name, opts, fn)
    return LCore.ok()
end

function API.unregisterRpc(name) LCore.RPC.unregister(name) end

-- A module running in another resource reports its state, so /lcore lists it and modules
-- that depend on it can check it with moduleState.
function API.reportModule(info)
    if type(info) ~= 'table' then return LCore.err('invalid_module', 'module report must be a table') end
    return LCore.Modules.report(info, invoker())
end

function API.moduleState(name) return LCore.Modules.state(name) end
function API.listModules() return LCore.Modules.list() end

-- Roles (config/server.lua roles) ------------------------------------------------------

function API.getRoles(src) return LCore.Permissions.roles(tonumber(src)) end
function API.hasRole(src, key) return LCore.Permissions.hasRole(tonumber(src), key) end
function API.getStaffLevel(src) return LCore.Permissions.staffLevel(tonumber(src)) end
function API.getStaffRole(src) return LCore.Permissions.staffRole(tonumber(src)) end
function API.listStaffRoles() return LCore.Permissions.listRoles() end

-- Can act, logs, errors ---------------------------------------------------------------------

function API.canAct(src, action, info) return LCore.canAct(tonumber(src), action, info) end

function API.log(category, src, data)
    return LCore.Logs.add(category, src, data, invoker() or LCore.resource)
end

function API.reportError(where, err, src)
    LCore.reportError(where, err, invoker() or LCore.resource, tonumber(src))
end

function API.recentLogs(filter) return LCore.Logs.recent(filter) end
function API.logsAfter(lastId, limit, filter) return LCore.Logs.after(lastId, limit, filter) end
function API.defineLog(category, policy) return LCore.Logs.define(category, policy) end

-- Players, timed actions, notifications ------------------------------------------------------

function API.getPlayerCoords(src) return LCore.Players.coords(src) end
function API.getDistance(a, b) return LCore.Players.distance(a, b) end
function API.isInRange(a, b, radius) return LCore.Players.inRange(a, b, radius) end
function API.getPlayersInRange(origin, radius, opts) return LCore.Players.near(origin, radius, opts) end
function API.resolvePlayer(input) return LCore.Platform.resolvePlayer(input) end
-- Per-character data (from Dashing's dashing_characters meta). Keys are 'resource.name'.
function API.registerMeta(key, opts) return chars().registerMeta(key, opts, invoker()) end
function API.getCharacterMeta(src, key) return chars().getMeta(tonumber(src), key) end
function API.setCharacterMeta(src, key, value) return chars().setMeta(tonumber(src), key, value, invoker()) end
function API.getMetaByCharacter(characterId, key) return chars().getMetaByCharacter(characterId, key) end
function API.setMetaByCharacter(characterId, key, value) return chars().setMetaByCharacter(characterId, key, value, invoker()) end

-- A new id each time a character is loaded; check it after slow work for that character.
function API.getCharacterSession(src) return chars().sessionOf(tonumber(src)) end
function API.isSessionActive(src, sessionId) return chars().isSessionActive(tonumber(src), sessionId) end
-- Back to character select, as /changechar does.
function API.changeCharacter(src) return chars().change(tonumber(src)) end

-- Staff identity editing (lcore-admin): the editable fields, a character's identity, a change.
function API.getIdentityFields() return chars().identityFields() end
function API.getIdentity(characterId) return chars().identity(characterId) end
function API.updateIdentity(characterId, changes, actor) return chars().updateIdentity(characterId, changes, actor) end
function API.listPendingCharacters() return chars().pending() end
function API.reviewCharacter(characterId, approve, note, actor)
    return chars().review(characterId, approve and 'active' or 'denied', note, actor)
end
function API.examineText(characterId)
    local ch = chars().get(characterId)
    return ch and chars().examineText(ch) or nil
end

-- Downed / dead (the life module; nil when it is switched off).
function API.getLifeState(src) return LCore.Life and LCore.Life.state(tonumber(src)) or nil end
function API.downPlayer(src, data) if LCore.Life then return LCore.Life.down(tonumber(src), data) end end
function API.killPlayer(src, data) if LCore.Life then return LCore.Life.kill(tonumber(src), data) end end
function API.revivePlayer(src, actor) if LCore.Life then return LCore.Life.revive(tonumber(src), actor) end end
function API.respawnPlayer(src, point) if LCore.Life then return LCore.Life.respawn(tonumber(src), nil, point) end end

function API.getIdentifier(src, kind) return LCore.Platform.getIdentifier(tonumber(src), kind) end
function API.allowTeleport(src, ms) return LCore.Players.allowTeleport(src, ms) end

function API.startAction(src, opts, cb) return LCore.Actions.start(src, opts, cb) end
function API.cancelAction(src, reason) return LCore.Actions.cancel(src, reason) end
function API.getAction(src) return LCore.Actions.get(src) end
function API.isBusy(src) return LCore.Actions.isBusy(src) end

-- Asks a player's client; cb(result) gets ok(data) or err (timeout, left, ...).
function API.askClient(src, name, payload, cb) return LCore.RPC.ask(src, name, payload, cb) end
function API.rpcFloodStats() return LCore.RPC.floodStats() end

-- In VI:MP `exports` is a callable table (as in FiveM), so test for presence, not type.
if exports ~= nil then
    for name, fn in pairs(API) do
        local ok, e = pcall(exports, name, fn)
        if not ok then LCore.Log.error('api', 'export %s failed: %s', name, tostring(e)) end
    end
else
    LCore.Log.warn('api', 'exports is unavailable; cross-resource API disabled')
end
