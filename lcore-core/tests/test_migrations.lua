LCore.Tests.suite('migrations', function(t)
    local DB, M, Mods = LCore.DB, LCore.Migrations, LCore.Modules
    local moduleName = 'zt_mig_' .. LCore.Tests.helpers.letters(8)
    local tableName = moduleName .. '_things'

    t.cleanup(function()
        DB.exec('DROP TABLE IF EXISTS ' .. tableName)
        DB.exec('DELETE FROM lcore_schema_migrations WHERE module = ?', { moduleName })
        DB.exec("DELETE FROM lcore_schema_migrations WHERE module LIKE 'zt_reg_%'")
        Mods._forget(moduleName .. '_reg')
    end)

    local v1 = { version = 1, name = 'create', up = { 'CREATE TABLE ' .. tableName .. ' (id INTEGER PRIMARY KEY, label TEXT NOT NULL)' } }
    local v2 = { version = 2, name = 'add_colour', up = function(db) db.exec('ALTER TABLE ' .. tableName .. " ADD COLUMN colour TEXT NOT NULL DEFAULT 'red'") end }
    local v3bad = { version = 3, name = 'broken', up = { 'ALTER TABLE ' .. tableName .. ' ADD COLUMN size INTEGER', 'THIS IS NOT SQL' } }

    t.test('first run applies v1', function(a)
        local r = a.ok(M.apply(moduleName, { v1 }))
        a.eq(r.from, 0)
        a.eq(r.to, 1)
        a.eq(r.applied, 1)
        a.truthy(DB.tableExists(tableName))
    end)

    t.test('second run is a no-op', function(a)
        local r = a.ok(M.apply(moduleName, { v1 }))
        a.eq(r.applied, 0)
        a.eq(M.currentVersion(moduleName), 1)
    end)

    t.test('existing data survives an added column', function(a)
        DB.exec('INSERT INTO ' .. tableName .. ' (label) VALUES (?)', { 'kept' })
        local r = a.ok(M.apply(moduleName, { v2, v1 })) -- order in the list does not matter
        a.eq(r.applied, 1)
        a.eq(r.to, 2)
        local row = DB.single('SELECT label, colour FROM ' .. tableName)
        a.eq(row.label, 'kept')
        a.eq(row.colour, 'red')
    end)

    t.test('a failing step rolls back completely', function(a)
        local r = M.apply(moduleName, { v1, v2, v3bad })
        a.fails(r, 'migration_failed')
        a.eq(M.currentVersion(moduleName), 2, 'version unchanged')
        a.falsy(DB.columnExists(tableName, 'size'), 'partial DDL rolled back')
    end)

    t.test('invalid definitions are rejected', function(a)
        a.fails(M.apply(moduleName, { { version = 0, up = 'SELECT 1' } }), 'invalid_migrations')
        a.fails(M.apply(moduleName, { { version = 1, up = 'SELECT 1' }, { version = 1, up = 'SELECT 1' } }), 'invalid_migrations')
        a.fails(M.apply(moduleName, { { version = 1 } }), 'invalid_migrations')
        a.fails(M.apply(moduleName, 'nope'), 'invalid_migrations')
    end)

    t.test('dependency sort orders and reports problems', function(a)
        local sorted, problems = Mods.sortByDependencies({
            { name = 'c', dependsOn = { 'b' } },
            { name = 'a' },
            { name = 'b', dependsOn = { 'a' } },
            { name = 'orphan', dependsOn = { 'missing' } },
            { name = 'x', dependsOn = { 'y' } },
            { name = 'y', dependsOn = { 'x' } },
            { name = 'needsOrphan', dependsOn = { 'orphan' } },
        })
        a.eq(table.concat(sorted, ','), 'a,b,c')
        a.truthy(problems.orphan and problems.orphan:find('missing'), 'missing dependency reported')
        a.truthy(problems.x and problems.y, 'cycle reported')
        a.truthy(problems.needsOrphan, 'failure propagates to dependents')
    end)

    t.test('modules registered after boot migrate and start immediately', function(a)
        local started = false
        local name = moduleName .. '_reg'
        local res = Mods.register({
            name = name,
            dependsOn = { 'characters' },
            migrations = { { version = 1, name = 'noop', up = 'CREATE TABLE IF NOT EXISTS ' .. tableName .. ' (id INTEGER PRIMARY KEY)' } },
            onStart = function() started = true end,
        })
        a.ok(res)
        a.truthy(started)
        a.truthy(Mods.isStarted(name))
        DB.exec('DELETE FROM lcore_schema_migrations WHERE module = ?', { name })
    end)

    t.test('a module with a missing dependency does not start', function(a)
        local name = moduleName .. '_bad'
        a.fails(Mods.register({ name = name, dependsOn = { 'does_not_exist' } }), 'module_failed')
        a.falsy(Mods.isStarted(name))
        Mods._forget(name)
    end)

    t.test('switched-off modules, their dependents and optional dependents', function(a)
        local off, needs, wants, core = moduleName .. '_off', moduleName .. '_needs', moduleName .. '_wants', moduleName .. '_core'
        local modules = LCore.Config.Core.modules
        modules[off], modules[core] = false, false
        t.cleanup(function()
            modules[off], modules[core] = nil, nil
            for _, n in ipairs({ wants, needs, off, core }) do Mods._forget(n) end
        end)

        local started = false
        a.fails(Mods.register({ name = off, onStart = function() started = true end }), 'module_disabled')
        a.falsy(started, 'onStart of a switched-off module never runs')
        a.falsy(Mods.isStarted(off))

        local needsRes = Mods.register({ name = needs, dependsOn = { off } })
        a.fails(needsRes, 'module_failed')
        a.truthy(needsRes.message:find('switched off', 1, true), 'reason names the switched-off dependency')

        a.ok(Mods.register({ name = wants, after = { off } }))
        a.truthy(Mods.isStarted(wants), 'optional dependency does not block start')

        a.ok(Mods.register({ name = core, required = true }))
        a.truthy(Mods.isStarted(core), 'required modules ignore the switch')

        a.eq(Mods.sortByDependencies({ { name = 'b', after = { 'a' } }, { name = 'a' } })[1], 'a', 'after orders when present')
        a.eq(#Mods.sortByDependencies({ { name = 'b', after = { 'gone' } } }), 1, 'after ignores absent modules')
    end)
end)
