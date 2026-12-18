-- LCore probe, side A (server). Only offers exports and an event handler; lcore-probe-b runs the checks.

local hooks = {}
local eventSeen = false

exports('echo', function(t)
    if type(t) == 'table' then t.touchedByA = true end
    return t
end)

-- Function references: B hands us functions, we call them later.
exports('on', function(fn)
    hooks[#hooks + 1] = fn
    return #hooks
end)

exports('emit', function(v)
    local out = {}
    for _, fn in ipairs(hooks) do out[#out + 1] = fn(v) end
    return out
end)

exports('callAndCatch', function(fn)
    local ok, e = pcall(fn)
    return { ok = ok, err = tostring(e) }
end)

exports('boom', function() error('boom from lcore-probe-a') end)

exports('invoker', function()
    return type(GetInvokingResource) == 'function' and GetInvokingResource() or nil
end)

-- Runs inside whatever transaction the caller has open, through its own savepoint.
exports('insertInSavepoint', function(v)
    VimpDbQuery('SAVEPOINT probe_a')
    VimpDbQuery('INSERT INTO lcore_probe (v) VALUES (?)', { v })
    VimpDbQuery('RELEASE probe_a')
    return true
end)

exports('countOf', function(v)
    local rows = VimpDbQuery('SELECT COUNT(*) AS n FROM lcore_probe WHERE v = ?', { v })
    local r = rows and rows[1]
    return r and (r.n or r[1]) or -1
end)

AddEventHandler('lcore-probe:ping', function() eventSeen = true end)
exports('eventSeen', function()
    local v = eventSeen
    eventSeen = false
    return v
end)

exports('noop', function() return 1 end)
