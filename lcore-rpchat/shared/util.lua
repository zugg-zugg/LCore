-- Pure helpers shared by the server and client scripts. No engine calls in here, so this
-- file runs unchanged in the offline tests.

RPChat = RPChat or {}
RPChat.Util = {}
local U = RPChat.Util

function U.trim(s)
    return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

function U.clamp(n, lo, hi)
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

function U.toInteger(v)
    local n = tonumber(v)
    if n == nil or n ~= n or n == math.huge or n == -math.huge then return nil end
    if math.type(n) == 'float' then
        if n ~= math.floor(n) then return nil end
        n = math.tointeger(n)
    end
    return n
end

function U.isFinite(v)
    return type(v) == 'number' and v == v and v ~= math.huge and v ~= -math.huge
end

-- Number of UTF-8 characters, or nil for invalid UTF-8.
function U.utf8len(s)
    return utf8.len(s)
end

-- First `n` UTF-8 characters of a valid UTF-8 string.
function U.utf8sub(s, n)
    if n <= 0 then return '' end
    local cut = utf8.offset(s, n + 1)
    if not cut then return s end
    return s:sub(1, cut - 1)
end

function U.copy(v, seen)
    if type(v) ~= 'table' then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, x in pairs(v) do out[U.copy(k, seen)] = U.copy(x, seen) end
    return out
end

function U.set(list)
    local s = {}
    for _, v in ipairs(list or {}) do s[v] = true end
    return s
end

function U.isHexColor(s)
    return type(s) == 'string' and (s:match('^#%x%x%x%x%x%x$') ~= nil or s:match('^#%x%x%x%x%x%x%x%x$') ~= nil)
end

-- Splits a command line into the command name (lower case, no slash) and the rest.
function U.splitCommand(line)
    local name, rest = line:match('^/(%S+)%s*(.*)$')
    if not name then return nil end
    return name:lower(), rest
end

-- First whitespace-separated word and the rest.
function U.firstWord(s)
    local w, rest = s:match('^(%S+)%s*(.*)$')
    return w, rest or ''
end

function U.lower(s)
    return type(s) == 'string' and s:lower() or ''
end

-- Plain-text find (no patterns), case-insensitive.
function U.containsi(haystack, needle)
    return type(haystack) == 'string' and haystack:lower():find(needle:lower(), 1, true) ~= nil
end
