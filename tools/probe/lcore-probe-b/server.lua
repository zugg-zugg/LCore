-- LCore probe, side B (server). Checks, in the real VI:MP server, what splitting lcore-core into
-- separate lcore-* resources relies on. Results go to the server console ("[lcore-probe] PASS ...")
-- and, for a player who typed /lcoreprobe, to their chat.
--
-- Runs once 2 s after start, and again on /lcoreprobe (console or in game). In game it also asks
-- the client to run the client and page checks.

local A = exports['lcore-probe-a']
local results = {}

local function report(target, line)
    print('[lcore-probe] ' .. line)
    if target and target > 0 then TriggerClientEvent('chat:addMessage', target, 'probe: ' .. line) end
end

local function check(target, name, fn)
    local ok, pass, detail = pcall(fn)
    if not ok then pass, detail = false, 'error: ' .. tostring(pass) end
    results[#results + 1] = { name = name, pass = pass }
    report(target, ('%s %s%s'):format(pass and 'PASS' or 'FAIL', name, detail and (' (' .. tostring(detail) .. ')') or ''))
end

local function runServer(target, atStart)
    results = {}

    check(target, 'cross-resource include (@lcore-probe-a/shared/lib.lua)', function()
        return type(ProbeLib) == 'table' and ProbeLib.from == 'lcore-probe-a', ProbeLib and ('loaded into ' .. tostring(ProbeLib.loadedInto)) or 'ProbeLib missing'
    end)

    check(target, 'export returns tables', function()
        local mine = { n = 1 }
        local back = A:echo(mine)
        return type(back) == 'table' and back.n == 1 and back.touchedByA == true,
            mine.touchedByA and 'tables are SHARED by reference' or 'tables are copied'
    end)

    if atStart then
        -- After a restart of this resource, A must hold none of the old instance's function refs.
        check(target, 'dead function refs dropped when their resource restarts', function()
            local n = A:hookCount()
            return n == 0, 'hooks A still holds from before: ' .. tostring(n)
        end)
    end

    check(target, 'function reference kept and called later', function()
        A:on(function(v) return v * 2 end)
        local out = A:emit(21)
        return type(out) == 'table' and out[1] == 42, 'got ' .. tostring(out and out[1])
    end)

    check(target, 'error inside a function reference is catchable by the other side', function()
        local r = A:callAndCatch(function() error('raised in B') end)
        return type(r) == 'table' and r.ok == false, r and r.err
    end)

    check(target, 'error inside an export reaches the caller', function()
        local ok, e = pcall(function() return A:boom() end)
        return ok == false, tostring(e)
    end)

    check(target, 'GetInvokingResource inside an export', function()
        local who = A:invoker()
        return who == GetCurrentResourceName(), 'got ' .. tostring(who)
    end)

    -- Informational: LCore never waits inside an export (spawn dressing uses events instead),
    -- so either answer is fine; this records which one VI:MP gives.
    check(target, 'an export that waits', function()
        local ok, r = pcall(function() return A:waits() end)
        if not ok then return true, 'raises: ' .. tostring(r):sub(1, 80) end
        if r == 'done' then return true, 'waits and returns (exports may yield)' end
        return true, 'returns ' .. tostring(r) .. ' (exports cannot wait)'
    end)

    check(target, 'TriggerEvent reaches another resource synchronously', function()
        TriggerEvent('lcore-probe:ping')
        local seen = A:eventSeen()
        return seen == true, seen and 'handled before TriggerEvent returned' or 'not handled yet (asynchronous)'
    end)

    check(target, 'one DB connection: rollback here undoes the other resource\'s insert', function()
        VimpDbQuery('CREATE TABLE IF NOT EXISTS lcore_probe (v TEXT)')
        VimpDbQuery('DELETE FROM lcore_probe')
        VimpDbQuery('BEGIN')
        local okCall, e = pcall(function() return A:insertInSavepoint('rolled') end)
        VimpDbQuery('ROLLBACK')
        if not okCall then return false, 'export failed inside the transaction: ' .. tostring(e) end
        local n = A:countOf('rolled')
        return n == 0, 'rows left after rollback: ' .. tostring(n)
    end)

    check(target, 'commit here keeps the other resource\'s insert', function()
        VimpDbQuery('BEGIN')
        A:insertInSavepoint('kept')
        VimpDbQuery('COMMIT')
        local n = A:countOf('kept')
        VimpDbQuery('DROP TABLE IF EXISTS lcore_probe')
        return n == 1, 'rows: ' .. tostring(n)
    end)

    check(target, 'export call cost', function()
        local t0 = os.clock()
        for _ = 1, 2000 do A:noop() end
        local us = (os.clock() - t0) / 2000 * 1e6
        return true, ('%.1f microseconds per call'):format(us)
    end)

    local failed = 0
    for _, r in ipairs(results) do if not r.pass then failed = failed + 1 end end
    report(target, ('server checks done: %d passed, %d failed'):format(#results - failed, failed))
end

RegisterNetEvent('lcore-probe:clientResult', function(name, pass, detail)
    local src = tonumber(source)
    report(src, ('%s client: %s%s'):format(pass and 'PASS' or 'FAIL', tostring(name), detail and (' (' .. tostring(detail) .. ')') or ''))
end)

RegisterCommand('lcoreprobe', function(src)
    src = tonumber(src) or 0
    runServer(src)
    if src > 0 then TriggerClientEvent('lcore-probe:runClient', src) end
end, false)

CreateThread(function()
    Wait(2000)
    runServer(0, true)
end)
