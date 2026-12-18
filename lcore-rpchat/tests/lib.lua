-- Minimal test framework: suites register here, the runner calls Test.run().

Test = { suites = {} }

function Test.suite(name, fn)
    Test.suites[#Test.suites + 1] = { name = name, fn = fn }
end

local A = {}
Test.assert = A

local function fmt(v)
    if type(v) == 'string' then return ('%q'):format(v) end
    return tostring(v)
end

function A.eq(actual, expected, msg)
    if actual ~= expected then
        error(('%sexpected %s, got %s'):format(msg and (msg .. ': ') or '', fmt(expected), fmt(actual)), 2)
    end
end

function A.near(actual, expected, eps, msg)
    if type(actual) ~= 'number' or math.abs(actual - expected) > (eps or 1e-9) then
        error(('%sexpected ~%s, got %s'):format(msg and (msg .. ': ') or '', fmt(expected), fmt(actual)), 2)
    end
end

function A.truthy(v, msg)
    if not v then error((msg or 'expected a truthy value') .. ', got ' .. fmt(v), 2) end
end

function A.falsy(v, msg)
    if v then error((msg or 'expected a falsy value') .. ', got ' .. fmt(v), 2) end
end

function A.ok(res, msg)
    if type(res) ~= 'table' or res.ok ~= true then
        error(('%sexpected ok, got %s (%s)'):format(msg and (msg .. ': ') or '',
            fmt(type(res) == 'table' and res.error), fmt(type(res) == 'table' and res.message)), 2)
    end
    return res.data
end

function A.fails(res, code, msg)
    if type(res) ~= 'table' or res.ok ~= false then
        error(('%sexpected failure %s, got ok'):format(msg and (msg .. ': ') or '', fmt(code)), 2)
    end
    if code and res.error ~= code then
        error(('%sexpected %s, got %s (%s)'):format(msg and (msg .. ': ') or '', fmt(code), fmt(res.error), fmt(res.message)), 2)
    end
end

function A.contains(haystack, needle, msg)
    if type(haystack) ~= 'string' or not haystack:find(needle, 1, true) then
        error(('%sexpected %s to contain %s'):format(msg and (msg .. ': ') or '', fmt(haystack), fmt(needle)), 2)
    end
end

function A.has(list, value, msg)
    for _, v in ipairs(list or {}) do
        if v == value then return end
    end
    error(('%sexpected list to contain %s'):format(msg and (msg .. ': ') or '', fmt(value)), 2)
end

function A.hasnt(list, value, msg)
    for _, v in ipairs(list or {}) do
        if v == value then error(('%sexpected list not to contain %s'):format(msg and (msg .. ': ') or '', fmt(value)), 2) end
    end
end

-- Runs every suite (or those whose name contains `filter`). Returns a summary table.
function Test.run(filter, out)
    out = out or print
    local summary = { passed = 0, failed = 0, failures = {} }
    for _, s in ipairs(Test.suites) do
        if not filter or s.name:find(filter, 1, true) then
            out('  ' .. s.name)
            local t = {}
            function t.test(name, fn)
                local ok, e = pcall(fn, A)
                if ok then
                    summary.passed = summary.passed + 1
                else
                    summary.failed = summary.failed + 1
                    summary.failures[#summary.failures + 1] = s.name .. ' / ' .. name .. ': ' .. tostring(e)
                    out('    FAIL ' .. name .. ': ' .. tostring(e))
                end
            end
            local ok, e = pcall(s.fn, t)
            if not ok then
                summary.failed = summary.failed + 1
                summary.failures[#summary.failures + 1] = s.name .. ' (setup): ' .. tostring(e)
                out('    FAIL setup: ' .. tostring(e))
            end
        end
    end
    return summary
end
