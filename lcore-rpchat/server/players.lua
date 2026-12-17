-- Per-player chat state, kept server-side: radio frequency, ignore list, mute, privacy
-- preference, client reports (vehicle, fallback position) and presence (typing, AFK).
-- Ignore lists and mutes are keyed by license so they survive reconnects.

RPChat.Players = {}
local P = RPChat.Players
local E = RPChat.Engine

local states = {}          -- src -> state
local ignoresByLicense = {} -- license -> { [license] = name }
local mutes = {}           -- license -> { untilTs, reason, by }

local function newState(src)
    return {
        src = src,
        license = E.license(src),
        frequency = nil,
        shareTyping = true,
        inVehicle = false,
        reportedPos = nil,        -- { x, y, z, at }
        typing = false,
        typingAt = 0,
        typingAudience = {},      -- srcs who were told this player is typing
        afk = false,
        lastActivity = E.timeMs(),
        lastPos = nil,
        nearbyAfkKey = '',
        joinedAt = E.timeMs(),
    }
end

-- State for src, created on first use (only for connected players).
function P.get(src)
    local s = states[src]
    if not s and E.exists(src) then
        s = newState(src)
        states[src] = s
    end
    return s
end

function P.peek(src)
    return states[src]
end

function P.all()
    return states
end

function P.remove(src)
    states[src] = nil
end

function P.touch(src)
    local s = states[src]
    if s then s.lastActivity = E.timeMs() end
end

-- Ignore lists -------------------------------------------------------------------------

local function ignoreSet(license)
    if not license then return nil end
    local t = ignoresByLicense[license]
    if not t then
        t = {}
        ignoresByLicense[license] = t
    end
    return t
end

function P.ignore(src, target)
    local a, b = P.get(src), P.get(target)
    if not a or not b or not a.license or not b.license then return false end
    ignoreSet(a.license)[b.license] = E.playerName(target) or tostring(target)
    return true
end

function P.unignore(src, target)
    local a, b = P.get(src), P.get(target)
    if not a or not b or not a.license or not b.license then return false end
    local set = ignoreSet(a.license)
    local had = set[b.license] ~= nil
    set[b.license] = nil
    return had
end

function P.ignoreList(src)
    local a = P.get(src)
    local out = {}
    for _, name in pairs(a and ignoreSet(a.license) or {}) do out[#out + 1] = name end
    table.sort(out)
    return out
end

-- Does `receiver` ignore `sender`?
function P.ignores(receiver, sender)
    local r, s = states[receiver], states[sender]
    if not r or not s or not r.license or not s.license then return false end
    local set = ignoresByLicense[r.license]
    return set ~= nil and set[s.license] ~= nil
end

-- Mutes ------------------------------------------------------------------------------

function P.setMute(license, untilTs, reason, by)
    if not license then return end
    if untilTs then
        mutes[license] = { untilTs = untilTs, reason = reason or '', by = by or '' }
    else
        mutes[license] = nil
    end
end

-- Mute record for src if active, else nil (expired mutes are cleared).
function P.muteOf(src)
    local s = P.get(src)
    if not s or not s.license then return nil end
    local m = mutes[s.license]
    if not m then return nil end
    if m.untilTs <= E.now() then
        mutes[s.license] = nil
        return nil
    end
    return m
end

function P.muteByLicense(license)
    return mutes[license]
end

-- Test helper.
function P.reset()
    states, ignoresByLicense, mutes = {}, {}, {}
end
