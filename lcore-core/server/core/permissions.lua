-- Permission layer on top of VI:MP ACE, with staff roles (from Dashing's dashing_utils,
-- server/permissions.lua). Roles, grants and restricted permissions are set in
-- config/server.lua (roles).
--
--   Permissions.has(src, perm)    console always; restricted perms by direct role only;
--                                 granted perms by role (or a plain ACE); else a plain ACE
--   Permissions.roles(src)        { key = true } for every role held, includes expanded
--   Permissions.hasRole(src, key)
--   Permissions.staffLevel(src)   level, key, label of the highest role held directly
--   Permissions.staffRole(src)    { key, label, color, level } or nil
--   Permissions.listRoles()       every role, highest level first
--
-- ACE objects used by the framework:
--   command.<name>   each admin command (also enforced by RegisterCommand's restricted flag)
--   lcore.admin      general admin rights (granted to the admin role)
--
-- Other lcore-* resources include this file too; there every call goes to lcore-core.

LCore.Permissions = {}
local Perm = LCore.Permissions

function Perm.isConsole(src)
    return src == 0 or src == nil
end

if not LCore.isCore then
    local function core() return exports['lcore-core'] end
    function Perm.has(src, perm)
        if Perm.isConsole(src) then return true end
        local ok, res = pcall(function() return core():hasPermission(src, perm) end)
        return ok and res == true
    end
    function Perm.roles(src)
        local ok, res = pcall(function() return core():getRoles(src) end)
        return ok and type(res) == 'table' and res or {}
    end
    function Perm.hasRole(src, key) return Perm.roles(src)[key] == true end
    function Perm.staffLevel(src)
        local ok, level, key, label = pcall(function() return core():getStaffLevel(src) end)
        if not ok then return 0 end
        return level or 0, key, label
    end
    function Perm.staffRole(src)
        local ok, res = pcall(function() return core():getStaffRole(src) end)
        return ok and res or nil
    end
    function Perm.roleHas(key, perm)
        local ok, res = pcall(function() return core():roleHasPermission(key, perm) end)
        return ok and res == true
    end
    function Perm.listRoles()
        local ok, res = pcall(function() return core():listStaffRoles() end)
        return ok and res or {}
    end
else
    local roles, byKey, closure, permRoles, restricted, warned = {}, {}, {}, {}, {}, {}
    local acePrefix = 'lcore.staff.'
    local warnUnlisted = true

    local function load()
        local cfg = LCore.Config.Server and LCore.Config.Server.roles or {}
        acePrefix = cfg.acePrefix or acePrefix
        warnUnlisted = cfg.warnUnlisted ~= false
        roles, byKey, closure, permRoles, restricted = {}, {}, {}, {}, {}
        for _, r in ipairs(cfg.list or {}) do
            if type(r.key) ~= 'string' or byKey[r.key] then
                LCore.Log.warn('roles', 'role %s has no key or is defined twice; skipped', tostring(r.key))
            else
                local role = { key = r.key, label = r.label or r.key, color = r.color, level = tonumber(r.level) or 0, includes = r.includes or {} }
                byKey[r.key] = role
                roles[#roles + 1] = role
            end
        end
        table.sort(roles, function(a, b)
            if a.level ~= b.level then return a.level > b.level end
            return a.key < b.key
        end)
        for _, role in ipairs(roles) do
            local set, stack = {}, { role.key }
            while #stack > 0 do
                local k = table.remove(stack)
                if not set[k] then
                    set[k] = true
                    for _, inc in ipairs(byKey[k].includes) do
                        if byKey[inc] then stack[#stack + 1] = inc
                        elseif k == role.key then LCore.Log.warn('roles', 'role %s includes unknown role %s', k, tostring(inc)) end
                    end
                end
            end
            closure[role.key] = set
        end
        for key, perms in pairs(cfg.grants or {}) do
            if not byKey[key] then LCore.Log.warn('roles', 'grants names unknown role %s', tostring(key)) end
            for _, p in ipairs(perms) do
                permRoles[p] = permRoles[p] or {}
                permRoles[p][key] = true
            end
        end
        for p, set in pairs(cfg.restricted or {}) do
            restricted[p] = {}
            for key, on in pairs(set) do
                if not byKey[key] then LCore.Log.warn('roles', 'restricted %s names unknown role %s', p, tostring(key)) end
                if on then restricted[p][key] = true end
            end
        end
    end
    Perm._load = load
    load()

    function Perm.aceFor(key) return acePrefix .. key end

    -- Links group.<role> to lcore.staff.<role>, so `add_principal ... group.<role>` gives the role.
    function Perm.linkGroups()
        if type(ExecuteCommand) ~= 'function' then return end
        for _, role in ipairs(roles) do
            pcall(ExecuteCommand, ('add_ace group.%s %s allow'):format(role.key, Perm.aceFor(role.key)))
        end
        local first = roles[1]
        if first and type(IsPrincipalAceAllowed) == 'function' then
            SetTimeout(500, function()
                local ok, res = pcall(IsPrincipalAceAllowed, 'group.' .. first.key, Perm.aceFor(first.key))
                if ok and not res then
                    LCore.Log.warn('roles', 'staff roles were not linked: add to server.cfg: add_ace resource.lcore-core command.add_ace allow')
                end
            end)
        end
    end

    local function directRoles(src)
        local out = {}
        for _, role in ipairs(roles) do
            if LCore.Platform.isAceAllowed(src, Perm.aceFor(role.key)) then out[#out + 1] = role end
        end
        return out
    end

    local function expanded(direct)
        local set = {}
        for _, role in ipairs(direct) do
            for k in pairs(closure[role.key]) do set[k] = true end
        end
        return set
    end

    function Perm.roles(src)
        src = tonumber(src)
        if Perm.isConsole(src) then
            local all = {}
            for _, role in ipairs(roles) do all[role.key] = true end
            return all
        end
        return expanded(directRoles(src))
    end

    function Perm.hasRole(src, key)
        return Perm.roles(src)[key] == true
    end

    local function topRole(src)
        src = tonumber(src)
        if Perm.isConsole(src) then return roles[1] end
        return directRoles(src)[1]
    end

    function Perm.staffLevel(src)
        local role = topRole(src)
        if not role then return 0, nil, nil end
        return role.level, role.key, role.label
    end

    function Perm.staffRole(src)
        local role = topRole(src)
        if not role then return nil end
        return { key = role.key, label = role.label, color = role.color, level = role.level }
    end

    function Perm.listRoles()
        local out = {}
        for i, role in ipairs(roles) do
            out[i] = { key = role.key, label = role.label, color = role.color, level = role.level, includes = { table.unpack(role.includes) } }
        end
        return out
    end

    function Perm.has(src, perm)
        src = tonumber(src)
        if Perm.isConsole(src) then return true end
        if type(perm) ~= 'string' then return false end
        local only = restricted[perm]
        if only then
            for _, role in ipairs(directRoles(src)) do
                if only[role.key] then return true end
            end
            return false
        end
        local granted = permRoles[perm]
        if granted then
            for key in pairs(expanded(directRoles(src))) do
                if granted[key] then return true end
            end
        elseif warnUnlisted and not warned[perm] and perm:match('^[%w_]+%.') and not perm:match('^command%.') and perm ~= 'lcore.admin' then
            warned[perm] = true
            LCore.Log.warn('roles', 'permission %s is in neither roles.grants nor roles.restricted; checking it as a plain ACE', perm)
        end
        return LCore.Platform.isAceAllowed(src, perm)
    end
end

-- What a role allows without a player (the web panel acts as a staff member's role):
-- the role's own and included permissions, and restricted ones it holds directly. Plain ACEs
-- outside the role lists are not known here, so they are refused.
if Perm.roleHas == nil then
    function Perm.roleHas(key, perm)
        if type(key) ~= 'string' or type(perm) ~= 'string' then return false end
        local roles = (LCore.Config.Server.roles or {}).list or {}
        local known = false
        for _, r in ipairs(roles) do if r.key == key then known = true end end
        if not known then return false end
        local restricted = ((LCore.Config.Server.roles or {}).restricted or {})[perm]
        if restricted then return restricted[key] == true end
        local set, todo = {}, { key }
        while #todo > 0 do
            local k = table.remove(todo)
            if not set[k] then
                set[k] = true
                for _, r in ipairs(roles) do
                    if r.key == k then for _, inc in ipairs(r.includes or {}) do todo[#todo + 1] = inc end end
                end
            end
        end
        for k in pairs(set) do
            for _, p in ipairs(((LCore.Config.Server.roles or {}).grants or {})[k] or {}) do
                if p == perm then return true end
            end
        end
        return false
    end
end

function Perm.isAdmin(src)
    return Perm.has(src, 'lcore.admin')
end

function Perm.require(src, object)
    if Perm.has(src, object) then return LCore.ok() end
    return LCore.err('forbidden', 'You do not have permission to do that.')
end
