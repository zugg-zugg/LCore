-- The staff panel through the network layer (lcore-admin): two players, one staff.

LCore.Tests.suite('admin flow (harness)', function(t)
    local H = Harness
    local letters = LCore.Tests.helpers.letters
    local pass = 'Admin1234pass'
    local function join(id, name)
        H.connect(id, name, 'license:adm' .. id .. letters(6))
        H.rpc(id, 'session:ready', {})
        local user = 'adm_' .. letters(8)
        H.rpc(id, 'auth:register', { username = user, password = pass })
        local r = H.rpc(id, 'characters:create', { firstName = 'Adm' .. letters(5), lastName = 'Tester', age = 30, sex = 'male',
            backstory = 'Here to test the staff panel and nothing else at all.' })
        H.rpc(id, 'characters:select', { id = r.data.character.id })
        return user
    end

    local staffUser = join(71, 'Staffer')
    local playerUser = join(72, 'Player')
    H.aces[71] = { ['*'] = true }

    t.test('staff open the panel with their permissions; players see only the basics', function(a)
        local ctx = a.ok(H.rpc(71, 'admin:open', {}))
        a.truthy(ctx.allowed['admin.ban'], 'staff may ban')
        a.truthy(ctx.allowed['admin.noclip'], 'staff may noclip')
        a.eq(#ctx.categories, #H.env('lcore-admin').LCore.Config.Admin.tickets.categories)
        local mine = a.ok(H.rpc(72, 'admin:open', {}))
        a.falsy(mine.allowed['admin.ban'])
        local list = a.ok(H.rpc(72, 'admin:players', {}))
        a.eq(#list, 0, 'players get no player list')
    end)

    t.test('player list and a player page', function(a)
        local list = a.ok(H.rpc(71, 'admin:players', {}))
        local found = false
        for _, p in ipairs(list) do if p.id == 72 then found = true end end
        a.truthy(found, 'player 72 listed')
        local page = a.ok(H.rpc(71, 'admin:player', { args = { 72 } }))
        a.truthy(page.ok, page.msg)
        a.truthy(tostring(page.data.account):find(playerUser, 1, true), tostring(page.data.account))
        a.truthy(page.data.character)
    end)

    t.test('freeze and bring tell the player\'s game; a player cannot do it', function(a)
        for id, p in pairs({ [71] = { x = 100.0, y = 100.0, z = 10.0 }, [72] = { x = 140.0, y = 100.0, z = 10.0 } }) do
            H.positions[id] = p
            H.rpc(id, 'characters:position', { x = p.x, y = p.y, z = p.z, heading = 0.0 })
        end
        Wait(3000)
        H.clearEvents()
        local r = a.ok(H.rpc(71, 'admin:action', { args = { 'freeze_player', 72 } }))
        a.truthy(r.ok, r.msg)
        a.eq(H.pushes(72, 'admin:freeze')[1].on, true)
        r = a.ok(H.rpc(71, 'admin:action', { args = { 'bring_player', 72 } }))
        a.truthy(r.ok, r.msg)
        a.truthy(H.pushes(72, 'admin:teleport')[1], 'teleport sent')
        local denied = a.ok(H.rpc(72, 'admin:action', { args = { 'freeze_player', 71 } }))
        a.falsy(denied.ok)
    end)

    t.test('a player sends a ticket; staff claim and close it', function(a)
        local r = a.ok(H.rpc(72, 'admin:ticketSubmit', { args = { { category = 'question', body = 'How do I open my inventory?' } } }))
        a.truthy(r.ok, r.msg)
        local q = a.ok(H.rpc(71, 'admin:tickets', { args = { 'queue' } }))
        local id
        for _, tk in ipairs(q) do if tk.body == 'How do I open my inventory?' then id = tk.id end end
        a.truthy(id, 'ticket in queue')
        a.truthy(a.ok(H.rpc(71, 'admin:ticketStaff', { args = { 'claim', id } })).ok)
        a.truthy(a.ok(H.rpc(71, 'admin:ticketStaff', { args = { 'close', id, 'Press I.' } })).ok)
        local mine = a.ok(H.rpc(72, 'admin:tickets', { args = { 'mine' } }))
        a.eq(mine[1].status, 'closed')
    end)

    t.test('a ban drops the player and blocks the account at login', function(a)
        local r = a.ok(H.rpc(71, 'admin:action', { args = { 'ban', 72, { length = '1d', reason = 'flow test' } } }))
        a.truthy(r.ok, r.msg)
        Wait(500)
        a.truthy(H.dropped[72], 'player dropped')
        H.connect(73, 'Player', 'license:other' .. letters(6))
        H.rpc(73, 'session:ready', {})
        -- The account's banned flag stops the login itself, with the ban's own message.
        local login = H.rpc(73, 'auth:login', { username = playerUser, password = pass })
        a.fails(login, 'account_banned')
        a.truthy(login.message:find('Banned', 1, true), tostring(login.message))
        a.falsy(LCore.Sessions.get(73).accountId, 'not logged in')
    end)

    t.test('the log tab finds staff actions', function(a)
        local rows = a.ok(H.rpc(71, 'admin:log', { args = { 'admin:ban' } }))
        a.truthy(#rows >= 1, 'ban logged')
        local ban
        for _, r in ipairs(rows) do if not ban and r.category == 'admin:ban' then ban = json.decode(r.data) end end   -- newest first
        a.truthy(ban and ban.via == 'game' and ban.actor:find('#71', 1, true), 'who banned, from the panel')
        a.truthy(ban.target, 'the character acted on')
    end)

    t.cleanup(function()
        H.disconnect(71, 'done')
        H.disconnect(73, 'done')
        H.aces[71] = nil
    end)
end)
