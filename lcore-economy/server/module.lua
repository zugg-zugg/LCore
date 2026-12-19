-- Economy: per-character cash and bank, transfers, and the shared transaction ledger.
-- Every change is atomic (one transaction covering the balance update and its ledger row),
-- validated (positive whole amounts, whitelisted accounts, no overdrafts) and logged.
-- CHECK constraints make a negative balance impossible even if a bug slipped through.
--
-- Cash is an item (from Dashing's dashing_inventory): the cash item in the character's
-- pockets, kept by lcore-inventory. This module keeps the bank; cash calls go to the
-- inventory, which writes the ledger row and emits money:changed for cash. The old cash
-- column stays at 0 (its balances moved into pockets with lcore-inventory 2.0).
--
-- Hook emitted after commit: money:changed (characterId, account, delta, newBalance, reason)
-- Other resources use it through exports['lcore-economy'] (server/api.lua).

local DB, U, V = LCore.DB, LCore.Util, LCore.Validate
local ok, err = LCore.ok, LCore.err

local E = {}
LCore.Economy = E

E.ACCOUNTS = { cash = true, bank = true }

local function cfg() return LCore.Config.Economy end

local Inventory = LCore.use('lcore-inventory')

-- Calls lcore-inventory for cash; aborts with a clear reason when it is not running.
local function cash(fn, ...)
    local good, res = pcall(Inventory[fn], ...)
    if not good then
        local a = DB.parseAbort(res)
        if a then DB.abort(a.code, a.message, a.details) end
        DB.abort('inventory_off', 'Cash is unavailable right now (the inventory is not running).')
    end
    return res
end

local function cashOf(characterId)
    local good, n = pcall(Inventory.getCash, characterId)
    return good and U.toInteger(n) or 0
end

local function cleanReason(reason)
    if type(reason) ~= 'string' then return 'unspecified' end
    reason = U.trim(reason)
    if reason == '' then return 'unspecified' end
    return reason:sub(1, 64)
end

local function resolveCharacter(characterId)
    local id = U.toInteger(characterId)
    if not id or not LCore.Characters.exists(id) then
        return err('unknown_character', 'Character not found.')
    end
    return ok(id)
end

-- Creates the wallet row if missing (characters made before this module was installed).
function E.ensureWallet(characterId)
    if DB.single('SELECT character_id FROM lcore_economy_money WHERE character_id = ?', { characterId }) then return end
    DB.exec('INSERT INTO lcore_economy_money (character_id, cash, bank, updated_at) VALUES (?, 0, ?, ?)',
        { characterId, cfg().startingBank, U.now() })
    E.log(characterId, 'money', 'bank', cfg().startingBank, cfg().startingBank, 'starting_balance')
end

-- Ledger row. Used for money and (by the inventory module) for items.
function E.log(characterId, kind, subject, delta, balanceAfter, reason, relatedCharacterId)
    DB.exec([[INSERT INTO lcore_economy_ledger
        (character_id, kind, subject, delta, balance_after, reason, related_character_id, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)]],
        { characterId, kind, subject, delta, balanceAfter, cleanReason(reason), relatedCharacterId or 0, U.now() })
end

local function balanceOf(characterId, account)
    return U.toInteger(DB.value(('SELECT %s AS v FROM lcore_economy_money WHERE character_id = ?'):format(account), { characterId }, 'v')) or 0
end

local function notifyChange(characterId, account, delta, newBalance, reason)
    LCore.Hooks.emit('money:changed', characterId, account, delta, newBalance, reason)
    local s = LCore.Sessions.findByCharacter(characterId)
    if s then LCore.RPC.push(s.src, 'hud:update', { [account] = newBalance }) end
end

-- Must run inside a transaction. delta may be negative. `account` is whitelisted before it
-- is placed in SQL; values are always bound.
-- One money:changed log row per change, written only if the change commits.
local function logChange(characterId, account, delta, balance, reason, relatedId)
    DB.afterCommit(function()
        LCore.Logs.add('money:changed', nil, { character = characterId, account = account, delta = delta,
            balance = balance, reason = cleanReason(reason), related = relatedId })
    end)
end

local function adjust(characterId, account, delta, reason, relatedId)
    if not E.ACCOUNTS[account] then DB.abort('invalid_account', 'Account must be cash or bank.') end
    if account == 'cash' then
        local r = cash(delta > 0 and 'addCash' or 'removeCash', characterId, math.abs(delta), cleanReason(reason), relatedId)
        local balance = DB.must(r).balance
        logChange(characterId, account, delta, balance, reason, relatedId)
        return balance
    end
    E.ensureWallet(characterId)
    local current = balanceOf(characterId, account)
    local newBalance = current + delta
    if newBalance < 0 then
        DB.abort('insufficient_funds', ('Not enough %s.'):format(account == 'cash' and 'cash' or 'money in the bank'))
    end
    if newBalance > cfg().maxBalance then
        DB.abort('balance_limit', 'That would exceed the maximum balance.')
    end
    local res = DB.exec(('UPDATE lcore_economy_money SET %s = %s + ?, updated_at = ? WHERE character_id = ? AND %s + ? >= 0')
        :format(account, account, account), { delta, U.now(), characterId, delta })
    if res.affectedRows ~= 1 then
        DB.abort('insufficient_funds', 'Not enough funds.')
    end
    E.log(characterId, 'money', account, delta, newBalance, reason, relatedId)
    DB.afterCommit(function() notifyChange(characterId, account, delta, newBalance, cleanReason(reason)) end)
    logChange(characterId, account, delta, newBalance, reason, relatedId)
    return newBalance
end

E.getBalance = LCore.guard('economy', function(characterId)
    local r = resolveCharacter(characterId)
    if not r.ok then return r end
    E.ensureWallet(r.data)
    local row = DB.single('SELECT bank FROM lcore_economy_money WHERE character_id = ?', { r.data })
    return ok({ cash = cashOf(r.data), bank = U.toInteger(row.bank) or 0 })
end)

function E.addMoney(characterId, account, amount, reason)
    return DB.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local amt = DB.must(V.amount(amount, cfg().maxTransaction))
        local balance = adjust(id, account, amt, reason)
        return ok({ account = account, balance = balance })
    end)
end

function E.removeMoney(characterId, account, amount, reason)
    return DB.atomic(function()
        local id = DB.must(resolveCharacter(characterId))
        local amt = DB.must(V.amount(amount, cfg().maxTransaction))
        local balance = adjust(id, account, -amt, reason)
        return ok({ account = account, balance = balance })
    end)
end

-- Moves money between two characters (or between one character's accounts).
function E.transfer(fromId, toId, amount, reason, fromAccount, toAccount)
    fromAccount = fromAccount or 'bank'
    toAccount = toAccount or 'bank'
    return DB.atomic(function()
        local from = DB.must(resolveCharacter(fromId))
        local to = DB.must(resolveCharacter(toId))
        if from == to and fromAccount == toAccount then
            DB.abort('invalid_target', 'You cannot transfer money to the same account.')
        end
        local amt = DB.must(V.amount(amount, cfg().maxTransaction))
        local fromBalance = adjust(from, fromAccount, -amt, reason, to)
        local toBalance = adjust(to, toAccount, amt, reason, from)
        return ok({ amount = amt, fromBalance = fromBalance, toBalance = toBalance })
    end)
end

function E.deposit(characterId, amount)
    return E.transfer(characterId, characterId, amount, 'deposit', 'cash', 'bank')
end

function E.withdraw(characterId, amount)
    return E.transfer(characterId, characterId, amount, 'withdraw', 'bank', 'cash')
end

function E.history(characterId, limit)
    return DB.select('SELECT * FROM lcore_economy_ledger WHERE character_id = ? ORDER BY id DESC LIMIT ?',
        { characterId, math.min(U.toInteger(limit) or 20, 200) })
end

function E.pushHud(src, characterId)
    local b = E.getBalance(characterId)
    if b.ok then LCore.RPC.push(src, 'hud:update', { cash = b.data.cash, bank = b.data.bank }) end
end

LCore.Modules.register({
    name = 'economy',
    dependsOn = { 'characters' },
    migrations = {
        {
            version = 1,
            name = 'create_money_and_ledger',
            up = {
                [[CREATE TABLE IF NOT EXISTS lcore_economy_money (
                    character_id INTEGER PRIMARY KEY,
                    cash INTEGER NOT NULL DEFAULT 0 CHECK (cash >= 0),
                    bank INTEGER NOT NULL DEFAULT 0 CHECK (bank >= 0),
                    updated_at INTEGER NOT NULL DEFAULT 0
                )]],
                [[CREATE TABLE IF NOT EXISTS lcore_economy_ledger (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    character_id INTEGER NOT NULL,
                    kind TEXT NOT NULL,
                    subject TEXT NOT NULL,
                    delta INTEGER NOT NULL,
                    balance_after INTEGER NOT NULL,
                    reason TEXT NOT NULL DEFAULT '',
                    related_character_id INTEGER NOT NULL DEFAULT 0,
                    created_at INTEGER NOT NULL
                )]],
                'CREATE INDEX IF NOT EXISTS idx_lcore_economy_ledger_character ON lcore_economy_ledger (character_id, id)',
            },
        },
    },

    onStart = function()
        local Hooks, Commands = LCore.Hooks, LCore.Commands

        Hooks.on('character:creating', function(character)
            E.ensureWallet(character.id)
            if cfg().startingCash > 0 then DB.must(cash('addCash', character.id, cfg().startingCash, 'starting_balance')) end
        end)
        Hooks.on('character:deleting', function(character)
            -- The ledger is kept for auditing; only the live balance is removed.
            DB.exec('DELETE FROM lcore_economy_money WHERE character_id = ?', { character.id })
        end)
        Hooks.on('character:loaded', function(src, character) E.pushHud(src, character.id) end)

        Hooks.on('character:summary', function(summary, characterId)
            local row = DB.single('SELECT bank FROM lcore_economy_money WHERE character_id = ?', { characterId })
            summary.cash = cashOf(characterId)
            summary.bank = row and U.toInteger(row.bank) or cfg().startingBank
            return summary
        end)

        LCore.RPC.register('economy:balance', { stage = 'playing' }, function(_, session)
            return E.getBalance(session.character.id)
        end)

        Commands.player('balance', { help = 'Show your cash and bank balance' }, function(_, session)
            local b = E.getBalance(session.character.id)
            if not b.ok then return b end
            return ('Cash: %s | Bank: %s'):format(U.formatMoney(b.data.cash), U.formatMoney(b.data.bank))
        end)

        Commands.player('pay', { usage = '<id> <amount>', help = 'Hand cash to a nearby player' }, function(src, session, args)
            local target = U.toInteger(args[1])
            local ts = target and LCore.Sessions.get(target)
            if not ts or not ts.character or target == src then
                return err('invalid_target', 'Usage: /pay <player id> <amount>')
            end
            local dist = LCore.Characters.distanceBetween(src, target)
            if dist and dist > cfg().payRange then
                return err('too_far', 'You need to be next to them to hand over cash.')
            end
            local res = E.transfer(session.character.id, ts.character.id, args[2], 'pay', 'cash', 'cash')
            if not res.ok then return res end
            LCore.Commands.reply(target, ('%s handed you %s.'):format(session.character.fullName, U.formatMoney(res.data.amount)), 'success')
            return ('You handed %s to %s.'):format(U.formatMoney(res.data.amount), ts.character.fullName)
        end)

        Commands.player('transfer', { usage = '<id> <amount>', help = 'Bank transfer to another player' }, function(src, session, args)
            local target = U.toInteger(args[1])
            local ts = target and LCore.Sessions.get(target)
            if not ts or not ts.character or target == src then
                return err('invalid_target', 'Usage: /transfer <player id> <amount>')
            end
            local res = E.transfer(session.character.id, ts.character.id, args[2], 'bank_transfer', 'bank', 'bank')
            if not res.ok then return res end
            LCore.Commands.reply(target, ('You received a bank transfer of %s from %s.'):format(U.formatMoney(res.data.amount), session.character.fullName), 'success')
            return ('Transferred %s to %s.'):format(U.formatMoney(res.data.amount), ts.character.fullName)
        end)

        Commands.player('deposit', { usage = '<amount>', help = 'Move cash into your bank' }, function(_, session, args)
            local res = E.deposit(session.character.id, args[1])
            if not res.ok then return res end
            return ('Deposited %s.'):format(U.formatMoney(res.data.amount))
        end)

        Commands.player('withdraw', { usage = '<amount>', help = 'Take cash out of your bank' }, function(_, session, args)
            local res = E.withdraw(session.character.id, args[1])
            if not res.ok then return res end
            return ('Withdrew %s.'):format(U.formatMoney(res.data.amount))
        end)
    end,
})
