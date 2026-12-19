-- lcore-admin exports, for the web panel (lcore-panel) and other resources.
--
--   exports['lcore-admin']:perform({ account = 12, name = 'Zugg', role = 'admin' }, 'kick',
--       { target = 7, reason = 'Ramming' })
--     Runs a staff action as a web panel staff member, with the permissions of their role
--     (lcore-core Config.Server.roles), and logs it as admin:<action> with via = 'web'. The
--     caller has checked who they are. Actions that need a player in game are refused.
--     Returns { ok, data = { message, fields } } or { ok = false, error, message }.
--   exports['lcore-admin']:actions()  every action: { name, perm, target, game }

local A = LCore.Admin

local function perform(spec, action, params)
    if type(spec) ~= 'table' or type(spec.role) ~= 'string' then
        return LCore.err('invalid_actor', 'perform needs { account, name, role }')
    end
    return A.Service.perform(A.webActor(spec), action, params)
end

exports('perform', perform)
exports('actions', function() return A.Service.list() end)
