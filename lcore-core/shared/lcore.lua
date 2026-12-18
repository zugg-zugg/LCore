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
