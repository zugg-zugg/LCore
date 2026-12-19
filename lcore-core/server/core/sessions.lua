-- Server-side session per connected player. The client never writes any of this.
--
-- Stages: 'auth' (login screen) -> 'select' (character select) -> 'playing'.
-- Session fields: src, license, name, stage, accountId, username, character,
-- lastPosition, characterLoadedAt, failedLogins. Modules in other resources keep their own
-- per-player state (keyed by src) and clear it on character:unloaded.

LCore.Sessions = {}
local S = LCore.Sessions
local U = LCore.Util

local sessions = {}

local function isolationBucket(src)
    return LCore.Config.Server.isolationBucketBase + src
end

function S.isolate(src)
    LCore.Platform.setBucket(src, isolationBucket(src))
end

function S.ensure(src)
    local s = sessions[src]
    if s then return s end
    s = {
        src = src,
        license = LCore.Platform.getLicense(src) or '',
        name = LCore.Platform.getName(src) or ('Player ' .. src),
        stage = 'auth',
        createdAt = U.now(),
        failedLogins = 0,
    }
    sessions[src] = s
    S.isolate(src)
    return s
end

function S.get(src)
    return sessions[src]
end

function S.all()
    local list = {}
    for _, s in pairs(sessions) do list[#list + 1] = s end
    table.sort(list, function(a, b) return a.src < b.src end)
    return list
end

function S.playing()
    local list = {}
    for _, s in ipairs(S.all()) do
        if s.stage == 'playing' and s.character then list[#list + 1] = s end
    end
    return list
end

function S.findByAccount(accountId)
    for _, s in pairs(sessions) do
        if s.accountId == accountId then return s end
    end
    return nil
end

function S.findByCharacter(characterId)
    for _, s in pairs(sessions) do
        if s.character and s.character.id == characterId then return s end
    end
    return nil
end

function S.characterId(src)
    local s = sessions[src]
    return s and s.character and s.character.id or nil
end

function S.stageAllowed(required, current)
    if required == 'any' then return true end
    if type(required) == 'table' then return U.contains(required, current) end
    return required == current
end

function S.setStage(session, stage)
    session.stage = stage
end

-- Safe copy for exports and the client.
function S.publicView(s)
    return {
        src = s.src,
        name = s.name,
        stage = s.stage,
        accountId = s.accountId,
        username = s.username,
        character = s.character and U.deepCopy(s.character) or nil,
    }
end

-- Ends a session: modules save and clean up through the 'session:closing' hook.
function S.close(src, reason)
    local s = sessions[src]
    if not s then return end
    LCore.Hooks.emit('session:closing', src, s, reason)
    sessions[src] = nil
    if LCore.RPC then LCore.RPC.forget(src) LCore.RPC.dropAsks(src) end
end
