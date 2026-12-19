-- Logs: category policies (severity, retention), filters, the forward reader, retention and
-- the money events other resources write. Staff-command logging needs players: harness/utils_flow.lua.
LCore.Tests.suite('logs', function(t)
    local Logs, DB = LCore.Logs, LCore.DB
    local letters = LCore.Tests.helpers.letters
    local cfg = LCore.Config.Server.logs

    local function clear(like)
        t.cleanup(function() DB.exec('DELETE FROM lcore_core_logs WHERE category LIKE ?', { like }) end)
    end

    t.test('severity comes from config, exact names before families', function(a)
        local saved = cfg.categories
        cfg.categories = { ['zt_fam:*'] = { severity = 'warn', retainDays = 3 }, ['zt_fam:exact'] = { severity = 'high' } }
        Logs.define('zt_mod:thing', { severity = 'notice', retainDays = 2 })
        Logs.define('zt_fam:exact', { severity = 'info' })
        t.cleanup(function() cfg.categories = saved Logs.define('zt_none', {}) end)
        a.eq(Logs.policy('zt_fam:other').severity, 'warn')
        a.eq(Logs.policy('zt_fam:other').retainDays, 3)
        a.eq(Logs.policy('zt_fam:exact').severity, 'high', 'config beats a module default')
        a.eq(Logs.policy('zt_fam:exact').retainDays, 3, 'the family fills what the exact entry leaves out')
        a.eq(Logs.policy('zt_mod:thing').severity, 'notice', 'module default when config is silent')
        a.eq(Logs.policy('zt_plain').severity, 'info')
        a.eq(Logs.policy('zt_plain').retainDays, cfg.retainDays)
    end)

    t.test('rows carry severity, and character/account from data when no player', function(a)
        local cat = 'zt_row:' .. letters(6)
        clear('zt_row:%')
        Logs.define(cat, { severity = 'high' })
        a.truthy(Logs.add(cat, nil, { character = 42, accountId = 7, amount = 5 }))
        local row = Logs.recent({ category = cat })[1]
        a.eq(row.severity, 'high')
        a.eq(LCore.Util.toInteger(row.character_id), 42)
        a.eq(LCore.Util.toInteger(row.account_id), 7)
        a.eq(#Logs.recent({ category = cat, minSeverity = 'critical' }), 0)
        a.eq(#Logs.recent({ category = cat, minSeverity = 'warn' }), 1)
        a.eq(#Logs.recent({ characterId = 42, category = 'zt_row:%' }), 1)
    end)

    t.test('readers page forward by id without gaps or repeats', function(a)
        local cat = 'zt_after:' .. letters(6)
        clear('zt_after:%')
        local start = Logs.recent({ limit = 1 })[1]
        local lastId = start and LCore.Util.toInteger(start.id) or 0
        for i = 1, 5 do Logs.add(cat, nil, { n = i }) end
        local seen = {}
        for _ = 1, 3 do
            local rows = Logs.after(lastId, 2, { category = cat })
            for _, r in ipairs(rows) do
                seen[#seen + 1] = json.decode(r.data).n
                lastId = LCore.Util.toInteger(r.id)
            end
        end
        a.eq(table.concat(seen, ','), '1,2,3,4,5')
        a.eq(#Logs.after(lastId, 10, { category = cat }), 0)
    end)

    t.test('retention removes old rows per category and keeps the rest', function(a)
        local saved = { cats = cfg.categories, days = cfg.retainDays, chunk = cfg.purgeChunk }
        cfg.categories = { ['zt_keep:*'] = { retainDays = 365 }, ['zt_short:*'] = { retainDays = 1 }, ['zt_short:long'] = { retainDays = 10 } }
        cfg.retainDays, cfg.purgeChunk = 30, 100
        t.cleanup(function() cfg.categories, cfg.retainDays, cfg.purgeChunk = saved.cats, saved.days, saved.chunk end)
        clear('zt_keep:%') clear('zt_short:%') clear('zt_dflt:%')
        Logs.flush()
        local now = LCore.Platform.now()
        local day = 86400
        local function put(cat, age)
            DB.insertRow('lcore_core_logs', { created_at = now - age, category = cat, severity = 'info', resource = 'zt' })
        end
        for _ = 1, 250 do put('zt_dflt:old', 40 * day) end  -- several chunks
        put('zt_dflt:new', 5 * day)
        put('zt_keep:old', 200 * day)
        put('zt_keep:ancient', 400 * day)
        put('zt_short:old', 2 * day)
        put('zt_short:new', 3600)
        put('zt_short:long', 5 * day)
        Logs.purge(now)
        local function count(cat)
            return LCore.Util.toInteger(DB.value('SELECT COUNT(*) AS n FROM lcore_core_logs WHERE category = ?', { cat }, 'n'))
        end
        a.eq(count('zt_dflt:old'), 0, 'default retention')
        a.eq(count('zt_dflt:new'), 1)
        a.eq(count('zt_keep:old'), 1, 'longer retention keeps it')
        a.eq(count('zt_keep:ancient'), 0)
        a.eq(count('zt_short:old'), 0, 'shorter retention removes it')
        a.eq(count('zt_short:new'), 1)
        a.eq(count('zt_short:long'), 1, 'an exact entry inside a family keeps its own retention')
    end)

end)
