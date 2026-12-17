-- Input cleaning. Everything a client sends passes through here before it is used.
-- The UI also renders text with textContent only, so markup can never execute; this layer
-- keeps the text itself readable and fair (no invisible characters, floods or walls).

RPChat.Sanitize = {}
local S = RPChat.Sanitize
local U = RPChat.Util

local function limits() return RPChat.Config.limits end

-- Code points removed when stripZeroWidth is on: zero-width characters, direction
-- overrides/isolates (used to disguise text) and the BOM.
local INVISIBLE = {
    [0x00AD] = true, [0x034F] = true, [0x061C] = true, [0x115F] = true, [0x1160] = true,
    [0x17B4] = true, [0x17B5] = true, [0x180E] = true, [0x3164] = true, [0xFEFF] = true,
    [0xFFA0] = true,
}
for cp = 0x200B, 0x200F do INVISIBLE[cp] = true end
for cp = 0x202A, 0x202E do INVISIBLE[cp] = true end
for cp = 0x2060, 0x206F do INVISIBLE[cp] = true end

-- Rebuilds the string from valid UTF-8 only, dropping control and invisible characters.
-- Invalid byte sequences are skipped rather than rejected.
local function cleanCodepoints(s, stripInvisible)
    local out = {}
    local i, n = 1, #s
    while i <= n do
        local ok, cp = pcall(utf8.codepoint, s, i)
        if ok and cp then
            local len = #utf8.char(cp)
            if cp < 0x20 or (cp >= 0x7F and cp < 0xA0) then
                out[#out + 1] = ' '                              -- tabs, newlines, C1 controls
            elseif not (stripInvisible and INVISIBLE[cp]) then
                out[#out + 1] = s:sub(i, i + len - 1)
            end
            i = i + len
        else
            i = i + 1                                            -- invalid byte
        end
    end
    return table.concat(out)
end

-- Cuts runs of the same character longer than `max` (works on UTF-8 characters).
function S.limitRepeats(s, max)
    if not max or max <= 0 then return s end
    local out, last, run = {}, nil, 0
    for _, cp in utf8.codes(s) do
        if cp == last then
            run = run + 1
        else
            last, run = cp, 1
        end
        if run <= max then out[#out + 1] = utf8.char(cp) end
    end
    return table.concat(out)
end

-- Share of upper-case letters among ASCII letters, and the letter count.
function S.capsRatio(s)
    local letters, upper = 0, 0
    for c in s:gmatch('%a') do
        letters = letters + 1
        if c:match('%u') then upper = upper + 1 end
    end
    if letters == 0 then return 0, 0 end
    return upper / letters, letters
end

-- Basic clean: valid UTF-8, no controls or invisibles, single spaces, trimmed.
-- Returns the text or nil if nothing is left.
function S.clean(s)
    if type(s) ~= 'string' then return nil end
    if #s > 8192 then s = s:sub(1, 8192) end                   -- bound the work on huge input
    s = cleanCodepoints(s, limits().stripZeroWidth ~= false)
    s = U.trim((s:gsub('%s+', ' ')))
    if s == '' then return nil end
    return s
end

-- Full message pipeline. Returns text or nil, errorCode, message.
function S.message(s)
    local L = limits()
    s = S.clean(s)
    if not s then return nil, 'empty', 'Type something first.' end
    s = S.limitRepeats(s, L.maxRepeatedChars)
    local len = U.utf8len(s) or #s
    if len > L.maxLength then
        return nil, 'too_long', ('Messages can be at most %d characters (yours has %d).'):format(L.maxLength, len)
    end
    local ratio, letters = S.capsRatio(s)
    if L.capsAction ~= 'off' and letters >= 12 and ratio > (L.maxCapsRatio or 1) then
        if L.capsAction == 'block' then
            return nil, 'caps', 'Please do not write in all capitals.'
        end
        s = s:lower()
    end
    return s
end

-- Escapes Lua pattern magic characters.
local function escapePattern(s)
    return (s:gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0'))
end
S.escapePattern = escapePattern

-- Structural check of a Lua pattern: escapes complete, sets closed, captures balanced.
-- Lua itself does not always report these (an unclosed capture can just fail to match).
function S.isValidPattern(p)
    local depth, i, n = 0, 1, #p
    while i <= n do
        local c = p:sub(i, i)
        if c == '%' then
            if i == n then return false end
            i = i + 2
        elseif c == '[' then
            i = i + 1
            if p:sub(i, i) == '^' then i = i + 1 end
            if p:sub(i, i) == ']' then i = i + 1 end
            while i <= n and p:sub(i, i) ~= ']' do
                if p:sub(i, i) == '%' then i = i + 1 end
                i = i + 1
            end
            if i > n then return false end
            i = i + 1
        else
            if c == '(' then depth = depth + 1 elseif c == ')' then depth = depth - 1 end
            if depth < 0 then return false end
            i = i + 1
        end
    end
    return depth == 0
end

-- Profanity filter. Returns text (possibly masked) or nil, 'profanity', message.
-- Words are matched whole-word and case-insensitively; entries may be Lua patterns.
function S.profanity(s, channelId)
    local P = RPChat.Config.profanity
    if not P or not P.enabled or #(P.words or {}) == 0 then return s end
    for _, ex in ipairs(P.channelsExempt or {}) do
        if ex == channelId then return s end
    end
    local lower = s:lower()
    local hits = {}
    for _, word in ipairs(P.words) do
        -- Malformed patterns (unbalanced brackets or parentheses) are matched literally.
        local body = S.isValidPattern(word) and word or escapePattern(word)
        local pat = '%f[%w]' .. body .. '%f[%W]'
        local start = 1
        while true do
            local okFind, a, b = pcall(string.find, lower, pat, start)
            if not okFind then
                pat = '%f[%w]' .. escapePattern(word) .. '%f[%W]'
                a, b = lower:find(pat, start)
            end
            if not a then break end
            hits[#hits + 1] = { a, b }
            start = b + 1
        end
    end
    if #hits == 0 then return s end
    if P.mode == 'block' then
        return nil, 'profanity', 'That message contains blocked words.'
    end
    local chars = {}
    for i = 1, #s do chars[i] = s:sub(i, i) end
    local mask = P.maskChar or '*'
    for _, h in ipairs(hits) do
        for i = h[1], h[2] do
            if chars[i]:match('%w') then chars[i] = mask end
        end
    end
    return table.concat(chars)
end

-- A short single-line name or argument (frequencies, targets, filters).
function S.token(s, maxLen)
    s = S.clean(s)
    if not s then return nil end
    return U.utf8sub(s, maxLen or 64)
end
