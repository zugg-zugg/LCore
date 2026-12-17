-- Small JSON encoder/decoder standing in for the VI:MP runtime's global `json`.
json = {}

local escapes = { ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }

local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if math.type(k) ~= 'integer' or k < 1 then return false end
        n = n + 1
    end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true, n
end

local function encode(v, out)
    local tv = type(v)
    if v == nil then
        out[#out + 1] = 'null'
    elseif tv == 'boolean' then
        out[#out + 1] = tostring(v)
    elseif tv == 'number' then
        if v ~= v or v == math.huge or v == -math.huge then
            out[#out + 1] = 'null'
        elseif math.type(v) == 'integer' then
            out[#out + 1] = tostring(v)
        else
            out[#out + 1] = string.format('%.17g', v)
        end
    elseif tv == 'string' then
        out[#out + 1] = '"' .. v:gsub('[%c"\\]', function(c)
            return escapes[c] or string.format('\\u%04x', c:byte())
        end) .. '"'
    elseif tv == 'table' then
        local arr, n = isArray(v)
        if arr then
            out[#out + 1] = '['
            for i = 1, n do
                if i > 1 then out[#out + 1] = ',' end
                encode(v[i], out)
            end
            out[#out + 1] = ']'
        else
            out[#out + 1] = '{'
            local first = true
            for k, val in pairs(v) do
                if type(val) ~= 'function' then
                    if not first then out[#out + 1] = ',' end
                    first = false
                    encode(tostring(k), out)
                    out[#out + 1] = ':'
                    encode(val, out)
                end
            end
            out[#out + 1] = '}'
        end
    else
        out[#out + 1] = 'null'
    end
end

function json.encode(v)
    local out = {}
    encode(v, out)
    return table.concat(out)
end

local function decodeError(s, i, msg)
    error(('json: %s at position %d'):format(msg, i), 0)
end

local decodeValue

local function skip(s, i)
    return s:find('[^ \t\r\n]', i) or #s + 1
end

local function decodeString(s, i)
    local out, j = {}, i + 1
    while true do
        local c = s:sub(j, j)
        if c == '' then decodeError(s, j, 'unterminated string') end
        if c == '"' then return table.concat(out), j + 1 end
        if c == '\\' then
            local e = s:sub(j + 1, j + 1)
            local map = { b = '\b', f = '\f', n = '\n', r = '\r', t = '\t', ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }
            if map[e] then
                out[#out + 1] = map[e]
                j = j + 2
            elseif e == 'u' then
                local cp = tonumber(s:sub(j + 2, j + 5), 16)
                j = j + 6
                if cp >= 0xD800 and cp <= 0xDBFF and s:sub(j, j + 1) == '\\u' then
                    local lo = tonumber(s:sub(j + 2, j + 5), 16)
                    cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
                    j = j + 6
                end
                out[#out + 1] = utf8.char(cp)
            else
                decodeError(s, j, 'bad escape')
            end
        else
            out[#out + 1] = c
            j = j + 1
        end
    end
end

function decodeValue(s, i)
    i = skip(s, i)
    local c = s:sub(i, i)
    if c == '{' then
        local obj = {}
        i = skip(s, i + 1)
        if s:sub(i, i) == '}' then return obj, i + 1 end
        while true do
            local key
            key, i = decodeString(s, skip(s, i))
            i = skip(s, i)
            if s:sub(i, i) ~= ':' then decodeError(s, i, 'expected :') end
            local val
            val, i = decodeValue(s, i + 1)
            obj[key] = val
            i = skip(s, i)
            local d = s:sub(i, i)
            if d == '}' then return obj, i + 1 end
            if d ~= ',' then decodeError(s, i, 'expected , or }') end
            i = i + 1
        end
    elseif c == '[' then
        local arr, n = {}, 0
        i = skip(s, i + 1)
        if s:sub(i, i) == ']' then return arr, i + 1 end
        while true do
            local val
            val, i = decodeValue(s, i)
            n = n + 1
            arr[n] = val
            i = skip(s, i)
            local d = s:sub(i, i)
            if d == ']' then return arr, i + 1 end
            if d ~= ',' then decodeError(s, i, 'expected , or ]') end
            i = i + 1
        end
    elseif c == '"' then
        return decodeString(s, i)
    elseif s:sub(i, i + 3) == 'true' then
        return true, i + 4
    elseif s:sub(i, i + 4) == 'false' then
        return false, i + 5
    elseif s:sub(i, i + 3) == 'null' then
        return nil, i + 4
    else
        local num = s:match('^-?%d+%.?%d*[eE]?[-+]?%d*', i)
        if not num or num == '' then decodeError(s, i, 'unexpected character') end
        local n = tonumber(num)
        if not num:find('[.eE]') then n = math.tointeger(n) or n end
        return n, i + #num
    end
end

function json.decode(s)
    local v = decodeValue(s, 1)
    return v
end
