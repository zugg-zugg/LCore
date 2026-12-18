-- Per-player rate limiting: token buckets per action kind, a duplicate-message filter,
-- and violation counting that can trigger an automatic mute.
-- All times come from RPChat.Engine.timeMs() so tests can drive a virtual clock.

RPChat.RateLimit = {}
local R = RPChat.RateLimit
local E = RPChat.Engine

local buckets = {}      -- src -> kind -> { tokens, at }
local lastText = {}     -- src -> { text, at }
local violations = {}   -- src -> { ms, ms, ... }

local function cfg() return RPChat.Config.rateLimit end

-- Takes one token from src's bucket for `kind`. Returns true when allowed.
function R.take(src, kind)
    local rule = cfg()[kind]
    if type(rule) ~= 'table' then return true end
    local now = E.timeMs()
    local per = buckets[src]
    if not per then
        per = {}
        buckets[src] = per
    end
    local b = per[kind]
    if not b then
        b = { tokens = rule.max, at = now }
        per[kind] = b
    end
    -- Refill proportionally to elapsed time, capped at the bucket size.
    b.tokens = math.min(rule.max, b.tokens + (now - b.at) * rule.max / rule.per)
    b.at = now
    if b.tokens < 1 then return false end
    b.tokens = b.tokens - 1
    return true
end

-- True if `text` repeats this player's previous message within the duplicate window.
-- Records the text when it is not a duplicate.
function R.isDuplicate(src, text)
    local window = (cfg().duplicateWindowSec or 0) * 1000
    if window <= 0 then return false end
    local now = E.timeMs()
    local key = text:lower()
    local last = lastText[src]
    if last and last.text == key and now - last.at < window then return true end
    lastText[src] = { text = key, at = now }
    return false
end

-- Counts a refusal. Returns true when the player crossed the auto-mute threshold
-- (the counter is then reset).
function R.violation(src)
    local limit = cfg().violationsBeforeMute or 0
    if limit <= 0 then return false end
    local now = E.timeMs()
    local window = (cfg().violationWindowSec or 60) * 1000
    local list = violations[src] or {}
    local kept = {}
    for _, t in ipairs(list) do
        if now - t < window then kept[#kept + 1] = t end
    end
    kept[#kept + 1] = now
    violations[src] = kept
    if #kept >= limit then
        violations[src] = {}
        return true
    end
    return false
end

function R.forget(src)
    buckets[src] = nil
    lastText[src] = nil
    violations[src] = nil
end
