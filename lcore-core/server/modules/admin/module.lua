-- ACE-protected admin and developer commands. Each needs `command.<name>` (see README).
-- Targets: a server id of someone playing, or c<characterId> for any character (offline too).

local DB, U = LCore.DB, LCore.Util
local ok, err = LCore.ok, LCore.err

local function actorName(src)
    if src == 0 then return 'console' end
    return (LCore.Platform.getName(src) or '?') .. '#' .. src
end

LCore.Modules.register({
    name = 'admin',
    dependsOn = { 'characters' },
    -- Optional: their commands are only added when those modules are running.
    after = { 'economy', 'inventory', 'jobs' },
    onStart = function()
        local Commands = LCore.Commands
        local function adminIf(module, ...)
            if LCore.Modules.isStarted(module) then Commands.admin(...) end
        end

        adminIf('economy', 'givemoney', { usage = '<id|c<charId>> <cash|bank> <amount>', help = 'Give money' }, function(src, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            local res = LCore.Economy.addMoney(t.data.characterId, args[2], args[3], 'admin:' .. actorName(src))
            if not res.ok then return res end
            return ('%s now has %s in %s.'):format(t.data.name, U.formatMoney(res.data.balance), res.data.account)
        end)

        adminIf('economy', 'takemoney', { usage = '<id|c<charId>> <cash|bank> <amount>', help = 'Remove money' }, function(src, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            local res = LCore.Economy.removeMoney(t.data.characterId, args[2], args[3], 'admin:' .. actorName(src))
            if not res.ok then return res end
            return ('%s now has %s in %s.'):format(t.data.name, U.formatMoney(res.data.balance), res.data.account)
        end)

        adminIf('inventory', 'giveitem', { usage = '<id|c<charId>> <item> [count]', help = 'Give an item' }, function(src, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            local res = LCore.Inventory.addItem(t.data.characterId, args[2], args[3] or 1, 'admin:' .. actorName(src))
            if not res.ok then return res end
            return ('%s now has %d x %s.'):format(t.data.name, res.data.count, res.data.item)
        end)

        adminIf('jobs', 'setjob', { usage = '<id|c<charId>> <job> [grade]', help = 'Set a job' }, function(src, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            local res = LCore.Jobs.setJob(t.data.characterId, args[2], args[3] or 0, 'admin:' .. actorName(src))
            if not res.ok then return res end
            return ('%s is now %s (%s).'):format(t.data.name, res.data.label, res.data.gradeLabel)
        end)

        Commands.admin('listchars', { usage = '[username]', help = 'List online characters, or all characters of an account' }, function(src, args)
            local lines = {}
            if args[1] then
                local account = LCore.Accounts.findByUsername(args[1])
                if not account then return err('not_found', 'No account named ' .. args[1] .. '.') end
                lines[#lines + 1] = ('Account %s (#%d):'):format(account.username, U.toInteger(account.id))
                for _, ch in ipairs(LCore.Characters.listForAccount(U.toInteger(account.id))) do
                    lines[#lines + 1] = ('  c%d %s, %d, %s - %s - cash %s / bank %s'):format(ch.id, ch.fullName, ch.age, ch.sex,
                        ch.job or '?', U.formatMoney(ch.cash or 0), U.formatMoney(ch.bank or 0))
                end
                if #lines == 1 then lines[#lines + 1] = '  (no characters)' end
            else
                for _, s in ipairs(LCore.Sessions.all()) do
                    if s.character then
                        lines[#lines + 1] = ('[%d] %s as c%d %s'):format(s.src, s.username or '?', s.character.id, s.character.fullName)
                    else
                        lines[#lines + 1] = ('[%d] %s - %s'):format(s.src, s.username or s.name, s.stage)
                    end
                end
                if #lines == 0 then lines[1] = 'Nobody is connected.' end
            end
            for _, line in ipairs(lines) do Commands.reply(src, line) end
        end)

        Commands.admin('resetpassword', { usage = '<username> <newPassword>', help = 'Set an account password' }, function(src, args)
            local account = LCore.Accounts.findByUsername(args[1])
            if not account then return err('not_found', 'No account named ' .. tostring(args[1]) .. '.') end
            local res = LCore.Accounts.setPassword(U.toInteger(account.id), args[2])
            if not res.ok then return res end
            LCore.Log.info('admin', '%s reset the password of %s', actorName(src), account.username)
            return 'Password updated for ' .. account.username .. '.'
        end)

        Commands.admin('unlockaccount', { usage = '<username>', help = 'Clear a login lockout' }, function(_, args)
            local account = LCore.Accounts.findByUsername(args[1])
            if not account then return err('not_found', 'No account named ' .. tostring(args[1]) .. '.') end
            DB.exec('UPDATE lcore_core_accounts SET failed_attempts = 0, locked_until = 0 WHERE id = ?', { account.id })
            return 'Unlocked ' .. account.username .. '.'
        end)

        Commands.admin('lcore', { help = 'Framework status' }, function(src)
            Commands.reply(src, ('lcore-core v%s - %d session(s), %d playing'):format(LCore.version, #LCore.Sessions.all(), #LCore.Sessions.playing()))
            for _, m in ipairs(LCore.Modules.list()) do
                Commands.reply(src, ('  %-10s %-8s schema v%d%s'):format(m.name, m.state, m.schemaVersion, m.error and (' - ' .. m.error) or ''))
            end
            return ok()
        end)
    end,
})
