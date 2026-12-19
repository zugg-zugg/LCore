-- The staff panel (F11 or /staff): requests from lcore-admin's page. Ported from Dashing's
-- dashing_admin (server/panel.lua, server/players.lua, server/profile.lua), used with his
-- permission. Every request is checked here; the page only shows what the player may do.
-- Nothing here waits: positions come from the server, and players move themselves when
-- told to (client/main.lua).

local A, DB, U = LCore.Admin, LCore.DB, LCore.Util
local ok, err = LCore.ok, LCore.err
local core = LCore.use('lcore-core')

local PanelPerms = {
    'admin.players', 'admin.teleport', 'admin.bring', 'admin.spectate', 'admin.freeze', 'admin.revive',
    'admin.kick', 'admin.warn', 'admin.ban', 'admin.permban', 'admin.unban', 'admin.notes.view', 'admin.notes.add',
    'admin.noclip', 'admin.invisible', 'admin.godmode', 'admin.log',
    'tickets.view', 'tickets.all', 'tickets.manage', 'help.edit', 'help.purge',
    'characters.edit', 'inventory.view', 'inventory.giveitem', 'inventory.clear',
}

local AdminLast, PlayerLast, Frozen, Spectating, JoinedAt = {}, {}, {}, {}, {}
A.state = { AdminLast = AdminLast, PlayerLast = PlayerLast, Frozen = Frozen, Spectating = Spectating }

local function res(good, msg, data)
    return { ok = good == true, msg = msg, data = data }
end


local function inventoryOn() return LCore.Modules.isStarted('inventory') end
local Inventory = LCore.use('lcore-inventory')

local function isStaff(src) return (LCore.Permissions.staffLevel(src) or 0) > 0 end

local function position(src)
    local p = LCore.Players.coords(src)
    if not p or type(p.x) ~= 'number' then return nil end
    return { x = p.x + 0.0, y = p.y + 0.0, z = p.z + 0.0, h = tonumber(p.heading) or 0.0 }
end

local function teleport(target, pos)
    LCore.Players.allowTeleport(target, 20000)
    LCore.RPC.push(target, 'admin:teleport', pos)
    return true
end

local function online(id)
    id = U.toInteger(id)
    if id and LCore.Platform.exists(id) then return id end
end

function A.pushRefresh(kind)
    LCore.RPC.pushAll('admin:refresh', { kind = kind })
end

-- Players ----------------------------------------------------------------------

local function summary(viewer, src)
    local role = A.staffRole(src)
    local s = LCore.Sessions.get(src)
    local d = viewer and viewer ~= 0 and viewer ~= src and LCore.Players.distance(viewer, src) or nil
    return {
        id = src,
        name = s and s.character and s.character.fullName or (s and s.stage == 'select' and 'In character select') or 'Logging in',
        player = LCore.Platform.getName(src),
        role = role and role.label or nil,
        dist = d and math.floor(d) or nil,
    }
end

function A.playerList(viewer)
    local list = {}
    for _, src in ipairs(LCore.Platform.getPlayers()) do list[#list + 1] = summary(viewer, src) end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

local function identityContext(src)
    local ctx = { inventory = inventoryOn() }
    if A.can(src, 'admin.players') then
        local good, fields = pcall(core.getIdentityFields)
        if good and type(fields) == 'table' then ctx.identityFields = fields end
    end
    return ctx
end

function A.playerDetail(viewer, src)
    if not LCore.Platform.exists(src) then return nil end
    local d = summary(viewer, src)
    local t = A.online(src)
    d.license = t.license
    d.account = t.account and (t.username and ('%s (#%d)'):format(t.username, t.account) or t.account) or nil
    d.character = t.characterId
    d.session = JoinedAt[src] and (A.now() - JoinedAt[src]) or nil
    local okPing, ping = pcall(GetPlayerPing, src)
    d.ping = okPing and tonumber(ping) or nil
    for k, v in pairs(A.countRecords(t)) do d[k] = v end
    if A.can(viewer, 'admin.notes.view') then d.history = A.history(t) end
    if d.character then
        local good, identity = pcall(core.getIdentity, d.character)
        if good and type(identity) == 'table' then d.identity = identity end
        if inventoryOn() and A.can(viewer, 'inventory.view') then
            local okC, contents = pcall(Inventory.getContents, d.character)
            if okC then d.inventory = contents or false end
        end
    end
    d.frozen = Frozen[src] == true
    d.brought = PlayerLast[src] ~= nil
    d.spectating = Spectating[viewer] == src
    d.self = src == viewer
    return d
end

-- Actions on a player ------------------------------------------------------------------

local Actions = {}

Actions.tp_to_player = { perm = 'admin.teleport', fn = function(src, target)
    local mine, theirs = position(src), position(target)
    if not theirs then return false, 'Couldn\'t find that player' end
    if mine then AdminLast[src] = mine end
    teleport(src, theirs)
    return true, 'Teleported', { target = target }
end }

Actions.bring_player = { perm = 'admin.bring', outrank = true, fn = function(src, target)
    local mine, theirs = position(src), position(target)
    if not mine then return false, 'Couldn\'t read your position' end
    if theirs then PlayerLast[target] = theirs end
    teleport(target, mine)
    return true, 'Brought', { target = target }
end }

Actions.return_player = { perm = 'admin.bring', fn = function(_, target)
    local last = PlayerLast[target]
    if not last then return false, 'That player wasn\'t brought' end
    teleport(target, last)
    PlayerLast[target] = nil
    return true, 'Sent back', { target = target }
end }

Actions.spectate = { perm = 'admin.spectate', outrank = true, fn = function(src, target)
    if target == src then return false, 'You can\'t spectate yourself' end
    if Spectating[src] == target then
        Spectating[src] = nil
        LCore.Players.allowTeleport(src, 20000)
        LCore.RPC.push(src, 'admin:spectate', { stop = true })
        return true, 'Stopped spectating', { target = target, on = false }
    end
    local theirs = position(target)
    if not theirs then return false, 'Couldn\'t find that player' end
    LCore.Players.allowTeleport(src, 20000)
    LCore.RPC.push(src, 'admin:spectate', { target = target, pos = theirs })
    Spectating[src] = target
    return true, 'Spectating', { target = target, on = true }
end }

Actions.freeze_player = { perm = 'admin.freeze', outrank = true, fn = function(_, target)
    local on = not Frozen[target]
    LCore.RPC.push(target, 'admin:freeze', { on = on })
    Frozen[target] = on or nil
    if on then LCore.Notify.tip(target, 'You were frozen by staff', 'info') end
    return true, on and 'Frozen' or 'Unfrozen', { target = target, on = on }
end }

Actions.revive_player = { perm = 'admin.revive', fn = function(src, target)
    local good, done, why = pcall(core.revivePlayer, target, src)
    if good and done == false then return false, why or 'Revive failed' end
    if not good or done == nil then LCore.RPC.push(target, 'admin:revive', {}) end
    return true, 'Revived', { target = target }
end }

Actions.heal_player = { perm = 'admin.revive', fn = function(_, target)
    LCore.RPC.push(target, 'admin:heal', {})
    return true, 'Healed', { target = target }
end }

Actions.warn = { perm = 'admin.warn', logged = true, fn = function(src, target, data) return A.Mod.warn(src, target, data.reason) end }
Actions.kick = { perm = 'admin.kick', logged = true, fn = function(src, target, data) return A.Mod.kick(src, target, data.reason) end }
Actions.note = { perm = 'admin.notes.add', logged = true, fn = function(src, target, data) return A.Mod.note(src, target, data.text) end }
Actions.ban = { perm = 'admin.ban', logged = true, fn = function(src, target, data) return A.Mod.ban(src, target, data.length, data.reason) end }

function A.runAction(src, action, target, data)
    local a = type(action) == 'string' and Actions[action]
    if not a then return res(false, 'Unknown action') end
    if not A.can(src, a.perm) then
        LCore.Logs.add('admin:denied', src, { action = action })
        return res(false, 'You don\'t have permission to do that')
    end
    target = online(target)
    if not target then return res(false, 'That player has left') end
    if a.outrank and target ~= src and not A.outranks(src, { src = target }) then
        return res(false, 'You can\'t act on staff of your level or above')
    end
    data = type(data) == 'table' and data or {}
    local good, done, msg, logData = pcall(a.fn, src, target, data)
    if not good then
        LCore.Log.error('admin', 'action %s failed: %s', action, tostring(done))
        return res(false, 'That action hit an error. The server console has the details.')
    end
    if done and not a.logged then LCore.Logs.add('admin:' .. action, src, type(logData) == 'table' and logData or { target = target }) end
    return res(done, msg)
end

-- Tools on yourself ---------------------------------------------------------------------

local SelfTools = {
    noclip = 'admin.noclip', invisible = 'admin.invisible', godmode = 'admin.godmode',
    selfheal = 'admin.revive', selfrevive = 'admin.revive',
    tp_waypoint = 'admin.teleport', tp_coords = 'admin.teleport', return_self = 'admin.teleport',
}

function A.selfTool(src, action, data)
    local perm = type(action) == 'string' and SelfTools[action]
    if not perm then return res(false, 'Unknown action') end
    if not A.can(src, perm) then
        LCore.Logs.add('admin:denied', src, { action = action })
        return res(false, 'You don\'t have permission to do that')
    end
    data = type(data) == 'table' and data or {}
    if action == 'return_self' then
        local last = AdminLast[src]
        if not last then return res(false, 'No stored spot to return to') end
        AdminLast[src] = nil
        LCore.Players.allowTeleport(src, 20000)
        LCore.Logs.add('admin:return_self', src, {})
        return res(true, 'Returned to last spot', last)
    end
    if action == 'tp_coords' then
        if not tonumber(data.x) or not tonumber(data.y) or not tonumber(data.z) then return res(false, 'Enter x, y and z') end
    end
    if (action == 'tp_waypoint' or action == 'tp_coords') then
        local from = type(data.from) == 'table' and tonumber(data.from.x) and data.from or position(src)
        if from then AdminLast[src] = { x = from.x + 0.0, y = from.y + 0.0, z = from.z + 0.0, h = tonumber(from.h) or 0.0 } end
        LCore.Players.allowTeleport(src, 20000)
    end
    if action == 'selfrevive' then pcall(core.revivePlayer, src, src) end
    if action == 'noclip' then LCore.Players.allowTeleport(src, 60000) end
    local logData = { enabled = data.enabled }
    if action == 'tp_coords' then logData = { x = data.x, y = data.y, z = data.z } end
    LCore.Logs.add('admin:' .. action, src, logData)
    return res(true)
end

-- Character and inventory tools --------------------------------------------------------------

local function check(src, target, charId, perm, outrank)
    if not A.can(src, perm) then
        LCore.Logs.add('admin:denied', src, { perm = perm })
        return nil, 'You don\'t have permission to do that'
    end
    target = online(target)
    if not target then return nil, 'That player has left' end
    charId = U.toInteger(charId)
    local s = LCore.Sessions.get(target)
    if not charId or not s or not s.character or s.character.id ~= charId then
        return nil, 'That player is on a different character now'
    end
    if outrank and target ~= src and not A.outranks(src, { src = target }) then
        return nil, 'You can\'t act on staff of your level or above'
    end
    return target, charId
end

local function fromResult(r)
    if type(r) ~= 'table' then return res(false, 'No answer') end
    local msg = r.ok and (type(r.data) == 'table' and r.data.message or 'Done.') or (r.message or r.error)
    return res(r.ok, msg, r.ok and type(r.data) == 'table' and r.data.changed or nil)
end

-- Requests -------------------------------------------------------------------------------

local function arg(p, i) return type(p.args) == 'table' and p.args[i] or nil end

local Requests = {}

Requests.open = function(src)
    local allowed = {}
    for _, perm in ipairs(PanelPerms) do
        if A.can(src, perm) then allowed[perm] = true end
    end
    local visible = {}
    local cats = A.Tickets.categories()
    for _, c in ipairs(cats) do visible[c.name] = A.Tickets.canSee(src, c.name) end
    local p = A.cfg().panel
    return {
        staff = isStaff(src), me = src, role = A.staffRole(src), allowed = allowed,
        categories = cats, visibleCategories = visible, banPresets = p.banPresets, hints = A.cfg().hints,
        refreshMs = p.refreshMs, maxBody = A.cfg().tickets.bodyMaxChars, maxReason = A.cfg().maxReasonLength,
        profile = identityContext(src),
    }
end

Requests.players = function(src)
    if not A.can(src, 'admin.players') then return {} end
    return A.playerList(src)
end

Requests.player = function(src, p)
    if not A.can(src, 'admin.players') then return res(false, 'You can\'t view players') end
    local id = online(arg(p, 1))
    local d = id and A.playerDetail(src, id)
    if not d then return res(false, 'That player has left') end
    return res(true, nil, d)
end

Requests.action = function(src, p) return A.runAction(src, arg(p, 1), arg(p, 2), arg(p, 3)) end
Requests.self = function(src, p) return A.selfTool(src, arg(p, 1), arg(p, 2)) end

Requests.tickets = function(src, p)
    if arg(p, 1) == 'queue' then
        if not A.can(src, 'tickets.view') then return {} end
        return A.Tickets.queue(src)
    end
    return A.Tickets.mine(src)
end

Requests.ticket = function(src, p)
    local t = A.Tickets.view(src, arg(p, 1))
    if not t then return res(false, 'No ticket with that number') end
    return res(true, nil, t)
end

local lastTicket = {}
Requests.ticketSubmit = function(src, p)
    local d = type(arg(p, 1)) == 'table' and arg(p, 1) or {}
    local now = LCore.Platform.timer()
    if lastTicket[src] and now - lastTicket[src] < A.cfg().tickets.cooldownMs then return res(false, 'Wait a moment before sending another ticket') end
    local good, msg, id = A.Tickets.submit(src, d.category, d.severity, d.body, d.title)
    if good then lastTicket[src] = now end
    return res(good, msg, id)
end

Requests.ticketEdit = function(src, p) return res(A.Tickets.editOwn(src, arg(p, 1), arg(p, 2))) end

Requests.ticketStaff = function(src, p)
    local op, id, text = arg(p, 1), arg(p, 2), arg(p, 3)
    if op == 'go' then
        local t = A.Tickets.view(src, id)
        if not t or not A.Tickets.canSee(src, t.category) then return res(false, 'You can\'t manage that ticket') end
        if not A.can(src, 'admin.teleport') then return res(false, 'You can\'t teleport') end
        if not t.online then return res(false, 'That player is offline') end
        local good, msg = Actions.tp_to_player.fn(src, t.online)
        if good then LCore.Logs.add('admin:tp_to_player', src, { target = t.online, ticket = t.id }) end
        return res(good, msg)
    end
    return res(A.Tickets.staff(src, op, id, text))
end

Requests.helpList = function(src) return A.Help.list(src) end
Requests.helpGet = function(src, p)
    local page = A.Help.get(src, arg(p, 1))
    if not page then return res(false, 'No help page with that number') end
    return res(true, nil, page)
end
Requests.helpSave = function(src, p) return res(A.Help.save(src, arg(p, 1))) end
Requests.helpEdit = function(src, p)
    local op = arg(p, 1)
    local okOps = { hide = true, delete = true, restore = true, purge = true, up = true, down = true }
    if not okOps[op] then return res(false, 'Unknown edit') end
    return res(A.Help.edit(src, op, arg(p, 2)))
end

Requests.log = function(src, p)
    if not A.can(src, 'admin.log') then return {} end
    local where, params = {}, {}
    local search = arg(p, 1)
    if type(search) == 'string' and U.trim(search) ~= '' then
        local q = '%' .. U.trim(search):sub(1, 60) .. '%'
        where[#where + 1] = '(category LIKE ? OR data LIKE ?)'
        params[#params + 1] = q
        params[#params + 1] = q
    end
    local before = U.toInteger(arg(p, 2))
    if before then
        where[#where + 1] = 'id < ?'
        params[#params + 1] = before
    end
    pcall(core.recentLogs, { limit = 1 })
    local sql = 'SELECT * FROM lcore_core_logs' .. (#where > 0 and (' WHERE ' .. table.concat(where, ' AND ')) or '')
        .. ' ORDER BY id DESC LIMIT ' .. math.floor(A.cfg().panel.logPageSize)
    local rows = DB.select(sql, params)
    for _, r in ipairs(rows) do r.source = r.src end
    return rows
end

Requests.identity = function(src, p)
    local t, c = check(src, arg(p, 1), arg(p, 2), 'characters.edit', true)
    if not t then return res(false, c) end
    local changes = arg(p, 3)
    if type(changes) ~= 'table' then return res(false, 'Nothing to change.') end
    local good, r = pcall(core.updateIdentity, c, changes, src)
    if not good then return res(false, 'Characters isn\'t available right now') end
    return fromResult(r)
end

Requests.items = function(src)
    if not A.can(src, 'inventory.giveitem') or not inventoryOn() then return {} end
    local good, list = pcall(Inventory.getItemList)
    return good and list or {}
end

Requests.giveItem = function(src, p)
    local t, c = check(src, arg(p, 1), arg(p, 2), 'inventory.giveitem', false)
    if not t then return res(false, c) end
    local name, amount = arg(p, 3), U.toInteger(arg(p, 4))
    if type(name) ~= 'string' or name == '' then return res(false, 'Pick an item') end
    if not amount or amount < 1 then return res(false, 'Amount must be at least 1') end
    if not inventoryOn() then return res(false, 'Inventory isn\'t available right now') end
    local good, r = pcall(Inventory.giveItem, c, name, amount, src)
    if not good then return res(false, 'Inventory isn\'t available right now') end
    return fromResult(r)
end

Requests.clearInventory = function(src, p)
    local t, c = check(src, arg(p, 1), arg(p, 2), 'inventory.clear', true)
    if not t then return res(false, c) end
    local kind = arg(p, 3)
    if kind ~= 'items' and kind ~= 'weapons' and kind ~= 'cash' then return res(false, 'Pick what to clear') end
    if not inventoryOn() then return res(false, 'Inventory isn\'t available right now') end
    local good, r = pcall(Inventory.clearContents, c, kind, src)
    if not good then return res(false, 'Inventory isn\'t available right now') end
    return fromResult(r)
end

A.Requests = Requests

function A.registerPanel()
    for name, fn in pairs(Requests) do
        LCore.RPC.register('admin:' .. name, {
            stage = 'any',
            rate = { max = 30, per = 10000 },
            schema = { args = { type = 'list', max = 4, optional = true } },
        }, function(src, session, p)
            if not session.accountId then return err('not_logged_in', 'Log in first.') end
            return ok(fn(src, p))
        end)
    end
    LCore.Commands.register(A.cfg().panel.command, {
        console = false,
        args = { { name = 'tab', type = 'choice', choices = { 'players', 'tickets', 'help', 'self', 'log', 'mine' }, optional = true } },
    }, function(src, a)
        LCore.RPC.push(src, 'admin:open', { tab = a.tab })
    end)
end

function A.forget(src)
    AdminLast[src], PlayerLast[src], Frozen[src], Spectating[src], JoinedAt[src] = nil, nil, nil, nil, nil
    lastTicket[src] = nil
end

function A.joined(src) JoinedAt[src] = A.now() end

if type(AddEventHandler) == 'function' then
    AddEventHandler('playerJoining', function() A.joined(tonumber(source)) end)
    AddEventHandler('playerDropped', function() A.forget(tonumber(source)) end)
end
