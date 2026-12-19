-- Staff actions, one way in: the staff commands, the in-game panel and (later) the web panel
-- all call Service.perform(actor, name, params). Each action is checked here (permission,
-- target, rank, needs a player in game) and logged once as admin:<name> in the standard
-- fields (A.log). A refused or failed action is logged too, with ok = false.
--
--   Service.define(name, {
--       perm = 'admin.kick',            -- checked with A.can (a role on the web panel)
--       target = 'online' | 'any',      -- params.target resolved with A.resolve (id, username, license:...)
--       outrank = true,                 -- the actor must outrank a staff target
--       game = true,                    -- the actor must be a player in game (teleports, spectate)
--       log = false,                    -- the action logs itself (or nothing to log)
--       run = function(actor, target, params) return ok, message, fields end,
--   })
--   Service.perform(who, name, params) -> LCore.ok({ message, fields }) | LCore.err(code, message)
--
-- exports['lcore-admin']:perform({ account, name, role }, 'kick', { target = 12, reason = '...' })
-- runs an action as a web panel staff member (see server/api.lua).

local A = LCore.Admin
local ok, err = LCore.ok, LCore.err

local S = { actions = {} }
A.Service = S

function S.define(name, def)
    assert(type(name) == 'string' and type(def) == 'table' and type(def.run) == 'function', 'admin service: bad action ' .. tostring(name))
    S.actions[name] = def
end

-- What the web panel may offer: each action's permission and needs.
function S.list()
    local out = {}
    for name, def in pairs(S.actions) do
        out[#out + 1] = { name = name, perm = def.perm, target = def.target, game = def.game == true }
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local function refuse(name, actor, t, code, message, params)
    if code ~= 'unknown_action' then
        A.log(name, actor, t, { ok = false, error = code, reason = params and params.reason })
    end
    return err(code, message)
end

function S.perform(who, name, params)
    local actor = A.actor(who)
    params = type(params) == 'table' and params or {}
    local def = type(name) == 'string' and S.actions[name]
    if not def then return refuse(name, actor, nil, 'unknown_action', 'Unknown action') end
    if def.perm and not A.can(actor, def.perm) then
        return refuse(name, actor, nil, 'denied', 'You don\'t have permission to do that', params)
    end
    if def.game and not (actor.src and actor.src > 0) then
        return refuse(name, actor, nil, 'in_game_only', 'That can only be done in game', params)
    end
    local t
    if def.target then
        t = A.resolve(params.target)
        if not t then return refuse(name, actor, nil, 'not_found', 'No player with that id (or use a username or license:...)', params) end
        if def.target == 'online' and not t.online then return refuse(name, actor, t, 'offline', 'That player is not online', params) end
        if def.outrank and t.src ~= actor.src and not A.outranks(actor, t) then
            return refuse(name, actor, t, 'rank', 'You can\'t act on staff of your level or above', params)
        end
    end
    local good, done, message, fields = pcall(def.run, actor, t, params)
    if not good then
        LCore.Log.error('admin', 'action %s failed: %s', name, tostring(done))
        if def.log ~= false then A.log(name, actor, t, { ok = false, error = 'internal_error' }) end
        return err('internal_error', 'That action hit an error. The server console has the details.')
    end
    if def.log ~= false then
        local data = {}
        for k, v in pairs(type(fields) == 'table' and fields or {}) do data[k] = v end
        data.ok = done == true
        if not done then data.error = data.error or 'refused' end
        if params.reason and data.reason == nil then data.reason = params.reason end
        A.log(name, actor, t, data)
    end
    if done then return ok({ message = message or 'Done', fields = fields }) end
    return err(type(fields) == 'table' and fields.error or 'refused', message or 'Refused')
end
