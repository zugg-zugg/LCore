-- Recent messages, remembered server-side so replies can be checked: a player may only
-- reply to a message they actually received. Each reply joins the parent's thread.
-- A fixed-size ring (replies.remember) keeps memory flat.

RPChat.History = {}
local H = RPChat.History
local U = RPChat.Util

local byId = {}
local order = {}   -- ring of ids
local head = 0
local count = 0
local nextId = 0

local function cap() return math.max(10, RPChat.Config.replies.remember or 2000) end

function H.nextId()
    nextId = nextId + 1
    return nextId
end

-- msg: { id, thread, channel, name, text }, recipients: list of srcs.
function H.record(msg, recipients)
    local size = cap()
    head = head % size + 1
    local evicted = order[head]
    if evicted then byId[evicted] = nil end
    order[head] = msg.id
    count = math.min(count + 1, size)
    local set = {}
    for _, src in ipairs(recipients) do set[src] = true end
    local excerptLen = RPChat.Config.replies.excerptLength or 80
    local excerpt = msg.text or ''
    if (U.utf8len(excerpt) or #excerpt) > excerptLen then excerpt = U.utf8sub(excerpt, excerptLen - 1) .. '…' end
    byId[msg.id] = {
        id = msg.id, thread = msg.thread or msg.id, channel = msg.channel,
        name = msg.name, excerpt = excerpt, recipients = set,
    }
end

function H.get(id)
    return byId[id]
end

-- The parent entry if `src` may reply to message `id`, else nil, reason.
function H.replyTarget(src, id)
    id = U.toInteger(id)
    if not id then return nil, 'That message cannot be replied to.' end
    local e = byId[id]
    if not e then return nil, 'That message is too old to reply to.' end
    if not e.recipients[src] then return nil, 'You can only reply to messages you received.' end
    return e
end

function H.size() return count end

function H.reset()
    byId, order, head, count, nextId = {}, {}, 0, 0, 0
end
