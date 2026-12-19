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

-- These run through the service (server/service.lua), which checks and logs them. `game`
-- actions move or watch from the actor's own position, so they need a player in game.
local S = A.Service
local Actions = {}

Actions.tp_to_player = { perm = 'admin.teleport', game = true, fn = function(src, target)
    local mine, theirs = position(src), position(target)
    if not theirs then return false, 'Couldn\'t find that player' end
    if mine then AdminLast[src] = mine end
    teleport(src, theirs)
    return true, 'Teleported'
end }

Actions.bring_player = { perm = 'admin.bring', outrank = true, game = true, fn = function(src, target)
    local mine, theirs = position(src), position(target)
    if not mine then return false, 'Couldn\'t read your position' end
    if theirs then PlayerLast[target] = theirs end
    teleport(target, mine)
    return true, 'Brought'
end }

Actions.return_player = { perm = 'admin.bring', fn = function(_, target)
    local last = PlayerLast[target]
    if not last then return false, 'That player wasn\'t brought' end
    teleport(target, last)
    PlayerLast[target] = nil
    return true, 'Sent back'
end }

Actions.spectate = { perm = 'admin.spectate', outrank = true, game = true, fn = function(src, target)
    if target == src then return false, 'You can\'t spectate yourself' end
    if Spectating[src] == target then
        Spectating[src] = nil
        LCore.Players.allowTeleport(src, 20000)
        LCore.RPC.push(src, 'admin:spectate', { stop = true })
        return true, 'Stopped spectating', { on = false }
    end
    local theirs = position(target)
    if not theirs then return false, 'Couldn\'t find that player' end
    LCore.Players.allowTeleport(src, 20000)
    LCore.RPC.push(src, 'admin:spectate', { target = target, pos = theirs })
    Spectating[src] = target
    return true, 'Spectating', { on = true }
end }

Actions.freeze_player = { perm = 'admin.freeze', outrank = true, fn = function(_, target)
    local on = not Frozen[target]
    LCore.RPC.push(target, 'admin:freeze', { on = on })
    Frozen[target] = on or nil
    if on then LCore.Notify.tip(target, 'You were frozen by staff', 'info') end
    return true, on and 'Frozen' or 'Unfrozen', { on = on }
end }

Actions.revive_player = { perm = 'admin.revive', fn = function(src, target)
    local good, done, why = pcall(core.revivePlayer, target, src or 0)
    if good and done == false then return false, why or 'Revive failed' end
    if not good or done == nil then LCore.RPC.push(target, 'admin:revive', {}) end
    return true, 'Revived'
end }

Actions.heal_player = { perm = 'admin.revive', fn = function(_, target)
    LCore.RPC.push(target, 'admin:heal', {})
    return true, 'Healed'
end }

for name, a in pairs(Actions) do
    S.define(name, { perm = a.perm, target = 'online', outrank = a.outrank, game = a.game, run = function(actor, t, p)
        return a.fn(actor.src, t.src, p)
    end })
end

-- The panel's answer shape ({ ok, msg, data }) from a service result.
local function served(r)
    if r.ok then return res(true, r.data.message, r.data.fields) end
    return res(false, r.message)
end

-- An action from the panel's player page: kick, warn, note, ban and the ones above.
function A.runAction(src, action, target, data)
    data = type(data) == 'table' and data or {}
    local params = { target = target, reason = data.reason, text = data.text, length = data.length }
    return served(S.perform(src, action, params))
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
        A.log(action, src, nil, { ok = false, error = 'denied' })
        return res(false, 'You don\'t have permission to do that')
    end
    data = type(data) == 'table' and data or {}
    if action == 'return_self' then
        local last = AdminLast[src]
        if not last then return res(false, 'No stored spot to return to') end
        AdminLast[src] = nil
        LCore.Players.allowTeleport(src, 20000)
        A.log('return_self', src, nil, { ok = true })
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
    local logData = { enabled = data.enabled, ok = true }
    if action == 'tp_coords' then logData = { x = tonumber(data.x), y = tonumber(data.y), z = tonumber(data.z), ok = true } end
    A.log(action, src, nil, logData)
    return res(true)
end

-- Character and inventory tools --------------------------------------------------------------

-- The target must still be on the character the page showed (params.character).
local function sameCharacter(t, p)
    local charId = U.toInteger(p.character)
    if not charId or t.characterId ~= charId then return nil end
    return charId
end

local function fromResult(r, fields)
    if type(r) ~= 'table' then return false, 'No answer', fields end
    if r.ok then return true, type(r.data) == 'table' and r.data.message or 'Done.', fields end
    fields.error = r.error
    return false, r.message or r.error, fields
end

S.define('identity', { perm = 'characters.edit', target = 'online', outrank = true, run = function(actor, t, p)
    local c = sameCharacter(t, p)
    if not c then return false, 'That player is on a different character now', { error = 'character_changed' } end
    if type(p.changes) ~= 'table' then return false, 'Nothing to change.', { error = 'no_changes' } end
    local names = {}
    for k in pairs(p.changes) do names[#names + 1] = tostring(k) end
    table.sort(names)
    local good, r = pcall(core.updateIdentity, c, p.changes, actor.src or 0)
    if not good then return false, 'Characters isn\'t available right now', { error = 'unavailable' } end
    local done, msg, out = fromResult(r, { fields = names })
    out.changed = done and type(r.data) == 'table' and r.data.changed or nil
    return done, msg, out
end })

S.define('give_item', { perm = 'inventory.giveitem', target = 'online', run = function(actor, t, p)
    local c = sameCharacter(t, p)
    if not c then return false, 'That player is on a different character now', { error = 'character_changed' } end
    local name, amount = p.item, U.toInteger(p.count)
    if type(name) ~= 'string' or name == '' then return false, 'Pick an item', { error = 'no_item' } end
    if not amount or amount < 1 then return false, 'Amount must be at least 1', { error = 'bad_count' } end
    if not inventoryOn() then return false, 'Inventory isn\'t available right now', { error = 'unavailable' } end
    local good, r = pcall(Inventory.giveItem, c, name, amount, actor.src or 0)
    if not good then return false, 'Inventory isn\'t available right now', { error = 'unavailable' } end
    return fromResult(r, { item = name, count = amount })
end })

S.define('clear_inventory', { perm = 'inventory.clear', target = 'online', outrank = true, run = function(actor, t, p)
    local c = sameCharacter(t, p)
    if not c then return false, 'That player is on a different character now', { error = 'character_changed' } end
    local kind = p.kind
    if kind ~= 'items' and kind ~= 'weapons' and kind ~= 'cash' then return false, 'Pick what to clear', { error = 'bad_kind' } end
    if not inventoryOn() then return false, 'Inventory isn\'t available right now', { error = 'unavailable' } end
    local good, r = pcall(Inventory.clearContents, c, kind, actor.src or 0)
    if not good then return false, 'Inventory isn\'t available right now', { error = 'unavailable' } end
    return fromResult(r, { kind = kind, removed = r and r.ok and type(r.data) == 'table' and r.data.removed or nil })
end })

-- Teleport to the player who sent a ticket.
S.define('ticket_go', { perm = 'admin.teleport', game = true, run = function(actor, _, p)
    local t = A.Tickets.view(actor, p.ticket)
    if not t or not A.Tickets.canSee(actor, t.category) then return false, 'You can\'t manage that ticket', { error = 'denied' } end
    if not t.online then return false, 'That player is offline', { error = 'offline' } end
    local good, msg = Actions.tp_to_player.fn(actor.src, t.online)
    return good, msg, { ticket = U.toInteger(t.id), targetAccount = U.toInteger(t.account_id), targetSrc = t.online }
end })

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
    if op == 'go' then return served(S.perform(src, 'ticket_go', { ticket = id })) end
    return served(S.perform(src, 'ticket', { op = op, ticket = id, text = text }))
end

Requests.helpList = function(src) return A.Help.list(src) end
Requests.helpGet = function(src, p)
    local page = A.Help.get(src, arg(p, 1))
    if not page then return res(false, 'No help page with that number') end
    return res(true, nil, page)
end
Requests.helpSave = function(src, p)
    local r = S.perform(src, 'help_save', type(arg(p, 1)) == 'table' and arg(p, 1) or {})
    if r.ok then return res(true, r.data.message, r.data.fields.page) end
    return res(false, r.message)
end
Requests.helpEdit = function(src, p)
    local op = arg(p, 1)
    local okOps = { hide = true, delete = true, restore = true, purge = true, up = true, down = true }
    if not okOps[op] then return res(false, 'Unknown edit') end
    return served(S.perform(src, 'help_edit', { op = op, page = arg(p, 2) }))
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
    local r = S.perform(src, 'identity', { target = arg(p, 1), character = arg(p, 2), changes = arg(p, 3) })
    if r.ok then return res(true, r.data.message, r.data.fields.changed) end
    return res(false, r.message)
end

Requests.items = function(src)
    if not A.can(src, 'inventory.giveitem') or not inventoryOn() then return {} end
    local good, list = pcall(Inventory.getItemList)
    return good and list or {}
end

Requests.giveItem = function(src, p)
    return served(S.perform(src, 'give_item', { target = arg(p, 1), character = arg(p, 2), item = arg(p, 3), count = arg(p, 4) }))
end

Requests.clearInventory = function(src, p)
    return served(S.perform(src, 'clear_inventory', { target = arg(p, 1), character = arg(p, 2), kind = arg(p, 3) }))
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
