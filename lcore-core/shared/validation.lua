-- Input validation shared by server and client. The client uses it only to give instant
-- feedback; the server always re-validates and is the only authority.
-- Each validator returns LCore.ok(normalisedValue) or LCore.err(code, message, details).

LCore.Validate = {}
local V = LCore.Validate
local U = LCore.Util
local ok, err = LCore.ok, LCore.err

local function rules()
    return LCore.Config.Core.validation
end

local function isBlocked(lower)
    for _, word in ipairs(rules().blockedNames) do
        if lower == word then return true end
    end
    return false
end

function V.username(value)
    if type(value) ~= 'string' then
        return err('invalid_username', 'Username is required.', { field = 'username' })
    end
    local r = rules().username
    local u = U.trim(value)
    if #u < r.min or #u > r.max then
        return err('invalid_username', ('Username must be %d-%d characters.'):format(r.min, r.max), { field = 'username' })
    end
    if not u:match('^[%w_]+$') then
        return err('invalid_username', 'Username may only contain letters, numbers and underscores.', { field = 'username' })
    end
    if isBlocked(u:lower()) then
        return err('invalid_username', 'That username is not allowed.', { field = 'username' })
    end
    return ok(u)
end

-- Passwords are never trimmed or altered; only checked.
function V.password(value)
    if type(value) ~= 'string' or value == '' then
        return err('invalid_password', 'Password is required.', { field = 'password' })
    end
    local r = rules().password
    if #value < r.min or #value > r.max then
        return err('invalid_password', ('Password must be %d-%d characters.'):format(r.min, r.max), { field = 'password' })
    end
    if value:find('%c') then
        return err('invalid_password', 'Password contains invalid characters.', { field = 'password' })
    end
    if r.requireLetter and not value:find('%a') then
        return err('invalid_password', 'Password must contain at least one letter.', { field = 'password' })
    end
    if r.requireDigit and not value:find('%d') then
        return err('invalid_password', 'Password must contain at least one number.', { field = 'password' })
    end
    return ok(value)
end

-- One name part (first or last). ASCII letters with up to N internal hyphens/apostrophes,
-- normalised to "Title-Case" (e.g. "o'NEIL" -> "O'Neil", "mary-jane" -> "Mary-Jane").
function V.namePart(value, label, field)
    label = label or 'Name'
    local details = { field = field }
    if type(value) ~= 'string' or U.trim(value) == '' then
        return err('invalid_name', label .. ' is required.', details)
    end
    local r = rules().namePart
    local s = U.trim(value)
    if s:find('%s') then
        return err('invalid_name', label .. ' cannot contain spaces.', details)
    end
    if #s < r.min or #s > r.max then
        return err('invalid_name', ('%s must be %d-%d characters.'):format(label, r.min, r.max), details)
    end
    if s:find("[^%a%-']") then
        return err('invalid_name', label .. ' may only contain letters, hyphens and apostrophes.', details)
    end
    if s:find("^[%-']") or s:find("[%-']$") or s:find("[%-'][%-']") then
        return err('invalid_name', label .. ': hyphens and apostrophes must sit between letters.', details)
    end
    local _, separators = s:gsub("[%-']", '')
    if separators > r.maxSeparators then
        return err('invalid_name', ('%s may contain at most %d hyphens or apostrophes.'):format(label, r.maxSeparators), details)
    end
    if isBlocked(s:lower()) then
        return err('invalid_name', label .. ' is not allowed.', details)
    end
    local normalised = s:lower():gsub('(%a)(%a*)', function(first, rest)
        return first:upper() .. rest
    end)
    return ok(normalised)
end

function V.characterName(first, last)
    local f = V.namePart(first, 'First name', 'firstName')
    if not f.ok then return f end
    local l = V.namePart(last, 'Last name', 'lastName')
    if not l.ok then return l end
    local full = f.data .. ' ' .. l.data
    if #full > rules().fullNameMax then
        return err('invalid_name', ('Full name must be at most %d characters.'):format(rules().fullNameMax), { field = 'lastName' })
    end
    return ok({ firstName = f.data, lastName = l.data, fullName = full, key = full:lower() })
end

function V.age(value)
    local r = rules().age
    local n = U.toInteger(value)
    if n == nil or n < r.min or n > r.max then
        return err('invalid_age', ('Age must be a whole number from %d to %d.'):format(r.min, r.max), { field = 'age' })
    end
    return ok(n)
end

function V.sex(value)
    if type(value) == 'string' then
        for _, option in ipairs(LCore.Config.Core.characters.sexes) do
            if option.id == value then return ok(value) end
        end
    end
    return err('invalid_sex', 'Please choose a sex.', { field = 'sex' })
end

-- Free text. Keeps line breaks, strips other control characters, caps blank lines,
-- and counts length in characters rather than bytes.
function V.backstory(value)
    local r = rules().backstory
    if value == nil then value = '' end
    if type(value) ~= 'string' then
        return err('invalid_backstory', 'Backstory must be text.', { field = 'backstory' })
    end
    local s = value:gsub('\r\n?', '\n'):gsub('[%z\1-\9\11-\31\127]', '')
    s = U.trim(s):gsub('\n\n\n+', '\n\n')
    local length = utf8.len(s)
    if not length then
        return err('invalid_backstory', 'Backstory contains invalid characters.', { field = 'backstory' })
    end
    if length < r.min or length > r.max then
        return err('invalid_backstory', ('Backstory must be %d-%d characters (currently %d).'):format(r.min, r.max, length), { field = 'backstory' })
    end
    return ok(s)
end

function V.character(input)
    if type(input) ~= 'table' then
        return err('invalid_payload', 'Character details are missing.')
    end
    local name = V.characterName(input.firstName, input.lastName)
    if not name.ok then return name end
    local age = V.age(input.age)
    if not age.ok then return age end
    local sex = V.sex(input.sex)
    if not sex.ok then return sex end
    local story = V.backstory(input.backstory)
    if not story.ok then return story end
    return ok({
        firstName = name.data.firstName,
        lastName = name.data.lastName,
        fullName = name.data.fullName,
        key = name.data.key,
        age = age.data,
        sex = sex.data,
        backstory = story.data,
    })
end

-- Positive whole amount of money, capped.
function V.amount(value, max)
    local n = U.toInteger(value)
    if n == nil or n <= 0 then
        return err('invalid_amount', 'Amount must be a positive whole number.')
    end
    if max and n > max then
        return err('invalid_amount', ('Amount cannot exceed %d.'):format(max))
    end
    return ok(n)
end

function V.count(value, max)
    local n = U.toInteger(value)
    if n == nil or n <= 0 then
        return err('invalid_count', 'Count must be a positive whole number.')
    end
    if max and n > max then
        return err('invalid_count', ('Count cannot exceed %d.'):format(max))
    end
    return ok(n)
end

function V.itemName(value)
    if type(value) ~= 'string' or #value > 32 or not value:match('^[%w_]+$') then
        return err('invalid_item', 'Invalid item.')
    end
    if not LCore.Config.Items[value] then
        return err('unknown_item', ('Unknown item "%s".'):format(value))
    end
    return ok(value)
end
