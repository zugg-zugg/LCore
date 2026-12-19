-- ACE-protected admin and developer commands. Each needs `command.<name>` in server.cfg.
-- Targets: a server id of someone playing, or c<characterId> for any character (offline too).
-- Money, item and job commands call those resources and answer when one is not running.

local U = LCore.Util
local err = LCore.err

local Economy = LCore.use('lcore-economy')
local Inventory = LCore.use('lcore-inventory')
local Jobs = LCore.use('lcore-jobs')

local function actorName(src)
    if src == 0 then return 'console' end
    return (LCore.Platform.getName(src) or '?') .. '#' .. src
end

LCore.Modules.register({
    name = 'admin',
    dependsOn = { 'characters' },
    onStart = function()
        local Commands = LCore.Commands
        -- The command exists always; it answers when its module is not running.
        local function adminIf(module, name, opts, handler)
            Commands.admin(name, opts, function(...)
                if not LCore.Modules.isStarted(module) then
                    return err('module_off', ('The %s module is not running.'):format(module))
                end
                return handler(...)
            end)
        end

        adminIf('economy', 'givemoney', { usage = '<id|c<charId>> <cash|bank> <amount>', help = 'Give money' }, function(src, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            local res = Economy.addMoney(t.data.characterId, args[2], args[3], 'admin:' .. actorName(src))
            if not res.ok then return res end
            return ('%s now has %s in %s.'):format(t.data.name, U.formatMoney(res.data.balance), res.data.account)
        end)

        adminIf('economy', 'takemoney', { usage = '<id|c<charId>> <cash|bank> <amount>', help = 'Remove money' }, function(src, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            local res = Economy.removeMoney(t.data.characterId, args[2], args[3], 'admin:' .. actorName(src))
            if not res.ok then return res end
            return ('%s now has %s in %s.'):format(t.data.name, U.formatMoney(res.data.balance), res.data.account)
        end)

        adminIf('inventory', 'giveitem', { usage = '<id|c<charId>> <item> [count]', help = 'Give an item' }, function(src, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            local res = Inventory.addItem(t.data.characterId, args[2], args[3] or 1, 'admin:' .. actorName(src))
            if not res.ok then return res end
            return ('%s now has %d x %s.'):format(t.data.name, res.data.count, res.data.item)
        end)

        adminIf('jobs', 'setjob', { usage = '<id|c<charId>> <job> [grade]', help = 'Set a job' }, function(src, args)
            local t = Commands.resolveTarget(args[1])
            if not t.ok then return t end
            local res = Jobs.setJob(t.data.characterId, args[2], args[3] or 0, 'admin:' .. actorName(src))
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

        Commands.admin('resetpassword', { usage = '<username> <newPassword>', help = 'Set an account password', secret = { 2 } }, function(src, args)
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
            LCore.Accounts.unlock(account.id)
            return 'Unlocked ' .. account.username .. '.'
        end)
    end,
})
