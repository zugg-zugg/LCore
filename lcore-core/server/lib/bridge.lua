-- LCore bridge for feature resources (lcore-economy, lcore-jobs, ...). Included from their
-- fxmanifest as '@lcore-core/server/lib/bridge.lua'. Gives a module the same LCore.Sessions,
-- LCore.Characters, LCore.Hooks and LCore.RPC it would have inside lcore-core, backed by
-- lcore-core's exports. lcore-core lists this file too, so it is shipped, but skips it.
--
-- Rules for code running through the bridge:
-- * What comes back is a copy. Change core state through a call (Hooks.filter, an export),
--   never by editing a returned table.
-- * Exports cannot wait. Nothing called from another resource (hook handlers, RPC handlers,
--   exports) may call Wait(); start a thread for slow work.
-- * Hook handlers and RPCs are removed by lcore-core when this resource stops, and set up
--   again by onStart when lcore-core restarts (server/lib/module.lua).

if LCore.isCore then return end

local U = LCore.Util

-- Calls another resource's exports lazily, so a missing resource fails at call time with a
-- clear error instead of at load. LCore.use('lcore-economy').addMoney(...)
function LCore.use(resource)
    return setmetatable({}, {
        __index = function(_, fn)
            return function(...)
                local res = exports[resource]
                return res[fn](res, ...)
            end
        end,
    })
end

local core = LCore.use('lcore-core')
LCore.core = core

-- Sessions ---------------------------------------------------------------------

local Sessions = {}
LCore.Sessions = Sessions

function Sessions.get(src) return core.getSession(src) end
function Sessions.all() return core.listSessions() end
function Sessions.playing() return core.listPlaying() end
function Sessions.characterId(src) return core.getCharacterId(src) end
function Sessions.isolate(src) core.isolatePlayer(src) end

function Sessions.findByCharacter(characterId)
    local src = core.getPlayerByCharacterId(characterId)
    return src and core.getSession(src) or nil
end

function Sessions.stageAllowed(required, current)
    if required == 'any' then return true end
    if type(required) == 'table' then return U.contains(required, current) end
    return required == current
end

-- Characters and accounts ------------------------------------------------------------

local Characters = {}
LCore.Characters = Characters

function Characters.exists(characterId) return core.characterExists(characterId) end
function Characters.get(characterId) return core.getCharacterById(characterId) end
function Characters.listForAccount(accountId) return core.listCharacters(accountId) end
function Characters.distanceTo(src, point) return core.distanceTo(src, point) end
function Characters.distanceBetween(srcA, srcB) return core.distanceBetween(srcA, srcB) end

local Accounts = {}
LCore.Accounts = Accounts

function Accounts.findByUsername(username) return core.findAccount(username) end
function Accounts.setPassword(accountId, password) return core.setAccountPassword(accountId, password) end
function Accounts.unlock(accountId) return core.unlockAccount(accountId) end
function Accounts.setBanned(accountId, on) return core.setAccountBanned(accountId, on) end

-- Hooks ------------------------------------------------------------------------------

local Hooks = {}
LCore.Hooks = Hooks

function Hooks.on(name, fn, priority) return core.on(name, fn, priority) end
function Hooks.off(id) return core.off(id) end
function Hooks.emit(name, ...) core.emit(name, ...) end
function Hooks.run(name, ...) core.run(name, ...) end
function Hooks.ask(name, ...) return core.ask(name, ...) end
function Hooks.filter(name, value, ...) return core.filter(name, value, ...) end

-- RPC: handlers register in lcore-core, which checks every request before calling them.
-- Pushes go straight to the client on lcore-core's channel.

local RPC = {}
LCore.RPC = RPC
RPC.NET_PUSH = 'lcore-core:push'

function RPC.register(name, opts, fn) return core.registerRpc(name, opts, fn) end
function RPC.unregister(name) core.unregisterRpc(name) end

function RPC.push(src, event, payload)
    TriggerClientEvent(RPC.NET_PUSH, src, event, payload)
end

function RPC.pushAll(event, payload)
    TriggerClientEvent(RPC.NET_PUSH, -1, event, payload)
end

function RPC.notify(src, message, kind)
    if src == 0 or src == nil then
        LCore.Log.info('notify', '%s', message)
        return
    end
    RPC.push(src, 'ui:notify', { message = message, kind = kind or 'info' })
end

function RPC.ask(src, name, payload, cb) return core.askClient(src, name, payload, cb) end

-- Can act, logs and errors (lcore-core keeps the table and the filters) --------------------------

function LCore.canAct(src, action, info) return core.canAct(src, action, info) end

LCore.Logs = {}
function LCore.Logs.add(category, src, data) return core.log(category, src, data) end
function LCore.Logs.recent(filter) return core.recentLogs(filter) end
function LCore.Logs.after(lastId, limit, filter) return core.logsAfter(lastId, limit, filter) end
function LCore.Logs.define(category, policy) return core.defineLog(category, policy) end
function LCore.reportError(where, err, src) pcall(core.reportError, where, err, src) end

-- Players and timed actions ----------------------------------------------------------------

LCore.Players = {}
function LCore.Players.coords(src) return core.getPlayerCoords(src) end
function LCore.Players.distance(a, b) return core.getDistance(a, b) end
function LCore.Players.inRange(a, b, radius) return core.isInRange(a, b, radius) end
function LCore.Players.near(origin, radius, opts) return core.getPlayersInRange(origin, radius, opts) end
function LCore.Players.allowTeleport(src, ms) return core.allowTeleport(src, ms) end

LCore.Actions = {}
function LCore.Actions.start(src, opts, cb) return core.startAction(src, opts, cb) end
function LCore.Actions.cancel(src, reason) return core.cancelAction(src, reason) end
function LCore.Actions.get(src) return core.getAction(src) end
function LCore.Actions.isBusy(src) return core.isBusy(src) end
