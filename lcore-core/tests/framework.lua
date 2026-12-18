-- Minimal test framework shared by the in-server runner (/lcore_test, console only) and the
-- offline Node harness (tools/test-runner). Suites only register here; nothing runs at load.
--
-- In-server tests run against the live database. They create throwaway accounts/characters
-- with random names and delete them afterwards, so enable them only on a dev server:
--   set lcore_tests 1

LCore.Tests = LCore.Tests or { suites = {} }
local T = LCore.Tests

function T.suite(name, fn)
    T.suites[#T.suites + 1] = { name = name, fn = fn }
end

local A = {}
T.assert = A

local function fmt(v)
    if type(v) == 'string' then return ('%q'):format(v) end
    return tostring(v)
end

function A.eq(actual, expected, msg)
    if actual ~= expected then
        error(('%sexpected %s, got %s'):format(msg and (msg .. ': ') or '', fmt(expected), fmt(actual)), 2)
    end
end

function A.truthy(v, msg)
    if not v then error((msg or 'expected a truthy value') .. ', got ' .. fmt(v), 2) end
end

function A.falsy(v, msg)
    if v then error((msg or 'expected a falsy value') .. ', got ' .. fmt(v), 2) end
end

function A.ok(result, msg)
    if type(result) ~= 'table' or result.ok ~= true then
        error(('%sexpected ok, got error %s (%s)'):format(msg and (msg .. ': ') or '',
            fmt(type(result) == 'table' and result.error), fmt(type(result) == 'table' and result.message)), 2)
    end
    return result.data
end

function A.fails(result, code, msg)
    if type(result) ~= 'table' or result.ok ~= false then
        error(('%sexpected error %s, got ok'):format(msg and (msg .. ': ') or '', fmt(code)), 2)
    end
    if code and result.error ~= code then
        error(('%sexpected error %s, got %s (%s)'):format(msg and (msg .. ': ') or '', fmt(code), fmt(result.error), fmt(result.message)), 2)
    end
end

function A.raises(fn, msg)
    if pcall(fn) then error(msg or 'expected an error', 2) end
end

-- Helpers ------------------------------------------------------------------

T.helpers = {}
local Hlp = T.helpers

function Hlp.letters(n)
    local out = {}
    for i = 1, n do out[i] = string.char(math.random(97, 122)) end
    return table.concat(out)
end

-- Runs fn with a low PBKDF2 iteration count so account tests stay fast.
function Hlp.withFastHashing(fn)
    local accounts = LCore.Config.Server.accounts
    local saved = accounts.pbkdf2Iterations
    accounts.pbkdf2Iterations = 500
    local ok, e = pcall(fn)
    accounts.pbkdf2Iterations = saved
    if not ok then error(e, 0) end
end

-- Creates an account and a character; returns { accountId, username, characterId, character }.
-- Register cleanup with Hlp.destroy(fixture). Other lcore-* resources get both through
-- lcore-core's test exports (only there while `set lcore_tests 1`).
function Hlp.makeCharacter(opts)
    if not LCore.isCore then return exports['lcore-core']:testMakeCharacter(opts) end
    opts = opts or {}
    local fixture = {}
    Hlp.withFastHashing(function()
        local username = 'zt_' .. Hlp.letters(10)
        local acc = LCore.Accounts.register(username, opts.password or 'Passw0rd!', '')
        assert(acc.ok, 'fixture account: ' .. tostring(acc.message))
        fixture.accountId = acc.data.id
        fixture.username = username
    end)
    local ch = LCore.Characters.create(fixture.accountId, {
        firstName = 'Zt' .. Hlp.letters(6),
        lastName = 'Tester' .. Hlp.letters(4),
        age = 30,
        sex = LCore.Config.Core.characters.sexes[1].id,
        backstory = 'Automated test character created by the lcore-core test suite.',
    })
    assert(ch.ok, 'fixture character: ' .. tostring(ch.message))
    fixture.characterId = ch.data.id
    fixture.character = ch.data
    return fixture
end

function Hlp.destroy(fixture)
    if not fixture then return end
    if not LCore.isCore then return exports['lcore-core']:testDestroy(fixture) end
    if fixture.characterId then
        local ch = LCore.Characters.get(fixture.characterId)
        if ch then
            local s = LCore.Sessions.findByCharacter(ch.id)
            if s then s.character = nil end
            LCore.Characters.delete(fixture.accountId, ch.id, ch.fullName)
        end
        LCore.DB.exec('DELETE FROM lcore_economy_ledger WHERE character_id = ?', { fixture.characterId })
    end
    if fixture.accountId then
        LCore.DB.exec('DELETE FROM lcore_core_characters WHERE account_id = ?', { fixture.accountId })
        LCore.DB.exec('DELETE FROM lcore_core_accounts WHERE id = ?', { fixture.accountId })
    end
end

-- Runner -------------------------------------------------------------------

-- Runs all suites (optionally those whose name contains `filter`). Must be called inside a
-- thread because some tests hash passwords (which yields). Returns { passed, failed, failures }.
function T.run(filter, out)
    out = out or function(line) LCore.Platform.print(line) end
    local summary = { passed = 0, failed = 0, failures = {} }
    for _, suite in ipairs(T.suites) do
        if not filter or filter == '' or suite.name:find(filter, 1, true) then
            local tests, cleanups = {}, {}
            local ctx = {
                test = function(name, fn) tests[#tests + 1] = { name = name, fn = fn } end,
                cleanup = function(fn) cleanups[#cleanups + 1] = fn end,
            }
            local okDefine, defineErr = pcall(suite.fn, ctx, A)
            if not okDefine then
                summary.failed = summary.failed + 1
                summary.failures[#summary.failures + 1] = suite.name .. ' (setup): ' .. tostring(defineErr)
                out(('  FAIL %s (setup): %s'):format(suite.name, tostring(defineErr)))
            end
            out('# ' .. suite.name)
            for _, t in ipairs(tests) do
                local okTest, e = pcall(t.fn, A)
                if okTest then
                    summary.passed = summary.passed + 1
                    out('  ok   ' .. t.name)
                else
                    summary.failed = summary.failed + 1
                    summary.failures[#summary.failures + 1] = suite.name .. ' > ' .. t.name .. ': ' .. tostring(e)
                    out('  FAIL ' .. t.name .. ': ' .. tostring(e))
                end
            end
            for i = #cleanups, 1, -1 do
                local okClean, e = pcall(cleanups[i])
                if not okClean then out('  cleanup error: ' .. tostring(e)) end
            end
        end
    end
    out(('%d passed, %d failed'):format(summary.passed, summary.failed))
    return summary
end

local function enabled()
    return GetConvar('lcore_tests', '0') == '1'
end

if LCore.isServer and LCore.isCore and type(RegisterCommand) == 'function' then
    -- Server console: /lcore_test [filter] runs lcore-core's suites, then every other
    -- lcore-* resource runs its own (each prints its results).
    RegisterCommand('lcore_test', function(src, args)
        if (tonumber(src) or 0) ~= 0 then return end -- server console only
        if not enabled() then
            LCore.Log.warn('tests', 'Tests write temporary rows to the live database. Add `set lcore_tests 1` to server.cfg on a dev server to enable them.')
            return
        end
        local filter = args and args[1]
        CreateThread(function()
            T.run(filter)
            TriggerEvent('lcore:tests:run', filter)
        end)
    end, true)

    if enabled() and exports ~= nil then
        exports('testMakeCharacter', function(opts) return Hlp.makeCharacter(opts) end)
        exports('testDestroy', function(fixture) return Hlp.destroy(fixture) end)
    end
elseif LCore.isServer and type(AddEventHandler) == 'function' then
    AddEventHandler('lcore:tests:run', function(filter)
        if not enabled() or #T.suites == 0 then return end
        CreateThread(function() T.run(filter) end)
    end)
end