-- Copy of @lcore-core/shared/timers.lua for the client (VI:MP sends clients only the files inside a resource).
-- Do not edit: change the original and run node tools/client-libs/sync.js.
-- Timers, based on Dashing's dashing_utils (shared/timers.lua). Each resource that lists this
-- file gets its own copy, so timers never outlive the resource that made them.
--
--   local id = LCore.Timers.timeout(ms, fn, ...)     once
--   LCore.Timers.interval(ms, fn, ...)               repeats until fn returns false or errors
--   LCore.Timers.clear(id)
--   LCore.Timers.debounce(key, ms, fn, ...)          runs once, ms after the last call for key
--   LCore.Timers.throttle(key, ms, fn?, ...)         true (and runs fn) at most once per ms
--   LCore.Timers.waitFor(conditionFn, timeoutMs, stepMs)   inside a thread; true when met

LCore.Timers = {}
local T = LCore.Timers

local timers, keyed, throttled = {}, {}, {}
local nextId = 0

local function run(id, fn, args)
    local ok, res = pcall(fn, table.unpack(args, 1, args.n))
    if not ok then
        if LCore.Log then LCore.Log.error('timers', 'timer %d failed: %s', id, tostring(res)) end
        if LCore.reportError then LCore.reportError('timer', res) end
        return false
    end
    return true, res
end

local function start(ms, fn, args, repeating, key)
    assert(type(fn) == 'function' or type(fn) == 'table', 'LCore.Timers: a timer needs a function')
    nextId = nextId + 1
    local id = nextId
    local t = { key = key }
    timers[id] = t
    ms = math.max(0, math.floor(tonumber(ms) or 0))
    CreateThread(function()
        while true do
            Wait(ms)
            if timers[id] ~= t then return end
            if not repeating then
                timers[id] = nil
                if key and keyed[key] == id then keyed[key] = nil end
                run(id, fn, args)
                return
            end
            local ok, res = run(id, fn, args)
            if not ok or res == false then
                if timers[id] == t then timers[id] = nil end
                return
            end
        end
    end)
    return id
end

function T.timeout(ms, fn, ...)
    return start(ms, fn, table.pack(...), false)
end

function T.interval(ms, fn, ...)
    return start(ms, fn, table.pack(...), true)
end

function T.clear(id)
    local t = timers[id]
    if not t then return false end
    timers[id] = nil
    if t.key and keyed[t.key] == id then keyed[t.key] = nil end
    return true
end

function T.debounce(key, ms, fn, ...)
    key = tostring(key)
    if keyed[key] then T.clear(keyed[key]) end
    local id = start(ms, fn, table.pack(...), false, key)
    keyed[key] = id
    return id
end

function T.throttle(key, ms, fn, ...)
    key = tostring(key)
    local now = GetGameTimer()
    if throttled[key] and now < throttled[key] then return false end
    throttled[key] = now + math.max(0, tonumber(ms) or 0)
    if fn then
        local ok, e = pcall(fn, ...)
        if not ok and LCore.Log then LCore.Log.error('timers', 'throttled %s failed: %s', key, tostring(e)) end
    end
    return true
end

function T.waitFor(condition, timeout, step)
    timeout = tonumber(timeout) or 5000
    step = tonumber(step) or 0
    local deadline = GetGameTimer() + timeout
    while true do
        local ok, res = pcall(condition)
        if not ok then return false end
        if res then return true end
        if timeout >= 0 and GetGameTimer() >= deadline then return false end
        Wait(step)
    end
end
