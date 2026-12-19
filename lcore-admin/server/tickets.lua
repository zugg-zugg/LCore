-- Player tickets (questions, reports, bugs) and the staff queue. Ported from Dashing's
-- dashing_admin (server/tickets.lua), used with his permission.

local A, DB, U = LCore.Admin, LCore.DB, LCore.Util

local T = {}
A.Tickets = T

local function cfg() return A.cfg().tickets end

local function category(name)
    for _, c in ipairs(cfg().categories) do
        if c.name == name then return c end
    end
end

local function get(id)
    id = U.toInteger(id)
    return id and DB.single('SELECT * FROM lcore_admin_tickets WHERE id = ?', { id }) or nil
end

local function titleFrom(body)
    if #body <= 60 then return body end
    return (body:sub(1, 60):match('^(.*)%s') or body:sub(1, 60)) .. '...'
end

function T.canSee(src, cat)
    if not src or src == 0 then return true end
    if not A.can(src, 'tickets.view') then return false end
    return A.can(src, 'tickets.all') or A.can(src, 'tickets.cat.' .. cat)
end

local function ownerSrc(t)
    local id = U.toInteger(t.account_id)
    for _, s in ipairs(LCore.Sessions.all()) do
        if s.accountId == id then return s.src end
    end
end

local function isMine(src, t)
    local me = A.actor(src)
    return me.account ~= nil and U.toInteger(t.claimed_by) == me.account
end

local function changed(t, op, src)
    LCore.Hooks.emit('admin:ticketsChanged', U.toInteger(t.id), op, src)
    if A.pushRefresh then A.pushRefresh('tickets') end
end

local function tellStaff(t, text, except)
    for _, s in ipairs(LCore.Platform.getPlayers()) do
        if s ~= except and T.canSee(s, t.category) then LCore.Notify.tip(s, text, 'info') end
    end
end

local function tellOwner(t, text)
    local owner = ownerSrc(t)
    if owner then LCore.Notify.tip(owner, text, 'info') end
    return owner
end

function T.categories()
    local out = {}
    for _, c in ipairs(cfg().categories) do
        out[#out + 1] = { name = c.name, label = c.label, minSeverity = c.minSeverity, maxSeverity = c.maxSeverity }
    end
    return out
end

function T.submit(src, cat, severity, body, title)
    local me = A.actor(src)
    if not me.account then return false, 'Log in first' end
    local c = category(cat)
    if not c then return false, 'Pick a category' end
    body = U.trim(tostring(body or '')):sub(1, cfg().bodyMaxChars)
    if body == '' then return false, 'Describe the problem first' end
    local open = U.toInteger(DB.value("SELECT COUNT(*) AS n FROM lcore_admin_tickets WHERE account_id = ? AND status <> 'closed'", { me.account }, 'n')) or 0
    if open >= cfg().maxOpenPerPlayer then return false, ('You already have %d open tickets'):format(open) end
    severity = math.floor(tonumber(severity) or c.maxSeverity)
    severity = math.max(c.minSeverity, math.min(c.maxSeverity, severity))
    title = U.trim(tostring(title or ''))
    if title == '' then title = titleFrom(body) end
    local now = A.now()
    local id = DB.insertRow('lcore_admin_tickets', { account_id = me.account, license = me.license, name = A.displayName(src),
        title = title:sub(1, 80), category = c.name, severity = severity, body = body, status = 'new', response = '',
        created_at = now, updated_at = now })
    if not id then return false, 'The ticket couldn\'t be saved' end
    local t = get(id)
    A.log('ticket_submit', src, nil, { ticket = U.toInteger(id), category = c.name, severity = severity, ok = true })
    tellStaff(t, ('New ticket #%d, %s: %s'):format(id, c.label, t.title), src)
    changed(t, 'submit', src)
    return true, ('Ticket #%d sent. Staff have been told.'):format(id), id
end

function T.editOwn(src, id, body)
    local t = get(id)
    local me = A.actor(src)
    if not t or not me.account or U.toInteger(t.account_id) ~= me.account then return false, 'That isn\'t your ticket' end
    if t.status == 'closed' then return false, 'That ticket is closed' end
    if t.status ~= 'new' and not cfg().allowEditWhenClaimed then return false, 'Staff are already working on this ticket' end
    body = U.trim(tostring(body or '')):sub(1, cfg().bodyMaxChars)
    if body == '' then return false, 'The ticket can\'t be empty' end
    DB.exec('UPDATE lcore_admin_tickets SET body = ?, updated_at = ? WHERE id = ?', { body, A.now(), t.id })
    A.log('ticket_edit', src, nil, { ticket = U.toInteger(t.id), ok = true })
    changed(t, 'edit', src)
    return true, 'Ticket updated'
end

local Ops = {}

Ops.claim = function(src, t)
    if t.status ~= 'new' then return false, ('Already claimed by %s'):format(t.claimed_name or '?') end
    local me = A.actor(src)
    DB.updateRow('lcore_admin_tickets', { status = 'claimed', claimed_by = me.account, claimed_name = me.name, updated_at = A.now() },
        { id = t.id }, me.account == nil and { 'claimed_by' } or nil)
    tellOwner(t, ('Your ticket #%d was picked up by %s'):format(U.toInteger(t.id), me.name or 'staff'))
    return true, ('Claimed #%d'):format(U.toInteger(t.id))
end

Ops.unclaim = function(_, t)
    if t.status ~= 'claimed' then return false, 'That ticket isn\'t claimed' end
    DB.exec("UPDATE lcore_admin_tickets SET status = 'new', claimed_by = NULL, claimed_name = NULL, updated_at = ? WHERE id = ?", { A.now(), t.id })
    return true, ('Put #%d back in the queue'):format(U.toInteger(t.id))
end

Ops.reply = function(_, t, text)
    if t.status ~= 'claimed' then return false, 'Claim the ticket first' end
    text = U.trim(tostring(text or '')):sub(1, cfg().responseMaxChars)
    if text == '' then return false, 'Write a reply' end
    DB.exec('UPDATE lcore_admin_tickets SET response = ?, updated_at = ? WHERE id = ?', { text, A.now(), t.id })
    tellOwner(t, ('Staff replied to your ticket #%d. /ticket %d to read it'):format(U.toInteger(t.id), U.toInteger(t.id)))
    return true, 'Reply saved'
end

Ops.close = function(_, t, text)
    if t.status ~= 'claimed' then return false, 'Claim the ticket first' end
    text = U.trim(tostring(text or '')):sub(1, cfg().responseMaxChars)
    local now = A.now()
    if text ~= '' then
        DB.exec("UPDATE lcore_admin_tickets SET status = 'closed', response = ?, closed_at = ?, updated_at = ? WHERE id = ?", { text, now, now, t.id })
    else
        DB.exec("UPDATE lcore_admin_tickets SET status = 'closed', closed_at = ?, updated_at = ? WHERE id = ?", { now, now, t.id })
    end
    local owner = ownerSrc(t)
    if owner then
        LCore.Notify.feed(owner, text ~= '' and text or ('Your ticket #%d was closed.'):format(U.toInteger(t.id)), ('Ticket #%d closed'):format(U.toInteger(t.id)))
    end
    return true, ('Closed #%d'):format(U.toInteger(t.id))
end

-- Staff work on a ticket (the service's 'ticket' action logs it). Returns ok, message, fields.
function T.staff(src, op, id, text)
    local fn = Ops[op]
    local t = get(id)
    local fields = { op = op, ticket = U.toInteger(id), targetAccount = t and U.toInteger(t.account_id) or nil,
        targetName = t and t.name or nil, category = t and t.category or nil }
    if not fn or not t or not T.canSee(src, t.category) then
        fields.error = 'denied'
        return false, 'You can\'t manage that ticket', fields
    end
    if t.status == 'closed' then fields.error = 'closed' return false, 'That ticket is closed', fields end
    if op ~= 'claim' and t.status == 'claimed' and not isMine(src, t) and not A.can(src, 'tickets.manage') then
        fields.error = 'not_yours'
        return false, ('Only %s can do that'):format(t.claimed_name or 'the claiming staff member'), fields
    end
    local ok, msg = fn(src, t, text)
    if ok then changed(t, op, A.srcOf(src)) end
    return ok, msg, fields
end

A.Service.define('ticket', { perm = 'tickets.view', run = function(actor, _, p)
    return T.staff(actor, p.op, p.ticket, p.text)
end })

function T.view(src, id)
    local t = get(id)
    if not t then return nil end
    local me = A.actor(src)
    local own = me.account ~= nil and U.toInteger(t.account_id) == me.account
    if not own and not T.canSee(src, t.category) then return nil end
    t.categoryLabel = (category(t.category) or {}).label or t.category
    t.mine = isMine(src, t)
    t.online = ownerSrc(t)
    return t
end

function T.mine(src)
    local me = A.actor(src)
    if not me.account then return {} end
    local since = A.now() - cfg().keepClosedDays * 86400
    return DB.select("SELECT * FROM lcore_admin_tickets WHERE account_id = ? AND (status <> 'closed' OR closed_at > ?) ORDER BY id DESC LIMIT ?",
        { me.account, since, cfg().listLimit })
end

function T.queue(src)
    local rows = DB.select("SELECT * FROM lcore_admin_tickets WHERE status <> 'closed' ORDER BY CASE WHEN status = 'new' THEN 0 ELSE 1 END, severity ASC, id ASC")
    local out = {}
    for _, t in ipairs(rows) do
        if T.canSee(src, t.category) then
            out[#out + 1] = t
            if #out >= cfg().listLimit then break end
        end
    end
    return out
end

local function line(t)
    local c = category(t.category)
    local state = t.status == 'claimed' and ('claimed by ' .. (t.claimed_name or '?')) or t.status
    return ('#%d [%s · sev %d · %s] %s: %s'):format(U.toInteger(t.id), c and c.label or t.category, U.toInteger(t.severity) or 0, state, t.name or '?', t.title)
end

local function done(ok, msg) return ok and LCore.ok({ message = msg }) or LCore.err('refused', msg) end
local function result(r) if r.ok then return LCore.ok({ message = r.data.message }) end return r end

function T.commands()
    local C = LCore.Commands
    local names = {}
    for _, c in ipairs(cfg().categories) do names[#names + 1] = c.name end
    for _, name in ipairs(cfg().commands) do
        C.register(name, {
            console = false, stage = { 'select', 'playing' }, throttle = cfg().cooldownMs,
            usage = '/' .. name .. ' <' .. table.concat(names, '|') .. '> [severity 1-5] <what happened>',
            args = { { name = 'category', type = 'choice', choices = names }, { name = 'text', type = 'rest' } },
        }, function(src, a)
            local severity, body = a.text:match('^(%d)%s+(.+)$')
            if not severity then body = a.text end
            return done(T.submit(src, a.category, tonumber(severity), body))
        end)
    end
    C.register('mytickets', { console = false, stage = { 'select', 'playing' } }, function(src)
        local list = T.mine(src)
        if #list == 0 then return 'You have no recent tickets' end
        for _, t in ipairs(list) do A.say(src, line(t)) end
    end)
    local ticketArg = { name = 'ticket', type = 'integer', min = 1 }
    C.register('ticket', { args = { ticketArg } }, function(src, a)
        local t = T.view(src, a.ticket)
        if not t then return LCore.err('not_found', 'No ticket with that number') end
        A.say(src, line(t))
        A.say(src, t.body)
        if t.response and t.response ~= '' then A.say(src, 'Staff reply: ' .. t.response) end
    end)
    C.register('tedit', { console = false, args = { ticketArg, { name = 'text', type = 'rest' } } },
        function(src, a) return done(T.editOwn(src, a.ticket, a.text)) end)
    C.register('tickets', { perm = 'tickets.view' }, function(src)
        local list = T.queue(src)
        if #list == 0 then return 'No open tickets' end
        for _, t in ipairs(list) do A.say(src, line(t)) end
    end)
    local function staffOp(name, op, text)
        local args = { ticketArg }
        if text then args[2] = { name = 'text', type = 'rest', optional = text == 'optional' } end
        C.register(name, { perm = 'tickets.view', audit = false, args = args }, function(src, a)
            return result(A.Service.perform(src, 'ticket', { op = op, ticket = a.ticket, text = a.text }))
        end)
    end
    staffOp('tclaim', 'claim')
    staffOp('tunclaim', 'unclaim')
    staffOp('treply', 'reply', 'required')
    staffOp('tclose', 'close', 'optional')
end

local reminderOn = false
function T.startReminders()
    if reminderOn then return end
    reminderOn = true
    CreateThread(function()
        while reminderOn do
            Wait(math.max(1, cfg().reminderMinutes) * 60000)
            if LCore.ready then
                local cutoff = A.now() - cfg().reminderAgeMinutes * 60
                local waiting = DB.select("SELECT category FROM lcore_admin_tickets WHERE status = 'new' AND created_at <= ?", { cutoff })
                if #waiting > 0 then
                    for _, s in ipairs(LCore.Platform.getPlayers()) do
                        local n = 0
                        for _, t in ipairs(waiting) do
                            if T.canSee(s, t.category) then n = n + 1 end
                        end
                        if n > 0 then LCore.Notify.tip(s, ('%d ticket(s) waiting for staff'):format(n), 'info') end
                    end
                end
            end
        end
    end)
end

function T.stopReminders() reminderOn = false end
