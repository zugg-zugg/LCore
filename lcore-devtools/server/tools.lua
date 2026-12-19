-- Developer commands, based on Dashing's dashing_utils (server/coords.lua, server/notify.lua,
-- server/diag.lua), used with his permission. All need the dev.tools permission (the dev and
-- admin roles have it, see lcore-core config/server.lua roles).
--
--   /coords [v3|v4|json|table] [label]   copies your position, says it in chat and logs it
--                                        (category devtools:coords in lcore_core_logs)
--   /notifytest [all|feed|tip|objective|clear|big|banner]
--   /interactdemo                        two interaction points where you stand; again removes them
--   /diag [all|resources|db|me|client|extra]
--
-- Other resources add lines to /diag with a filter on 'devtools:diag':
--   LCore.Hooks.on('devtools:diag', function(lines, src) lines[#lines + 1] = 'shops: 12 loaded' return lines end)

local U = LCore.Util
local PERM = 'dev.tools'
local keyprobes = {}

local coordsRequests = {}
local demoActive = {}

local function chat(src, text)
    LCore.Platform.chat(src, text)
end

-- /coords ----------------------------------------------------------------------------

local function coordsCommand(src, args)
    local words = {}
    for w in tostring(args.rest or ''):gmatch('%S+') do words[#words + 1] = w end
    local fmt = 'v4'
    if words[1] and U.isCoordFormat(words[1]:lower()) then fmt = table.remove(words, 1):lower() end
    local label = table.concat(words, ' '):gsub('[%c|]', ''):sub(1, 48)
    coordsRequests[src] = { fmt = fmt, label = label, at = LCore.Platform.timer() }
    LCore.RPC.push(src, 'devtools:coords', { fmt = fmt })
end

local function coordsCaptured(src, _, p)
    local req = coordsRequests[src]
    coordsRequests[src] = nil
    if not req or LCore.Platform.timer() - req.at > 10000 then return LCore.err('not_asked', 'Use /coords first.') end
    local text = U.formatCoords(req.fmt, p.x, p.y, p.z, p.heading, 2)
    chat(src, req.label ~= '' and (req.label .. ': ' .. text) or text)
    LCore.Log.info('devtools', 'coords %s | %s | %s', LCore.Platform.getName(src) or ('#' .. src), req.label, text)
    LCore.Logs.add('devtools:coords', src, { label = req.label, format = req.fmt, text = text,
        x = p.x, y = p.y, z = p.z, heading = p.heading })
    return LCore.ok({ text = text })
end

-- /notifytest ------------------------------------------------------------------------

local N = LCore.Notify
local notifyTests = {
    feed = function(src)
        N.feed(src, 'The convenience store on Ocean Drive is closed after a disturbance nearby.')
        N.feed(src, 'Your rent of $450 is due on Friday. Pay it at any bank or ATM.', 'Landlord')
    end,
    tip = function(src)
        N.tip(src, 'Water x2', 'add')
        N.tip(src, 'Cigarettes', 'remove')
        N.tip(src, '$250', 'money')
        N.tip(src, '$40 Fuel', 'pay')
        N.tip(src, 'Your pockets are full', 'error')
    end,
    objective = function(src) N.objective(src, 'Go to the ~p~gas station~s~ and meet ~b~Jason~s~.', 0) end,
    clear = function(src) N.clearObjective(src) end,
    big = function(src) N.big(src, 'Wasted', 'You were taken to Vice City General') end,
    banner = function(src) N.banner(src, 'Vice Beach', 'Leonida Keys County') end,
}

-- /diag --------------------------------------------------------------------------------

local function yes(v) return v and 'yes' or 'NO' end

local function resourcesSection(lines)
    lines[#lines + 1] = '# Resources'
    local names = {}
    if type(GetNumResources) == 'function' then
        for i = 0, GetNumResources() - 1 do
            local res = GetResourceByFindIndex(i)
            if res and res:match('^lcore%-') then names[#names + 1] = res end
        end
    end
    table.sort(names)
    for _, res in ipairs(names) do
        local version = type(GetResourceMetadata) == 'function' and GetResourceMetadata(res, 'version', 0) or nil
        lines[#lines + 1] = ('%s %s (%s)'):format(res, version or '?', GetResourceState(res))
    end
    local ok, mods = pcall(function() return LCore.core.listModules() end)
    if ok and type(mods) == 'table' then
        local parts = {}
        for _, m in ipairs(mods) do
            parts[#parts + 1] = ('%s %s%s'):format(m.name, m.state, m.error and (' (' .. m.error .. ')') or '')
        end
        lines[#lines + 1] = 'Modules: ' .. table.concat(parts, ', ')
    end
end

local function dbSection(lines)
    lines[#lines + 1] = '# Database'
    local ok, rows = pcall(LCore.DB.select, 'SELECT module, MAX(version) AS v FROM lcore_schema_migrations GROUP BY module ORDER BY module')
    if not ok then
        lines[#lines + 1] = 'Schemas: could not read (' .. tostring(rows) .. ')'
    else
        local parts = {}
        for _, r in ipairs(rows) do parts[#parts + 1] = ('%s %s'):format(r.module, r.v) end
        lines[#lines + 1] = 'Schemas: ' .. (#parts > 0 and table.concat(parts, ', ') or 'none')
    end
    local since = LCore.Platform.now() - 86400
    local okE, errs = pcall(LCore.DB.select,
        "SELECT category, COUNT(*) AS n FROM lcore_core_logs WHERE category LIKE 'error:%' AND created_at >= ? GROUP BY category ORDER BY n DESC", { since })
    if okE and #errs > 0 then
        local e = {}
        for _, r in ipairs(errs) do e[#e + 1] = ('%s x%s'):format(r.category:sub(7), r.n) end
        lines[#lines + 1] = 'Errors (24 h): ' .. table.concat(e, ', ')
    else
        lines[#lines + 1] = 'Errors (24 h): none'
    end
    lines[#lines + 1] = ('Teleport grace (VimpAllowTeleport): %s'):format(type(VimpAllowTeleport) == 'function' and 'yes (0.3.5+)' or 'no (older VI:MP)')
    local okF, refused, players = pcall(function() return LCore.core.rpcFloodStats() end)
    if okF then lines[#lines + 1] = ('Requests refused for rate: %s (%s players)'):format(tostring(refused), tostring(players)) end
end

local function meSection(lines, src)
    lines[#lines + 1] = '# You'
    local Perm = LCore.Permissions
    local level, _, label = Perm.staffLevel(src)
    local roles = {}
    for k in pairs(Perm.roles(src)) do roles[#roles + 1] = k end
    table.sort(roles)
    lines[#lines + 1] = ('Staff: %s (level %s); roles: %s'):format(label or 'none', level or 0, #roles > 0 and table.concat(roles, ', ') or 'none')
    local perms = {}
    for _, p in ipairs({ 'lcore.admin', 'admin.players', 'admin.ban', 'inventory.giveitem', 'characters.approve', 'dev.tools' }) do
        perms[#perms + 1] = ('%s %s'):format(p, yes(Perm.has(src, p)))
    end
    lines[#lines + 1] = 'Perms: ' .. table.concat(perms, ', ')
    local s = LCore.Sessions.get(src)
    local ch = s and s.character
    local okB, bucket = pcall(GetPlayerRoutingBucket, src)
    lines[#lines + 1] = ('Character: %s; stage %s; bucket %s'):format(ch and ('%s (#%s)'):format(ch.fullName, ch.id) or 'none',
        s and s.stage or '?', okB and tostring(bucket) or '?')
end

local function fmtPos(c)
    return c and ('%.1f, %.1f, %.1f'):format(c.x, c.y, c.z) or 'none'
end

local function askClient(src, name, payload)
    local result
    LCore.RPC.ask(src, name, payload, function(r) result = r end)
    local deadline = LCore.Platform.timer() + 12000
    while result == nil and LCore.Platform.timer() < deadline do Wait(50) end
    return result
end

local function clientSection(lines, src)
    lines[#lines + 1] = '# Client'
    local res = askClient(src, 'devtools:diag', {})
    if not res or not res.ok or type(res.data) ~= 'table' then
        lines[#lines + 1] = 'Client did not answer'
        return
    end
    local info = res.data
    local server = LCore.Platform.getServerCoords(src)
    local c = info.coords
    if not server then
        lines[#lines + 1] = ('Server coords: none; client says %s (LCore uses the client report)'):format(fmtPos(c))
    elseif c then
        local dx, dy, dz = server.x - c.x, server.y - c.y, server.z - c.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        lines[#lines + 1] = ('Server coords: %s, %.1f m from the client (%s)'):format(fmtPos(server), d, d < 5.0 and 'OK' or 'CHECK')
    end
    lines[#lines + 1] = ('Theme: %s'):format(tostring(info.theme))
    local pages = {}
    for res2, p in pairs(info.pages or {}) do pages[#pages + 1] = ('%s %s'):format(res2, p.css and 'OK' or 'NO CSS') end
    table.sort(pages)
    lines[#lines + 1] = 'UI kit loaded by: ' .. (#pages > 0 and table.concat(pages, ', ') or 'no page yet')
    local missing = {}
    for _, name in ipairs(info.missing or {}) do missing[#missing + 1] = tostring(name) end
    lines[#lines + 1] = 'Client functions missing: ' .. (#missing > 0 and table.concat(missing, ', ') or 'none')
end

local function runDiag(src, section)
    local lines = {}
    local all = section == nil or section == 'all'
    if all or section == 'resources' then resourcesSection(lines) end
    if all or section == 'db' then dbSection(lines) end
    if src ~= 0 and (all or section == 'me') then meSection(lines, src) end
    if src ~= 0 and (all or section == 'client') then clientSection(lines, src) end
    if all or section == 'extra' then
        local extra = LCore.Hooks.filter('devtools:diag', {}, src)
        if type(extra) == 'table' and #extra > 0 then
            lines[#lines + 1] = '# Resources say'
            for _, l in ipairs(extra) do lines[#lines + 1] = tostring(l) end
        end
    end
    return lines
end
LCore.DevTools = { runDiag = runDiag }

-- /keyprobe results: printed to the server window and logged, only while a probe runs.
RegisterNetEvent('lcore-devtools:keyprobe', function(lines)
    local src = tonumber(source)
    if not src or not keyprobes[src] or os.time() > keyprobes[src] or type(lines) ~= 'table' then return end
    local name = LCore.Platform.getName(src) or tostring(src)
    local kept = {}
    for i = 1, math.min(#lines, 40) do
        local line = tostring(lines[i]):sub(1, 300)
        LCore.Platform.print(('keyprobe %s: %s'):format(name, line))
        kept[#kept + 1] = line
    end
    LCore.Logs.add('keyprobe', src, { lines = kept })
end)
AddEventHandler('playerDropped', function() keyprobes[tonumber(source)] = nil end)

LCore.Modules.register({
    name = 'devtools',
    onStart = function()
        local C = LCore.Commands

        C.register('coords', {
            perm = PERM, console = false, help = 'Copy and log your position',
            args = { { name = 'rest', type = 'rest', optional = true, max = 64 } },
            usage = '/coords [v3|v4|json|table] [label]',
        }, coordsCommand)

        LCore.RPC.register('devtools:coords', {
            stage = 'any',
            rate = { max = 5, per = 10000 },
            schema = { x = { type = 'number' }, y = { type = 'number' }, z = { type = 'number' }, heading = { type = 'number' } },
        }, function(src, session, p)
            if not LCore.Permissions.has(src, PERM) then return LCore.err('forbidden', 'Not allowed.') end
            for _, k in ipairs({ 'x', 'y', 'z', 'heading' }) do
                if math.abs(p[k]) >= 100000 then return LCore.err('invalid_position', 'Position out of range.') end
            end
            return coordsCaptured(src, session, p)
        end)

        C.register('notifytest', {
            perm = PERM, console = false, help = 'Show each kind of notification',
            args = { { name = 'which', type = 'choice', optional = true, default = 'all',
                choices = { 'all', 'feed', 'tip', 'objective', 'clear', 'big', 'banner' } } },
        }, function(src, args)
            if args.which == 'all' then
                for _, name in ipairs({ 'banner', 'feed', 'tip', 'objective' }) do notifyTests[name](src) end
            else
                notifyTests[args.which](src)
            end
        end)

        C.register('keyprobe', {
            perm = PERM, console = false, throttle = 2000, help = 'Show which game controls each key triggers',
            args = { { name = 'seconds', type = 'integer', optional = true, min = 5, max = 60 } },
        }, function(src, args)
            local seconds = args.seconds or 20
            keyprobes[src] = os.time() + seconds + 10
            LCore.Log.info('devtools', 'keyprobe for %s: %d s', LCore.Platform.getName(src) or src, seconds)
            LCore.RPC.push(src, 'devtools:keyprobe', { seconds = seconds })
            return ('Key probe running for %d s. Results go to the server window and the keyprobe log.'):format(seconds)
        end)

        C.register('interactdemo', { perm = PERM, console = false, help = 'Place two test interaction points' }, function(src)
            demoActive[src] = not demoActive[src] or nil
            LCore.RPC.push(src, 'devtools:interactDemo', { on = demoActive[src] == true })
        end)

        C.register('diag', {
            perm = PERM, help = 'Versions, schemas, errors, roles and client checks',
            args = { { name = 'section', type = 'choice', optional = true,
                choices = { 'all', 'resources', 'db', 'me', 'client', 'extra' } } },
        }, function(src, args)
            local lines = runDiag(src, args.section)
            LCore.Log.info('devtools', 'diag for %s:', src == 0 and 'console' or (LCore.Platform.getName(src) or tostring(src)))
            for _, l in ipairs(lines) do
                LCore.Log.info('devtools', '  %s', l)
                if src ~= 0 then chat(src, l) end
            end
            LCore.Logs.add('devtools:diag', src, { lines = lines })
        end)
    end,
})

RegisterNetEvent('lcore-devtools:demoPicked', function(data)
    local src = tonumber(source)
    if not src or not demoActive[src] or not LCore.Permissions.has(src, PERM) then return end
    local picked = type(data) == 'table' and type(data.args) == 'string' and data.args:sub(1, 48) or '?'
    chat(src, 'Interact demo: ' .. picked)
end)

AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    if src then
        coordsRequests[src] = nil
        demoActive[src] = nil
    end
end)
