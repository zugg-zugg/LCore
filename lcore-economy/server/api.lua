-- exports['lcore-economy']:addMoney(characterId, 'bank', 100, 'housing:rent_refund')
-- Every call returns { ok, data | error, message }. Called inside another resource's
-- transaction, the change commits or rolls back with it.

local E = LCore.Economy

local API = {
    getBalance = E.getBalance,
    addMoney = E.addMoney,
    removeMoney = E.removeMoney,
    transfer = E.transfer,
    deposit = E.deposit,
    withdraw = E.withdraw,
    history = E.history,
    -- Ledger row for other value changes (lcore-inventory logs items here).
    log = E.log,
}

for name, fn in pairs(API) do exports(name, fn) end
