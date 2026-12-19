-- Help pages staff write and players read (/help, and the panel's Help tab). Ported from
-- Dashing's dashing_admin (server/help.lua), used with his permission.

local A, DB, U = LCore.Admin, LCore.DB, LCore.Util

local H = {}
A.Help = H

local function cfg() return A.cfg().help end

local function get(id)
    id = U.toInteger(id)
    return id and DB.single('SELECT * FROM lcore_admin_help WHERE id = ?', { id }) or nil
end

local function editor(src) return A.can(src, 'help.edit') end
local function visible(p) return U.toInteger(p.hidden) == 0 and p.deleted_at == nil end

local function touched(src, p, what)
    A.log('help_' .. what, src, nil, { page = U.toInteger(p.id), title = p.title, ok = true })
    LCore.Hooks.emit('admin:helpChanged', U.toInteger(p.id), what)
    if A.pushRefresh then A.pushRefresh('help') end
end

local function clean(s, max) return U.trim(tostring(s or '')):sub(1, max) end

function H.list(src)
    local rows = DB.select('SELECT id, title, category, hidden, deleted_at, position, updated_by, updated_at FROM lcore_admin_help ORDER BY position ASC, id ASC')
    if editor(src) then return rows end
    local out = {}
    for _, p in ipairs(rows) do if visible(p) then out[#out + 1] = p end end
    return out
end

function H.get(src, id)
    local p = get(id)
    if not p then return nil end
    if not visible(p) and not editor(src) then return nil end
    return p
end

function H.save(src, data)
    if not editor(src) then return false, 'You can\'t edit help pages' end
    data = type(data) == 'table' and data or {}
    local title = clean(data.title, cfg().maxTitle)
    if title == '' then title = 'Untitled' end
    local cat = clean(data.category, cfg().maxCategory)
    local content = tostring(data.content or ''):sub(1, cfg().maxContent)
    local by = A.actor(src).name or 'unknown'
    local now = A.now()
    if data.id then
        local p = get(data.id)
        if not p then return false, 'No page with that number' end
        DB.exec('UPDATE lcore_admin_help SET title = ?, category = ?, content = ?, updated_by = ?, updated_at = ? WHERE id = ?',
            { title, cat, content, by, now, p.id })
        p = get(p.id)
        touched(src, p, 'edit')
        return true, 'Page saved', U.toInteger(p.id)
    end
    local position = (U.toInteger(DB.value('SELECT MAX(position) AS m FROM lcore_admin_help', nil, 'm')) or 0) + 1
    local id = DB.insert([[INSERT INTO lcore_admin_help (title, category, content, position, hidden, updated_by, created_at, updated_at)
        VALUES (?, ?, ?, ?, 0, ?, ?, ?)]], { title, cat, content, position, by, now, now })
    if not id then return false, 'The page couldn\'t be saved' end
    touched(src, get(id), 'create')
    return true, ('Page #%d created'):format(id), id
end

local function field(src, id, changes)
    local p = get(id)
    if not p then return false, 'No page with that number' end
    local merged = { id = p.id, title = p.title, category = p.category, content = p.content }
    for k, v in pairs(changes(p)) do merged[k] = v end
    return H.save(src, merged)
end

local Ops = {}
Ops.title = function(src, id, text) return field(src, id, function() return { title = text } end) end
Ops.category = function(src, id, text) return field(src, id, function() return { category = text } end) end
Ops.clear = function(src, id) return field(src, id, function() return { content = '' } end) end
Ops.add = function(src, id, text)
    if U.trim(text or '') == '' then return false, 'Write the text to add' end
    return field(src, id, function(p) return { content = p.content == '' and text or (p.content .. '\n' .. text) } end)
end

Ops.hide = function(src, id)
    local p = get(id)
    if not p then return false, 'No page with that number' end
    if p.deleted_at then return false, 'Restore the page first' end
    local hidden = U.toInteger(p.hidden) == 0 and 1 or 0
    DB.exec('UPDATE lcore_admin_help SET hidden = ? WHERE id = ?', { hidden, p.id })
    touched(src, p, hidden == 1 and 'hide' or 'unhide')
    return true, hidden == 1 and 'Page hidden from players' or 'Page visible again'
end

Ops.delete = function(src, id)
    local p = get(id)
    if not p or p.deleted_at then return false, 'No page with that number' end
    DB.exec('UPDATE lcore_admin_help SET deleted_at = ? WHERE id = ?', { A.now(), p.id })
    touched(src, p, 'delete')
    return true, 'Page moved to trash'
end

Ops.restore = function(src, id)
    local p = get(id)
    if not p or not p.deleted_at then return false, 'That page isn\'t in the trash' end
    DB.exec('UPDATE lcore_admin_help SET deleted_at = NULL WHERE id = ?', { p.id })
    touched(src, p, 'restore')
    return true, 'Page restored'
end

Ops.purge = function(src, id)
    if not A.can(src, 'help.purge') then return false, 'You can\'t permanently delete pages' end
    local p = get(id)
    if not p or not p.deleted_at then return false, 'Move the page to trash first' end
    DB.exec('DELETE FROM lcore_admin_help WHERE id = ?', { p.id })
    touched(src, p, 'purge')
    return true, 'Page permanently deleted'
end

local function move(src, id, dir)
    local p = get(id)
    if not p then return false, 'No page with that number' end
    local other
    if dir == 'up' then
        other = DB.single('SELECT * FROM lcore_admin_help WHERE position < ? ORDER BY position DESC LIMIT 1', { p.position })
    else
        other = DB.single('SELECT * FROM lcore_admin_help WHERE position > ? ORDER BY position ASC LIMIT 1', { p.position })
    end
    if not other then return false, 'Already at the ' .. (dir == 'up' and 'top' or 'bottom') end
    DB.transaction(function()
        DB.exec('UPDATE lcore_admin_help SET position = ? WHERE id = ?', { other.position, p.id })
        DB.exec('UPDATE lcore_admin_help SET position = ? WHERE id = ?', { p.position, other.id })
    end)
    touched(src, p, 'move')
    return true, 'Moved ' .. dir
end

Ops.up = function(src, id) return move(src, id, 'up') end
Ops.down = function(src, id) return move(src, id, 'down') end

function H.edit(src, op, id, text)
    if not editor(src) then return false, 'You can\'t edit help pages' end
    local fn = Ops[op]
    if not fn then return false, 'Unknown edit' end
    return fn(src, id, text)
end

-- Each change logs itself above (admin:help_create, help_edit, help_hide...).
A.Service.define('help_save', { perm = 'help.edit', log = false, run = function(actor, _, p)
    local good, msg, id = H.save(actor, p)
    return good, msg, { page = id }
end })
A.Service.define('help_edit', { perm = 'help.edit', log = false, run = function(actor, _, p) return H.edit(actor, p.op, p.page, p.text) end })

local function result(r) if r.ok then return LCore.ok({ message = r.data.message }) end return r end

function H.commands()
    local C = LCore.Commands
    C.register('help', { args = { { name = 'page', type = 'integer', min = 1, optional = true } } }, function(src, a)
        if a.page then
            local p = H.get(src, a.page)
            if not p then return LCore.err('not_found', 'No help page with that number') end
            A.say(src, ('== %s =='):format(p.title))
            local lines = {}
            for para in (p.content .. '\n'):gmatch('(.-)\n') do lines[#lines + 1] = para end
            for i, l in ipairs(lines) do
                if i > cfg().chatLines then
                    A.say(src, ('(%d more lines)'):format(#lines - cfg().chatLines))
                    break
                end
                if l ~= '' then A.say(src, l) end
            end
            return
        end
        local list = H.list(src)
        if #list == 0 then return 'No help pages yet' end
        local order, groups = {}, {}
        for _, p in ipairs(list) do
            local c = (p.category and p.category ~= '') and p.category or 'General'
            if not groups[c] then groups[c] = {}; order[#order + 1] = c end
            local flag = p.deleted_at and ' (trash)' or (U.toInteger(p.hidden) == 1 and ' (hidden)' or '')
            groups[c][#groups[c] + 1] = ('#%d %s%s'):format(U.toInteger(p.id), p.title, flag)
        end
        for _, c in ipairs(order) do A.say(src, c .. ': ' .. table.concat(groups[c], ', ')) end
        A.say(src, '/help <number> to read a page')
    end)
    C.register('helpnew', { perm = 'help.edit', audit = false, args = { { name = 'title', type = 'rest' } } },
        function(src, a) return result(A.Service.perform(src, 'help_save', { title = a.title })) end)
    C.register('helpedit', {
        perm = 'help.edit',
        audit = false,
        args = {
            { name = 'page', type = 'integer', min = 1 },
            { name = 'action', type = 'choice', choices = { 'title', 'category', 'add', 'clear', 'hide', 'delete', 'restore', 'purge', 'up', 'down' } },
            { name = 'text', type = 'rest', optional = true },
        },
    }, function(src, a) return result(A.Service.perform(src, 'help_edit', { op = a.action, page = a.page, text = a.text or '' })) end)
end
