-- LCore probe, side A (client): client exports with function references.
local hooks = {}

exports('clientOn', function(fn)
    hooks[#hooks + 1] = fn
    return #hooks
end)

exports('clientEmit', function(v)
    local out = {}
    for _, fn in ipairs(hooks) do out[#out + 1] = fn(v) end
    return out
end)
