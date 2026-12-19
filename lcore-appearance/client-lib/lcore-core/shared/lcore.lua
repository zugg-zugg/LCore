-- Copy of @lcore-core/shared/lcore.lua for the client (VI:MP sends clients only the files inside a resource).
-- Do not edit: change the original and run node tools/client-libs/sync.js.
-- Shared bootstrap: the LCore namespace, structured results and small utilities.
-- Loaded first on both server and client. Plain Lua 5.4 only (no CfxLua syntax
-- extensions) so the same files run in the offline test harness.

-- Every lcore-* resource loads this file (as '@lcore-core/shared/lcore.lua'), so LCore exists
-- once per resource. LCore.resource names the resource it runs in; LCore.isCore is true only
-- in lcore-core, which owns sessions, accounts, characters, hooks and the RPC dispatcher.

LCore = LCore or {}
LCore.resource = (type(GetCurrentResourceName) == 'function' and GetCurrentResourceName()) or 'lcore-core'
LCore.isCore = LCore.resource == 'lcore-core'
LCore.version = '1.0.0'
LCore.isServer = (type(IsDuplicityVersion) == 'function') and IsDuplicityVersion() == true
LCore.Config = LCore.Config or {}
LCore.Util = LCore.Util or {}

local U = LCore.Util

-- Every public function returns one of these instead of raising.
function LCore.ok(data)
    return { ok = true, data = data }
end

function LCore.err(code, message, details)
    return { ok = false, error = code, message = message or code, details = details }
end

function LCore.isResult(v)
    return type(v) == 'table' and type(v.ok) == 'boolean'
end

-- A Lua function, or what VI:MP (like FiveM) hands over when a function is passed to an
-- export from another resource: a table with __cfx_functionReference that can be called.
function U.isCallable(v)
    if type(v) == 'function' then return true end
    if type(v) ~= 'table' then return false end
    local mt = getmetatable(v)
    return (mt ~= nil and mt.__call ~= nil) or v.__cfx_functionReference ~= nil
end

function U.trim(s)
    return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

function U.collapseSpaces(s)
    return (s:gsub('%s+', ' '))
end

function U.isFiniteNumber(v)
    return type(v) == 'number' and v == v and v ~= math.huge and v ~= -math.huge
end

-- Accepts integers and integral floats (JSON from the web UI may produce 25.0).
function U.toInteger(v)
    if math.type(v) == 'integer' then return v end
    if type(v) == 'string' and v:match('^%-?%d+$') then v = tonumber(v) end
    if U.isFiniteNumber(v) and math.floor(v) == v then return math.tointeger(v) end
    return nil
end

function U.deepCopy(v, seen)
    if type(v) ~= 'table' then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, val in pairs(v) do out[U.deepCopy(k, seen)] = U.deepCopy(val, seen) end
    return out
end

function U.now()
    return os.time()
end

function U.formatMoney(n)
    local s = tostring(math.tointeger(n) or n)
    local sign, digits = s:match('^(%-?)(%d+)$')
    if not digits then return s end
    local formatted = digits:reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')
    return sign .. (LCore.Config.Core and LCore.Config.Core.economy.currency or '$') .. formatted
end

function U.split(s, sep)
    local out = {}
    for part in (s .. sep):gmatch('(.-)' .. sep:gsub('%p', '%%%0')) do out[#out + 1] = part end
    return out
end

-- Truncates to at most maxBytes without cutting a UTF-8 sequence in half.
function U.utf8Truncate(s, maxBytes)
    if #s <= maxBytes then return s end
    local cut = maxBytes
    while cut > 0 do
        local b = s:byte(cut + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end
        cut = cut - 1
    end
    return s:sub(1, cut)
end

function U.contains(list, value)
    for _, v in ipairs(list) do
        if v == value then return true end
    end
    return false
end

-- Helpers ported from Dashing's dashing_utils (shared/helpers.lua, shared/format.lua). -------

local function isArray(t)
    local n = #t
    if n == 0 then return next(t) == nil end
    local count = 0
    for _ in pairs(t) do count = count + 1 end
    return count == n
end
U.isArray = isArray

local function mergeInto(dst, src)
    for k, v in pairs(src) do
        if type(v) == 'table' and type(dst[k]) == 'table' and not isArray(v) and not isArray(dst[k]) then
            mergeInto(dst[k], v)
        else
            dst[k] = U.deepCopy(v)
        end
    end
    return dst
end

-- Deep merge into a new table; later tables win, lists are replaced rather than merged.
function U.merge(...)
    local out = {}
    for i = 1, select('#', ...) do
        local t = select(i, ...)
        if type(t) == 'table' then mergeInto(out, t) end
    end
    return out
end

function U.equals(a, b)
    if a == b then return true end
    if type(a) ~= 'table' or type(b) ~= 'table' then return false end
    for k, v in pairs(a) do
        if not U.equals(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

function U.count(t)
    local n = 0
    if type(t) == 'table' then
        for _ in pairs(t) do n = n + 1 end
    end
    return n
end

function U.round(n, decimals)
    local m = 10 ^ (decimals or 0)
    local v = n * m
    v = v >= 0 and math.floor(v + 0.5) or math.ceil(v - 0.5)
    v = v / m
    if (decimals or 0) == 0 then return math.tointeger(v) or v end
    return v
end

function U.clamp(n, min, max)
    if n < min then return min end
    if n > max then return max end
    return n
end

-- 1234567.5 -> "1,234,568" (or with decimals). sep defaults to ','.
function U.formatNumber(n, decimals, sep)
    n = tonumber(n) or 0
    sep = sep or ','
    local s = ('%.' .. (decimals or 0) .. 'f'):format(math.abs(n))
    local int, frac = s:match('^(%d+)(.*)$')
    int = int:reverse():gsub('(%d%d%d)', '%1' .. sep):reverse()
    if int:sub(1, #sep) == sep then int = int:sub(#sep + 1) end
    local neg = n < 0 and tonumber(s) ~= 0
    return (neg and '-' or '') .. int .. frac
end

local durationUnits = {
    { 86400000, 'd', 'day' },
    { 3600000, 'h', 'hour' },
    { 60000, 'm', 'minute' },
    { 1000, 's', 'second' },
}

-- 5400000 -> "1h 30m" (parts = how many units, long = "1 hour 30 minutes").
function U.formatDuration(ms, parts, long)
    ms = math.max(0, math.floor(tonumber(ms) or 0))
    parts = parts or 2
    local out = {}
    for _, u in ipairs(durationUnits) do
        local v = ms // u[1]
        if v > 0 and #out < parts then
            ms = ms - v * u[1]
            if long then
                out[#out + 1] = ('%d %s%s'):format(v, u[3], v == 1 and '' or 's')
            else
                out[#out + 1] = v .. u[2]
            end
        end
    end
    if #out == 0 then return long and '0 seconds' or '0s' end
    return table.concat(out, ' ')
end

local unitMs = { s = 1000, m = 60000, h = 3600000, d = 86400000, w = 604800000 }

-- "1h30m" / "2d" / "45" (in defaultUnit, minutes if not given) -> milliseconds, or nil.
function U.parseDuration(text, defaultUnit)
    if type(text) == 'number' then text = tostring(text) end
    if type(text) ~= 'string' then return nil end
    text = text:lower():gsub('%s+', '')
    if text == '' then return nil end
    if text:match('^%d+%.?%d*$') then
        local mult = unitMs[defaultUnit or 'm']
        if not mult then return nil end
        return math.floor(tonumber(text) * mult)
    end
    local total, pos = 0, 1
    while pos <= #text do
        local num, unit, nextPos = text:match('^(%d+%.?%d*)([smhdw])()', pos)
        if not num then return nil end
        total = total + tonumber(num) * unitMs[unit]
        pos = nextPos
    end
    return math.floor(total)
end

-- Coordinates as text, for /coords and config files.
local coordFormats = {
    v3 = function(x, y, z, h, n) return ('vector3(%s, %s, %s)'):format(n(x), n(y), n(z)) end,
    v4 = function(x, y, z, h, n) return ('vector4(%s, %s, %s, %s)'):format(n(x), n(y), n(z), n(h)) end,
    json = function(x, y, z, h, n) return ('{"x": %s, "y": %s, "z": %s, "w": %s}'):format(n(x), n(y), n(z), n(h)) end,
    table = function(x, y, z, h, n) return ('{ x = %s, y = %s, z = %s, heading = %s }'):format(n(x), n(y), n(z), n(h)) end,
}

function U.isCoordFormat(fmt)
    return type(fmt) == 'string' and coordFormats[fmt] ~= nil
end

function U.formatCoords(fmt, x, y, z, h, decimals)
    local pattern = '%.' .. math.floor(tonumber(decimals) or 2) .. 'f'
    local n = function(v)
        local s = pattern:format(v)
        if tonumber(s) == 0 then s = pattern:format(0) end
        return s
    end
    return (coordFormats[fmt] or coordFormats.v4)(x, y, z, h or 0.0, n)
end
