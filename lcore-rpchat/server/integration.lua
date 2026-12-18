-- Framework adapter: who a player is in roleplay terms (character name, department, items).
-- With lcore-core (the LCore framework) running, it is asked through its exports. Without it,
-- names are player names and departments come from ACE.
--
-- lcore-core exports used (README "Public API"): getCharacter(src) -> {fullName, id, ...} | nil,
-- getCharacterId(src), getJob(charId) -> {ok, data = {job, onDuty}}, getItemCount(charId,
-- item) -> {ok, data = {count}}.

RPChat.Integration = {}
local I = RPChat.Integration
local E = RPChat.Engine

local function cfg() return RPChat.Config.framework end

local deptCache = {}   -- src -> { at = ms, list = {deptId...}, set = {deptId = true} }

local probe = { at = nil, fw = nil }
local PROBE_MS = 5000

-- The framework's exports table, or nil when running standalone. The answer is cached for
-- a few seconds so a framework that starts or stops later is picked up without a restart.
function I.framework()
    local mode = cfg().mode
    if mode == 'none' then return nil end
    local now = E.timeMs()
    if probe.at and now - probe.at < PROBE_MS then return probe.fw end
    probe.at = now
    probe.fw = nil
    local fw = E.exportsOf(cfg().resource)
    if fw == nil then return nil end
    -- A resource that is not started has no callable exports.
    local ok, version = pcall(function() return fw:getVersion() end)
    if not ok or version == nil then
        if mode == 'lcore' then
            E.log('warn', 'framework %s is not responding; running standalone', cfg().resource)
        end
        return nil
    end
    probe.fw = fw
    return fw
end

function I.resetProbe()
    probe.at, probe.fw = nil, nil
end

local function call(method, ...)
    local fw = I.framework()
    if not fw then return nil, false end
    local args = table.pack(...)
    local ok, res = pcall(function() return fw[method](fw, table.unpack(args, 1, args.n)) end)
    if not ok then
        E.log('warn', 'framework call %s failed: %s', method, tostring(res))
        return nil, true
    end
    return res, true
end

-- The character name, or nil when the framework says this player is not playing.
function I.characterName(src)
    local ch, present = call('getCharacter', src)
    if not present then return E.playerName(src) end
    if type(ch) == 'table' and type(ch.fullName) == 'string' then return ch.fullName end
    return nil
end

function I.playerName(src)
    return E.playerName(src) or ('Player ' .. tostring(src))
end

-- Name shown for a message, per the channel's nameStyle.
function I.displayName(src, nameStyle)
    if nameStyle == 'player' then return I.playerName(src) end
    return I.characterName(src) or I.playerName(src)
end

-- Can this player send and receive chat at all?
function I.canChat(src)
    if not E.exists(src) then return false end
    if not cfg().requireCharacter then return true end
    local ch, present = call('getCharacter', src)
    if not present then return true end
    return type(ch) == 'table'
end

function I.characterId(src)
    local id = call('getCharacterId', src)
    return tonumber(id)
end

-- Departments the player belongs to: list and set. Cached (departmentCacheSec).
function I.departments(src)
    local now = E.timeMs()
    local c = deptCache[src]
    if c and now - c.at < (RPChat.Config.departmentCacheSec or 10) * 1000 then return c.list, c.set end

    local job, onDuty
    local charId = I.characterId(src)
    if charId then
        local res = call('getJob', charId)
        if type(res) == 'table' and res.ok and type(res.data) == 'table' then
            job, onDuty = res.data.job, res.data.onDuty == true
        end
    end

    local list, set = {}, {}
    local ids = {}
    for id in pairs(RPChat.Config.departments or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local d = RPChat.Config.departments[id]
        local member = E.isAceAllowed(src, 'rpchat.department.' .. id)
        if not member and job then
            for _, j in ipairs(d.jobs or {}) do
                if j == job and (not d.requireOnDuty or onDuty) then member = true break end
            end
        end
        if member then
            list[#list + 1] = id
            set[id] = true
        end
    end
    deptCache[src] = { at = now, list = list, set = set }
    return list, set
end

function I.isInDepartment(src, deptId)
    local _, set = I.departments(src)
    return set[deptId] == true
end

function I.forget(src)
    deptCache[src] = nil
end

function I.clearCache()
    deptCache = {}
end

-- Whether the player carries at least one of `item`. Standalone: always false.
function I.hasItem(src, item)
    if not item then return true end
    local charId = I.characterId(src)
    if not charId then return false end
    local res = call('getItemCount', charId, item)
    if type(res) == 'table' and res.ok and type(res.data) == 'table' then
        return (tonumber(res.data.count) or 0) > 0
    end
    if type(res) == 'number' then return res > 0 end
    return false
end
