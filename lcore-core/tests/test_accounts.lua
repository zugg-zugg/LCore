LCore.Tests.suite('accounts and characters', function(t)
    local A, C, DB = LCore.Accounts, LCore.Characters, LCore.DB
    local H = LCore.Tests.helpers

    local created = {}
    local function purgeCharacters(id)
        for _, row in ipairs(DB.select('SELECT id FROM lcore_core_characters WHERE account_id = ?', { id })) do
            DB.exec('DELETE FROM lcore_economy_money WHERE character_id = ?', { row.id })
            DB.exec('DELETE FROM lcore_jobs_characters WHERE character_id = ?', { row.id })
            for _, c in ipairs(DB.select("SELECT id FROM lcore_inventory_containers WHERE owner_type = 'character' AND owner_id = ?", { tostring(row.id) })) do
                DB.exec('DELETE FROM lcore_inventory_slots WHERE container_id = ?', { c.id })
                DB.exec('DELETE FROM lcore_inventory_containers WHERE id = ?', { c.id })
            end
            DB.exec('DELETE FROM lcore_economy_ledger WHERE character_id = ?', { row.id })
        end
        DB.exec('DELETE FROM lcore_core_characters WHERE account_id = ?', { id })
    end
    t.cleanup(function()
        for _, id in ipairs(created) do
            purgeCharacters(id)
            DB.exec('DELETE FROM lcore_core_accounts WHERE id = ?', { id })
        end
    end)

    local username = 'zt_' .. H.letters(10)
    local accountId

    t.test('register stores a hash, never the password', function(a)
        H.withFastHashing(function()
            local r = a.ok(A.register(username, 'Passw0rd!', ''))
            accountId = r.id
            created[#created + 1] = r.id
        end)
        local row = DB.single('SELECT password_hash FROM lcore_core_accounts WHERE id = ?', { accountId })
        a.truthy(row.password_hash:match('^pbkdf2%-sha256%$'))
        a.falsy(row.password_hash:find('Passw0rd!', 1, true))
    end)

    t.test('usernames are unique regardless of case', function(a)
        H.withFastHashing(function()
            a.fails(A.register(username:upper(), 'Passw0rd!', ''), 'username_taken')
        end)
    end)

    t.test('login accepts the right password and rejects others', function(a)
        H.withFastHashing(function()
            local r = a.ok(A.authenticate(username, 'Passw0rd!'))
            a.eq(r.id, accountId)
            a.ok(A.authenticate('  ' .. username:upper() .. ' ', 'Passw0rd!'), 'case/whitespace-insensitive username')
            a.fails(A.authenticate(username, 'wrong-pass1'), 'invalid_credentials')
            a.fails(A.authenticate('zt_nobody_' .. H.letters(6), 'Passw0rd!'), 'invalid_credentials')
        end)
    end)

    t.test('repeated failures lock the account', function(a)
        local cfg = LCore.Config.Server.accounts
        H.withFastHashing(function()
            for _ = 1, cfg.lockAfterFailedLogins do A.authenticate(username, 'wrong-pass1') end
            a.fails(A.authenticate(username, 'Passw0rd!'), 'account_locked')
        end)
        DB.exec('UPDATE lcore_core_accounts SET locked_until = 0, failed_attempts = 0 WHERE id = ?', { accountId })
    end)

    t.test('password change requires the current password', function(a)
        H.withFastHashing(function()
            a.fails(A.changePassword(accountId, 'nope1234', 'NewPassw0rd'), 'invalid_credentials')
            a.ok(A.changePassword(accountId, 'Passw0rd!', 'NewPassw0rd'))
            a.ok(A.authenticate(username, 'NewPassw0rd'))
        end)
    end)

    local story = 'Raised in a small coastal town, came to the city looking for work.'

    t.test('character creation validates and normalises', function(a)
        local ch = a.ok(C.create(accountId, { firstName = 'zelda', lastName = "o'test" .. H.letters(3), age = 27, sex = 'female', backstory = story }))
        a.eq(ch.firstName, 'Zelda')
        a.truthy(ch.lastName:match("^O'Test"))
        a.eq(ch.age, 27)
        a.eq(ch.accountId, accountId)
        a.fails(C.create(accountId, { firstName = 'Zelda', lastName = 'X', age = 27, sex = 'female', backstory = story }), 'invalid_name')
    end)

    t.test('full names are unique across all accounts', function(a)
        local first = 'Uniq' .. H.letters(5)
        a.ok(C.create(accountId, { firstName = first, lastName = 'Person', age = 30, sex = 'male', backstory = story }))
        a.fails(C.create(accountId, { firstName = first:upper(), lastName = 'person', age = 30, sex = 'male', backstory = story }), 'name_taken')
    end)

    t.test('character limit per account', function(a)
        local max = LCore.Config.Core.characters.maxPerAccount
        for _ = C.countForAccount(accountId) + 1, max do
            a.ok(C.create(accountId, { firstName = 'Fill' .. H.letters(5), lastName = 'Er', age = 40, sex = 'male', backstory = story }))
        end
        a.fails(C.create(accountId, { firstName = 'Over' .. H.letters(5), lastName = 'Limit', age = 40, sex = 'male', backstory = story }), 'character_limit')
    end)

    t.test('characters are only visible and deletable by their owner', function(a)
        local list = C.listForAccount(accountId)
        a.truthy(#list > 0)
        a.truthy(list[1].cash ~= nil and list[1].job ~= nil, 'summary providers added fields')
        local target = list[1]
        a.fails(C.delete(accountId + 100000, target.id, target.fullName), 'not_found')
        a.fails(C.delete(accountId, target.id, 'Wrong Name'), 'confirm_mismatch')
        a.ok(C.delete(accountId, target.id, target.fullName:lower()))
        a.eq(C.get(target.id), nil)
        a.eq(DB.single('SELECT character_id FROM lcore_economy_money WHERE character_id = ?', { target.id }), nil, 'economy row cleaned up')
        -- The ledger is kept on purpose for audits; remove this test's rows.
        DB.exec('DELETE FROM lcore_economy_ledger WHERE character_id = ?', { target.id })
    end)

    t.test('beforeCreate hook can veto', function(a)
        local id = LCore.Hooks.on('character:beforeCreate', function(_, input)
            if input.firstName == 'Vetoed' then return false, 'No vetoes allowed.' end
        end)
        purgeCharacters(accountId)
        local res = C.create(accountId, { firstName = 'Vetoed', lastName = 'Name' .. H.letters(3), age = 30, sex = 'male', backstory = story })
        LCore.Hooks.off(id)
        a.fails(res, 'rejected')
        a.eq(res.message, 'No vetoes allowed.')
    end)
end)
