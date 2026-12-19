-- Thin wrappers around VI:MP server functions. Every platform call the framework makes goes
-- through here, so a renamed or missing function is fixed in exactly one place.
-- Calls documented in VI:MP's SERVER-API are used directly; undocumented ones carry VERIFY.

LCore.Platform = {}
local P = LCore.Platform

-- VI:MP's bundled resources log with print; Citizen.Trace is the documented fallback.
function P.print(line)
    if type(print) == 'function' then
        print(line)
    elseif Citizen and type(Citizen.Trace) == 'function' then
        Citizen.Trace(line .. '\n')
    end
end

-- Parses an "x,y,z[,heading]" convar such as vimp_spawn. Returns a position table or nil.
function P.positionConvar(name)
    local raw = GetConvar(name, '')
    local nums = {}
    for part in raw:gmatch('[^,]+') do nums[#nums + 1] = tonumber(part) end
    if #nums < 3 or not nums[1] or not nums[2] or not nums[3] then return nil end
    return { x = nums[1], y = nums[2], z = nums[3], heading = nums[4] or 0.0 }
end

function P.now()
    return os.time()
end

-- Milliseconds since server start (monotonic); used for rate limiting.
function P.timer()
    return GetGameTimer()
end

function P.convar(name, default)
    return GetConvar(name, default)
end

function P.getPlayers()
    local list = {}
    for _, id in ipairs(GetPlayers() or {}) do
        local n = tonumber(id)
        if n then list[#list + 1] = n end
    end
    return list
end

function P.exists(src)
    if type(DoesPlayerExist) == 'function' then
        local ok, res = pcall(DoesPlayerExist, src)
        if ok then return res == true or res == 1 end
    end
    return GetPlayerName(src) ~= nil
end

function P.getName(src)
    local ok, name = pcall(GetPlayerName, src)
    if ok and type(name) == 'string' then return name end
    return nil
end

-- Returns the "license:<key>" identifier, or nil.
function P.getLicense(src)
    local ok, id = pcall(GetPlayerIdentifierByType, src, 'license')
    if ok and type(id) == 'string' and id ~= '' then
        if not id:find(':', 1, true) then id = 'license:' .. id end
        return id
    end
    local okList, ids = pcall(GetPlayerIdentifiers, src)
    if okList and type(ids) == 'table' then
        for _, v in ipairs(ids) do
            if type(v) == 'string' and v:sub(1, 8) == 'license:' then return v end
        end
    end
    return nil
end

function P.drop(src, reason)
    pcall(DropPlayer, src, reason)
end

function P.setBucket(src, bucket)
    pcall(SetPlayerRoutingBucket, src, bucket)
end

-- Changes the name other players see (name tags, player list); max 32 bytes, '' resets.
function P.setDisplayName(src, name)
    pcall(SetPlayerDisplayName, src, name)
end

-- VERIFY: state bag setter form `Player(id).state:set(key, value, replicated)`.
function P.setState(src, key, value)
    pcall(function()
        Player(src).state:set(key, value, true)
    end)
end

function P.isAceAllowed(src, object)
    local ok, res = pcall(IsPlayerAceAllowed, src, object)
    return ok and (res == true or res == 1)
end

-- VERIFY: server-side ped position. VI:MP documents GetPlayerPed on the server but not
-- GetEntityCoords there. Returns {x, y, z} or nil, and callers fall back to the last
-- position the client reported.
function P.getServerCoords(src)
    if type(GetPlayerPed) ~= 'function' or type(GetEntityCoords) ~= 'function' then return nil end
    local ok, c = pcall(function() return GetEntityCoords(GetPlayerPed(src)) end)
    if not ok or c == nil then return nil end
    local okXYZ, x, y, z = pcall(function() return c.x, c.y, c.z end)
    if not okXYZ or type(x) ~= 'number' or type(y) ~= 'number' or type(z) ~= 'number' then return nil end
    if x == 0 and y == 0 and z == 0 then return nil end
    return { x = x, y = y, z = z }
end

-- Built-in chat line. The platform truncates server-sent chat at 150 characters, so long
-- text is split on word boundaries.
function P.chat(src, text)
    text = tostring(text)
    local chunks = {}
    while #text > 140 do
        local cut = text:sub(1, 140):match('^.*()%s') or 141
        if cut < 60 then cut = 141 end
        chunks[#chunks + 1] = LCore.Util.utf8Truncate(text, cut - 1)
        text = text:sub(#chunks[#chunks] + 1):gsub('^%s+', '')
    end
    if text ~= '' then chunks[#chunks + 1] = text end
    for _, chunk in ipairs(chunks) do
        TriggerClientEvent('chat:addMessage', src, chunk)
    end
end

-- An emote (/me) said by the player, through LCore RPChat when it runs. Without RPChat it
-- is only shown to the player. Returns true when RPChat took it.
function P.emote(src, text)
    if type(GetResourceState) == 'function' and GetResourceState('lcore-rpchat') == 'started' then
        local ok, res = pcall(function()
            return exports['lcore-rpchat']:sendMessage(src, 'me', text, { bypass = true })
        end)
        if ok and res ~= false then return true end
    end
    P.chat(src, '* ' .. tostring(text))
    return false
end

-- An identifier of one kind ('license', 'discord', ...) as "kind:value", or nil.
function P.getIdentifier(src, kind)
    kind = kind or 'license'
    if kind == 'license' then return P.getLicense(src) end
    local ok, ids = pcall(GetPlayerIdentifiers, src)
    if not ok or type(ids) ~= 'table' then return nil end
    local prefix = kind .. ':'
    for _, v in ipairs(ids) do
        if type(v) == 'string' and v:sub(1, #prefix) == prefix then return v end
    end
    return nil
end

-- A server id from "12" or a full identifier ("license:abc..."), if that player is online.
-- (From Dashing's dashing_utils ResolvePlayer.)
function P.resolvePlayer(input)
    if input == nil then return nil end
    local n = tonumber(input)
    if n then
        n = math.floor(n)
        return n > 0 and P.exists(n) and n or nil
    end
    input = tostring(input)
    if not input:match('^%w+:.+') then return nil end
    for _, src in ipairs(P.getPlayers()) do
        local ok, ids = pcall(GetPlayerIdentifiers, src)
        if ok and type(ids) == 'table' then
            for _, v in ipairs(ids) do
                if v == input then return src end
            end
        end
        if P.getLicense(src) == input then return src end
    end
    return nil
end
