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

-- In VI:MP `exports` is a callable table (as in FiveM), so test for presence, not type.
if exports ~= nil then
    for name, fn in pairs(API) do
        local ok, e = pcall(exports, name, fn)
        if not ok then LCore.Log.error('api', 'export %s failed: %s', name, tostring(e)) end
    end
else
    LCore.Log.warn('api', 'exports is unavailable; cross-resource API disabled')
end
