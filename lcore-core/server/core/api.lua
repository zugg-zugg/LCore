-- Public API for other resources via VI:MP exports, e.g.
--   local res = exports['lcore-core']:addMoney(characterId, 'bank', 100, 'housing:rent_refund')
--   exports['lcore-core']:registerModule({ name = 'housing', dependsOn = { 'economy' }, migrations = {...} })
-- Everything returns plain data or { ok, data | error, message }.
-- Inside this resource, use the LCore.* tables directly.

local Sessions = LCore.Sessions
local U = LCore.Util

LCore.API = {}
local API = LCore.API

function API.getSession(src)
    local s = Sessions.get(tonumber(src))
    return s and Sessions.publicView(s) or nil
end

function API.getCharacter(src)
    local s = Sessions.get(tonumber(src))
    return s and s.character and LCore.Characters.publicCharacter(s.character) or nil
end

function API.getCharacterId(src) return Sessions.characterId(tonumber(src)) end

function API.getPlayerByCharacterId(characterId)
    local s = Sessions.findByCharacter(U.toInteger(characterId))
    return s and s.src or nil
end

function API.getBalance(characterId) return LCore.Economy.getBalance(characterId) end
function API.addMoney(characterId, account, amount, reason) return LCore.Economy.addMoney(characterId, account, amount, reason) end
function API.removeMoney(characterId, account, amount, reason) return LCore.Economy.removeMoney(characterId, account, amount, reason) end
function API.transfer(fromId, toId, amount, reason, fromAccount, toAccount)
    return LCore.Economy.transfer(fromId, toId, amount, reason, fromAccount, toAccount)
end

function API.addItem(characterId, item, count, reason) return LCore.Inventory.addItem(characterId, item, count, reason) end
function API.removeItem(characterId, item, count, reason) return LCore.Inventory.removeItem(characterId, item, count, reason) end
function API.getItemCount(characterId, item) return LCore.Inventory.getCount(characterId, item) end
function API.getInventory(characterId) return LCore.Inventory.getInventory(characterId) end

function API.getJob(characterId) return LCore.Jobs.getJob(characterId) end
function API.setJob(characterId, job, grade, reason) return LCore.Jobs.setJob(characterId, job, grade, reason) end
function API.setDuty(src, onDuty) return LCore.Jobs.setDuty(tonumber(src), onDuty) end

function API.hasPermission(src, object) return LCore.Permissions.has(tonumber(src), object) end
function API.notify(src, message, kind) LCore.RPC.notify(tonumber(src), tostring(message), kind) end
function API.getVersion() return LCore.version end

local function invoker()
    if type(GetInvokingResource) == 'function' then return GetInvokingResource() end
    return nil
end

-- Hook handlers, modules and RPCs registered by another resource are removed when it stops.
function API.on(name, fn) return LCore.Hooks.on(name, fn, 50, invoker()) end
function API.off(id) return LCore.Hooks.off(id) end

function API.registerModule(def)
    if type(def) ~= 'table' then return LCore.err('invalid_module', 'module definition must be a table') end
    def.owner = invoker()
    return LCore.Modules.register(def)
end

function API.registerRpc(name, opts, fn)
    opts = opts or {}
    opts.owner = invoker()
    LCore.RPC.register(name, opts, fn)
    return LCore.ok()
end

-- In VI:MP `exports` is a callable table (as in FiveM), so test for presence, not type.
if exports ~= nil then
    for name, fn in pairs(API) do
        local ok, e = pcall(exports, name, fn)
        if not ok then LCore.Log.error('api', 'export %s failed: %s', name, tostring(e)) end
    end
else
    LCore.Log.warn('api', 'exports is unavailable; cross-resource API disabled')
end
