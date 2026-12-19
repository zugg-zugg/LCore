-- In-process event bus. Modules react to framework events without knowing about each other.
--
--   Hooks.on(name, fn, priority?, owner?) -> id   lower priority runs first (default 50)
--   Hooks.emit(name, ...)   notification after the fact; handler errors are logged, never raised.
--                           Also re-broadcast as the local server event 'lcore-core:hook:<name>'
--                           so other resources can AddEventHandler it.
--   Hooks.run(name, ...)    inside a transaction; a handler error aborts the whole operation.
--   Hooks.ask(name, ...)    veto: the first handler returning false, reason stops the action.
--   Hooks.filter(name, value, ...)  each handler returns the new value (nil keeps it).
--
-- Handlers from other lcore-* resources arrive through the `on` export. Arguments reach them
-- as copies, so a handler that wants to change something returns it from a filter instead of
-- editing a table in place.

LCore.Hooks = {}
local H = LCore.Hooks

local handlers = {}
local nextId = 0

function H.on(name, fn, priority, owner)
    -- A function from another resource arrives as a callable table on newer VI:MP builds.
    assert(type(name) == 'string' and (type(fn) == 'function' or type(fn) == 'table'), 'Hooks.on(name, fn)')
    nextId = nextId + 1
    local list = handlers[name] or {}
    handlers[name] = list
    local entry = { id = nextId, fn = fn, priority = priority or 50, owner = owner }
    local pos = #list + 1
    for i, e in ipairs(list) do
        if entry.priority < e.priority then pos = i break end
    end
    table.insert(list, pos, entry)
    return nextId
end

function H.off(id)
    for _, list in pairs(handlers) do
        for i, e in ipairs(list) do
            if e.id == id then table.remove(list, i) return true end
        end
    end
    return false
end

function H.removeOwner(owner)
    for _, list in pairs(handlers) do
        for i = #list, 1, -1 do
            if list[i].owner == owner then table.remove(list, i) end
        end
    end
end

local function snapshot(name)
    local list = handlers[name]
    if not list then return {} end
    return { table.unpack(list) }
end

function H.emit(name, ...)
    for _, e in ipairs(snapshot(name)) do
        local ok, err = pcall(e.fn, ...)
        if not ok then
            LCore.Log.error('hooks', 'handler for "%s" failed: %s', name, tostring(err))
        end
    end
    if type(TriggerEvent) == 'function' then
        pcall(TriggerEvent, 'lcore-core:hook:' .. name, ...)
    end
end

function H.run(name, ...)
    for _, e in ipairs(snapshot(name)) do
        e.fn(...)
    end
end

function H.ask(name, ...)
    for _, e in ipairs(snapshot(name)) do
        local ok, allowed, reason = pcall(e.fn, ...)
        if not ok then
            LCore.Log.error('hooks', 'veto handler for "%s" failed: %s', name, tostring(allowed))
            return false, 'Action blocked by a server error.'
        end
        if allowed == false then return false, reason end
    end
    return true
end

function H.filter(name, value, ...)
    for _, e in ipairs(snapshot(name)) do
        local ok, res = pcall(e.fn, value, ...)
        if not ok then
            LCore.Log.error('hooks', 'filter for "%s" failed: %s', name, tostring(res))
        elseif res ~= nil then
            value = res
        end
    end
    return value
end

function H.count(name)
    return handlers[name] and #handlers[name] or 0
end

-- Whether a player may do something right now (from Dashing's dashing_utils CanAct). Any
-- resource can say no with a filter on 'player:canAct' returning a reason (text) or false:
--   LCore.Hooks.on('player:canAct', function(allowed, src, action, info)
--       if allowed == true and isCuffed(src) then return 'You are restrained.' end
--   end)
-- A filter that has nothing to say returns nil. Returns true, or false, reason.
function LCore.canAct(src, action, info)
    local res = H.filter('player:canAct', true, src, action, info or {})
    if res == true then return true end
    return false, type(res) == 'string' and res or nil
end
