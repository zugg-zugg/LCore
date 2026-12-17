-- The chat log line format, its parser, and the search/query language used by /chatlog.
-- Pure Lua with no engine calls: the same file runs in the server, in the tests, and in
-- tools/logsearch.lua (standalone, any Lua 5.4).
--
-- One message per line, tab-separated, 10 fields:
--
--   LCRP1 <TAB> 2026-12-17T21:04:05Z <TAB> 1797541445 <TAB> local <TAB> 12 <TAB>
--   license:ab12... <TAB> PlayerName <TAB> John Smith <TAB> to:Jane Doe <TAB> Hello there
--
--   1 version tag   always "LCRP1"
--   2 time (UTC)    ISO 8601, for humans and sorting
--   3 time (epoch)  seconds, for exact filtering
--   4 channel id
--   5 server id     of the sender (0 = server/console)
--   6 license       sender's license identifier ('' if unknown)
--   7 player name   account name
--   8 character     roleplay name ('' if none)
--   9 target        'to:<name>', 'freq:<MHz>', 'dept:<id>' or ''
--  10 text          the message body
--
-- Inside fields, backslash, tab, CR and LF are escaped as \\ \t \r \n, so a line never
-- contains a raw tab or newline and splitting on tabs is always safe.

RPChat.LogFormat = {}
local L = RPChat.LogFormat

L.VERSION = 'LCRP1'
L.FIELDS = { 'version', 'iso', 'ts', 'channel', 'src', 'license', 'player', 'character', 'target', 'text' }

local ESC = { ['\\'] = '\\\\', ['\t'] = '\\t', ['\r'] = '\\r', ['\n'] = '\\n' }
local UNESC = { ['\\'] = '\\', t = '\t', r = '\r', n = '\n' }

function L.escape(s)
    return (tostring(s or ''):gsub('[\\\t\r\n]', ESC))
end

function L.unescape(s)
    return (s:gsub('\\(.)', function(c) return UNESC[c] or ('\\' .. c) end))
end

-- Calendar maths (UTC, proleptic Gregorian) without os.date, so results never depend on
-- the server's time zone. Algorithms from Howard Hinnant's "chrono-compatible date
-- algorithms".
function L.daysFromCivil(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = (y >= 0 and y or y - 399) // 400
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = (153 * mp + 2) // 5 + d - 1
    local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468
end

function L.civilFromDays(z)
    z = z + 719468
    local era = (z >= 0 and z or z - 146096) // 146097
    local doe = z - era * 146097
    local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    local mp = (5 * doy + 2) // 153
    local d = doy - (153 * mp + 2) // 5 + 1
    local m = mp < 10 and mp + 3 or mp - 9
    if m <= 2 then y = y + 1 end
    return y, m, d
end

function L.isoUtc(ts)
    ts = math.floor(tonumber(ts) or 0)
    local days = ts // 86400
    local secs = ts - days * 86400
    local y, m, d = L.civilFromDays(days)
    return ('%04d-%02d-%02dT%02d:%02d:%02dZ'):format(y, m, d, secs // 3600, (secs % 3600) // 60, secs % 60)
end

-- record -> line. Unknown fields are ignored; missing ones become ''.
function L.encode(r)
    local ts = math.floor(tonumber(r.ts) or 0)
    return table.concat({
        L.VERSION,
        L.isoUtc(ts),
        tostring(ts),
        L.escape(r.channel),
        tostring(math.floor(tonumber(r.src) or 0)),
        L.escape(r.license),
        L.escape(r.player),
        L.escape(r.character),
        L.escape(r.target),
        L.escape(r.text),
    }, '\t')
end

-- line -> record, or nil, reason.
function L.decode(line)
    if type(line) ~= 'string' then return nil, 'not a string' end
    line = line:gsub('\r$', '')
    if line == '' then return nil, 'empty line' end
    local parts = {}
    for field in (line .. '\t'):gmatch('([^\t]*)\t') do parts[#parts + 1] = field end
    if parts[1] ~= L.VERSION then return nil, 'unknown version tag' end
    if #parts ~= #L.FIELDS then return nil, ('expected %d fields, got %d'):format(#L.FIELDS, #parts) end
    local ts = tonumber(parts[3])
    if not ts then return nil, 'bad timestamp' end
    return {
        ts = math.floor(ts),
        iso = parts[2],
        channel = L.unescape(parts[4]),
        src = tonumber(parts[5]) or 0,
        license = L.unescape(parts[6]),
        player = L.unescape(parts[7]),
        character = L.unescape(parts[8]),
        target = L.unescape(parts[9]),
        text = L.unescape(parts[10]),
    }
end

-- Time values in queries:
--   relative  30s 15m 2h 7d 1w   (that long before `now`)
--   date      2026-12-17          (UTC midnight; for "to", the end of that day)
--   datetime  2026-12-17T21:04 or 2026-12-17T21:04:05   (UTC)
--   epoch     1797541445
-- Returns epoch seconds or nil.
local UNITS = { s = 1, m = 60, h = 3600, d = 86400, w = 604800 }

function L.parseTime(s, now, endOfDay)
    if type(s) ~= 'string' then return nil end
    local n, unit = s:match('^(%d+)([smhdw])$')
    if n then return now - tonumber(n) * UNITS[unit] end
    local y, mo, d = s:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
    if y then
        y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
        if mo < 1 or mo > 12 or d < 1 or d > 31 then return nil end
        local t = L.daysFromCivil(y, mo, d) * 86400
        return endOfDay and (t + 86399) or t
    end
    local hh, mi, ss
    y, mo, d, hh, mi, ss = s:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):?(%d?%d?)Z?$')
    if y then
        y, mo, d, hh, mi = tonumber(y), tonumber(mo), tonumber(d), tonumber(hh), tonumber(mi)
        ss = tonumber(ss) or 0
        if mo < 1 or mo > 12 or d < 1 or d > 31 or hh > 23 or mi > 59 or ss > 59 then return nil end
        return L.daysFromCivil(y, mo, d) * 86400 + hh * 3600 + mi * 60 + ss
    end
    if s:match('^%d+$') and #s >= 9 then return tonumber(s) end
    return nil
end

local KEYS = {
    ch = 'channel', channel = 'channel',
    char = 'character', character = 'character',
    player = 'player', license = 'license', src = 'src', id = 'src',
    text = 'text', from = 'from', to = 'to', limit = 'limit',
}

-- Splits a query into tokens; "double quotes" group words (key="John Smith" or "two words").
local function tokens(q)
    local out = {}
    local i, n = 1, #q
    while i <= n do
        local c = q:sub(i, i)
        if c:match('%s') then
            i = i + 1
        else
            local buf = {}
            while i <= n and not q:sub(i, i):match('%s') do
                local ch = q:sub(i, i)
                if ch == '"' then
                    local close = q:find('"', i + 1, true)
                    if not close then return nil, 'unclosed quote' end
                    buf[#buf + 1] = q:sub(i + 1, close - 1)
                    i = close + 1
                else
                    buf[#buf + 1] = ch
                    i = i + 1
                end
            end
            out[#out + 1] = table.concat(buf)
        end
    end
    return out
end

-- "ch=local char="John Smith" from=2h hello" -> filters, or nil, message.
-- Bare words (no key=) are added to the text filter.
function L.parseQuery(q, now)
    local filters = {}
    local toks, e = tokens(q or '')
    if not toks then return nil, e end
    local words = {}
    for _, tok in ipairs(toks) do
        local k, v = tok:match('^(%a+)=(.*)$')
        if k and KEYS[k:lower()] then
            local key = KEYS[k:lower()]
            if v == '' then return nil, ('%s= needs a value'):format(k) end
            if key == 'from' or key == 'to' then
                local t = L.parseTime(v, now, key == 'to')
                if not t then return nil, ('cannot read time "%s" (use 2h, 3d, 2026-12-17 or 2026-12-17T21:04)'):format(v) end
                filters[key] = t
            elseif key == 'limit' or key == 'src' then
                local nv = tonumber(v)
                if not nv or nv < 0 or nv ~= math.floor(nv) then return nil, key .. '= needs a whole number' end
                filters[key] = math.floor(nv)
            else
                filters[key] = v
            end
        else
            words[#words + 1] = tok
        end
    end
    if #words > 0 then
        filters.text = filters.text and (filters.text .. ' ' .. table.concat(words, ' ')) or table.concat(words, ' ')
    end
    if filters.from and filters.to and filters.from > filters.to then
        return nil, 'from= is after to='
    end
    return filters
end

local function has(h, needle)
    return type(h) == 'string' and h:lower():find(needle:lower(), 1, true) ~= nil
end

-- Does a decoded record match the filters? Text-like filters are case-insensitive
-- substring matches; channel and license are exact; player matches the name or, when
-- numeric, the server id.
function L.matches(r, f)
    if f.channel and r.channel ~= f.channel:lower() then return false end
    if f.license and r.license ~= f.license then return false end
    if f.src and r.src ~= f.src then return false end
    if f.player then
        if tonumber(f.player) then
            if r.src ~= tonumber(f.player) then return false end
        elseif not has(r.player, f.player) then
            return false
        end
    end
    if f.character and not has(r.character, f.character) then return false end
    if f.text and not has(r.text, f.text) then return false end
    if f.from and r.ts < f.from then return false end
    if f.to and r.ts > f.to then return false end
    return true
end

-- Searches log text (many lines). Returns matching records (oldest first, at most `limit`
-- newest ones) and the count of lines that could not be parsed.
function L.search(text, filters, limit)
    local found, bad = {}, 0
    for line in (text .. '\n'):gmatch('([^\n]*)\n') do
        if line ~= '' then
            local r = L.decode(line)
            if not r then
                bad = bad + 1
            elseif L.matches(r, filters) then
                found[#found + 1] = r
            end
        end
    end
    limit = limit or filters.limit
    if limit and #found > limit then
        local trimmed = {}
        for i = #found - limit + 1, #found do trimmed[#trimmed + 1] = found[i] end
        found = trimmed
    end
    return found, bad
end

-- Escapes LIKE wildcards; used with ESCAPE '\'.
local function like(v)
    return '%' .. v:gsub('[\\%%_]', '\\%0') .. '%'
end

-- filters -> SQL WHERE clause (without "WHERE") and bound parameters, matching L.matches.
function L.toSql(f)
    local where, params = {}, {}
    local function add(sql, ...)
        where[#where + 1] = sql
        for _, v in ipairs({ ... }) do params[#params + 1] = v end
    end
    if f.channel then add('channel = ?', f.channel:lower()) end
    if f.license then add('license = ?', f.license) end
    if f.src then add('src = ?', f.src) end
    if f.player then
        if tonumber(f.player) then add('src = ?', math.floor(tonumber(f.player))) else add("player_name LIKE ? ESCAPE '\\'", like(f.player)) end
    end
    if f.character then add("char_name LIKE ? ESCAPE '\\'", like(f.character)) end
    if f.text then add("text LIKE ? ESCAPE '\\'", like(f.text)) end
    if f.from then add('ts >= ?', f.from) end
    if f.to then add('ts <= ?', f.to) end
    if #where == 0 then return '1 = 1', params end
    return table.concat(where, ' AND '), params
end

-- One readable line for showing a record in chat or the console.
function L.pretty(r)
    local who = r.character ~= '' and r.character or r.player
    local target = r.target ~= '' and (' ' .. r.target) or ''
    return ('%s [%s] %s (%s #%d)%s: %s'):format(r.iso or L.isoUtc(r.ts), r.channel, who, r.player, r.src, target, r.text)
end
