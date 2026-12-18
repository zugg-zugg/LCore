-- The message pipeline. Every line, whether from the chat window, VI:MP's built-in chat,
-- a slash command or another resource, goes through Pipeline.send:
--
--   channel enabled -> can chat -> mute -> access (ACE, department, vehicle/item)
--   -> rate limit -> clean + length -> profanity -> duplicate -> kind.prepare (arguments)
--   -> reply check -> beforeMessage hooks -> recipients -> ignore lists -> @target
--   -> transform -> render -> deliver -> remember (replies) -> log -> message hook
--
-- The client never decides who hears what.

RPChat.Pipeline = {}
local PL = RPChat.Pipeline
local E, U = RPChat.Engine, RPChat.Util
local Reg, I, S, R = RPChat.Registry, RPChat.Integration, RPChat.Sanitize, RPChat.RateLimit
local F, H, Players, K = RPChat.Format, RPChat.History, RPChat.Players, RPChat.Kinds

PL.EVENT_MESSAGE = 'lcore-rpchat:msg'

local function ok(data) return { ok = true, data = data } end
local function fail(code, message) return { ok = false, error = code, message = message } end
PL.ok, PL.fail = ok, fail

local function isStaff(src, object)
    return E.isAceAllowed(src, 'rpchat.admin') or (object and E.isAceAllowed(src, object))
end
PL.isStaff = isStaff

-- System lines (help, errors, notices). target -1 = everyone. src 0 = console.
function PL.system(target, text, kind)
    if target == 0 or target == nil then
        E.log('info', '%s', text)
        return
    end
    local payload = {
        id = 0, ch = 'system', style = 'system', kind = kind or 'info',
        color = kind == 'error' and RPChat.Config.ui.errorColor or RPChat.Config.ui.systemColor,
        segs = { { t = 'text', v = tostring(text) } }, ts = E.now(),
    }
    E.toClient(target, PL.EVENT_MESSAGE, payload)
end

local function refuse(src, code, message, counts)
    if counts and src ~= 0 and R.violation(src) then
        local minutes = RPChat.Config.rateLimit.autoMuteMinutes or 2
        PL.mute(src, minutes, 'Automatic: spam', 'system')
        message = message .. (' You have been muted for %d minute(s).'):format(minutes)
    end
    PL.system(src, message, 'error')
    return fail(code, message)
end

-- Mutes -------------------------------------------------------------------------------

-- Mutes a connected player for `minutes`. Returns ok or fail.
function PL.mute(src, minutes, reason, by)
    local st = Players.get(src)
    if not st or not st.license then return fail('not_found', 'Player not found.') end
    minutes = U.clamp(math.floor(tonumber(minutes) or 0), 1, RPChat.Config.mutes.maxMinutes or 10080)
    local untilTs = E.now() + minutes * 60
    Players.setMute(st.license, untilTs, reason, by)
    RPChat.LogStore.saveMute(st.license, untilTs, reason, by)
    PL.system(src, ('You are muted for %d minute(s)%s.'):format(minutes, reason and reason ~= '' and (': ' .. reason) or ''), 'error')
    return ok({ minutes = minutes, untilTs = untilTs })
end

function PL.unmuteLicense(license)
    if not Players.muteByLicense(license) then return false end
    Players.setMute(license, nil)
    RPChat.LogStore.deleteMute(license)
    return true
end

-- Access --------------------------------------------------------------------------------

-- Can src post to channel `c`? Returns true or false, message.
function PL.canUse(src, c, bypass)
    if c.permission and not bypass and not E.isAceAllowed(src, c.permission) then
        return false, ('You cannot use %s.'):format(c.label)
    end
    if type(c.departments) == 'table' and #c.departments > 0 and not bypass then
        local member = false
        for _, d in ipairs(c.departments) do
            if I.isInDepartment(src, d) then member = true break end
        end
        if not member then return false, ('%s is limited to certain departments.'):format(c.label) end
    end
    local req = c.requires
    if type(req) == 'table' and req.vehicleOrItem and not bypass then
        local st = Players.get(src)
        local inVehicle = st and st.inVehicle
        if not inVehicle and not (req.item and I.hasItem(src, req.item)) then
            return false, req.item and ('You need to be in a vehicle or carry a %s.'):format(req.item)
                or 'You need to be in a vehicle.'
        end
    end
    return true
end

-- Delivery --------------------------------------------------------------------------------

local function senderKey(src) return src end

-- Builds the payload a client receives. Clients get only display data.
local function payloadFor(msg, segs, style, channelId, color)
    return {
        id = msg.id, ch = channelId or msg.channel, style = style or msg.style,
        color = color or msg.color, prefix = msg.prefix, segs = segs, ts = msg.ts,
        sid = senderKey(msg.src), name = msg.name,
        to = msg.target and { id = msg.target, name = msg.targetName } or nil,
        reply = msg.reply, thread = msg.thread, tts = msg.tts,
    }
end

local function deliver(list, payload)
    for _, target in ipairs(list) do
        E.toClient(target, PL.EVENT_MESSAGE, payload)
    end
end

local function logTarget(msg, ctx)
    if msg.targetName then return 'to:' .. msg.targetName end
    if ctx.frequency then return 'freq:' .. K.formatFrequency(ctx.frequency) end
    if ctx.department then return 'dept:' .. ctx.department end
    return ''
end

-- Main entry ------------------------------------------------------------------------------

-- Sends `text` from `src` on channel `channelId`.
-- opts: { replyTo = id, bypass = bool (skip checks, for trusted API calls), silent = bool }
-- Returns { ok = true, data = { id } } or { ok = false, error, message }.
function PL.send(src, channelId, text, opts)
    opts = opts or {}
    src = tonumber(src)
    if not src or src <= 0 then return fail('invalid_source', 'Invalid sender.') end
    local c = Reg.channel(channelId)
    if not c then return refuse(src, 'unknown_channel', 'That channel does not exist.') end
    if not I.canChat(src) then return refuse(src, 'cannot_chat', 'Pick a character before chatting.') end

    local bypass = opts.bypass == true or E.isAceAllowed(src, 'rpchat.bypass')

    local mute = Players.muteOf(src)
    if mute and not opts.bypass then
        local left = math.max(1, math.ceil((mute.untilTs - E.now()) / 60))
        return refuse(src, 'muted', ('You are muted for %d more minute(s).'):format(left))
    end

    local can, why = PL.canUse(src, c, opts.bypass == true or isStaff(src))
    if not can then return refuse(src, 'forbidden', why) end

    if not bypass and not R.take(src, 'messages') then
        return refuse(src, 'rate_limited', 'You are sending messages too quickly.', true)
    end

    local clean, code, msgText = S.message(text)
    if not clean then return refuse(src, code, msgText) end
    local filtered, pcode, pmsg = S.profanity(clean, c.id)
    if not filtered then return refuse(src, pcode, pmsg, true) end

    if not bypass and R.isDuplicate(src, c.id .. '\0' .. filtered) then
        return refuse(src, 'duplicate', 'You just said that.', true)
    end

    local ctx = {
        src = src, channel = c, text = filtered, vars = {}, extras = {}, bypass = bypass,
    }
    local kind = Reg.kind(c.kind)
    if not kind then return refuse(src, 'bad_channel', ('Channel %s has an unknown kind.'):format(c.id)) end
    if kind.prepare then
        local okPrep, prepMsg = kind.prepare(ctx)
        if not okPrep then return refuse(src, 'invalid', prepMsg or 'That message cannot be sent.') end
    end
    if ctx.text == '' then return refuse(src, 'empty', 'Type something first.') end

    local parent
    local features = RPChat.Config.ui.features or {}
    if opts.replyTo ~= nil and features.replies == false then
        return refuse(src, 'replies_off', 'Replies are turned off on this server.')
    end
    if opts.replyTo ~= nil then
        local p, replyWhy = H.replyTarget(src, opts.replyTo)
        if not p then return refuse(src, 'bad_reply', replyWhy) end
        parent = p
    end

    local allowed, hookWhy = Reg.emit('beforeMessage', ctx)
    if not allowed then return refuse(src, 'cancelled', hookWhy or 'That message was not sent.') end

    local recipients = kind.recipients(ctx) or {}

    -- Ignore lists (the sender always sees their own line).
    if not bypass then
        local kept = {}
        for _, r in ipairs(recipients) do
            if r == src or not Players.ignores(r, src) then kept[#kept + 1] = r end
        end
        recipients = kept
    end

    -- "@John hello" / "@12 hello": still heard by everyone in range, with the addressee
    -- highlighted. Only players who hear the message can be addressed.
    if c.targeting and not ctx.target then
        local token, rest = ctx.text:match('^@(%S+)%s+(.+)$')
        if token then
            local others = {}
            for _, r in ipairs(recipients) do
                if r ~= src then others[#others + 1] = r end
            end
            local t, tWhy = K.findPlayer(token, others)
            if t then
                ctx.target = t
                ctx.text = rest
                ctx.vars.target = I.displayName(t, c.nameStyle)
            else
                PL.system(src, tWhy == 'ambiguous' and ('More than one person nearby matches @%s.'):format(token)
                    or ('Nobody nearby matches @%s; sent without addressing.'):format(token), 'info')
            end
        end
    end

    if c.transform then
        local tf = Reg.transform(c.transform)
        if tf then tf(ctx) else E.log('warn', 'channel %s: unknown transform %s', c.id, tostring(c.transform)) end
    end

    local name = I.displayName(src, c.nameStyle)
    ctx.vars.name = name
    ctx.vars.text = ctx.text
    ctx.vars.id = tostring(src)

    local msg = {
        id = H.nextId(), channel = c.id, style = c.style, color = c.color, prefix = c.prefix,
        ts = E.now(), src = src, name = name, text = ctx.text, tts = c.tts == true,
        target = ctx.target, targetName = ctx.vars.target and ctx.target and ctx.vars.target or nil,
    }
    if parent then
        msg.thread = parent.thread
        msg.reply = { id = parent.id, name = parent.name, excerpt = parent.excerpt }
    else
        msg.thread = msg.id
    end

    local segs = F.render(c.format, ctx.vars)
    msg.plain = F.plain(segs)
    deliver(recipients, payloadFor(msg, segs))

    local everyone = {}
    for _, r in ipairs(recipients) do everyone[#everyone + 1] = r end
    for _, extra in ipairs(ctx.extras) do
        local exSegs = F.render(extra.format or c.format, ctx.vars)
        deliver(extra.recipients, payloadFor(msg, exSegs, extra.style, extra.channel, extra.color))
        for _, r in ipairs(extra.recipients) do everyone[#everyone + 1] = r end
    end

    H.record(msg, everyone)

    if c.log ~= false then
        RPChat.LogStore.add({
            ts = msg.ts, channel = c.id, src = src, license = (Players.get(src) or {}).license or '',
            player = E.playerName(src) or '', character = I.characterName(src) or '',
            target = logTarget(msg, ctx), text = msg.text,
        })
    end

    ctx.delivered = everyone
    if kind.after then kind.after(ctx, msg) end

    Players.touch(src)
    if RPChat.Presence then
        RPChat.Presence.activity(src)
        RPChat.Presence.setTyping(src, false)
    end

    local public = {
        id = msg.id, channel = c.id, src = src, name = name, text = msg.text, plain = msg.plain,
        target = msg.target, thread = msg.thread, replyTo = parent and parent.id or nil,
        recipients = everyone, ts = msg.ts,
    }
    Reg.emit('message', public)
    E.emitLocal('lcore-rpchat:message', public)

    if ctx.positionUnknown and RPChat.Config.position.unknownFallback == 'sender' then
        PL.system(src, 'Your position is not known yet, so only you saw that.', 'info')
    end
    return ok({ id = msg.id, recipients = #everyone })
end

-- Slash commands ----------------------------------------------------------------------------

-- Runs /name rest for src. `line` is the original text (forwarded for unknown commands).
-- fromNative: the call came from RegisterCommand, so never forward (it would loop).
function PL.command(src, name, rest, opts, line, fromNative)
    local cmd = Reg.command(name)
    if not cmd then
        if fromNative or not RPChat.Config.forwardUnknownCommands then
            return refuse(src, 'unknown_command', ('Unknown command /%s. Try /chathelp.'):format(tostring(name)))
        end
        if src ~= 0 and not E.isAceAllowed(src, 'rpchat.bypass') and not R.take(src, 'commands') then
            return refuse(src, 'rate_limited', 'You are using commands too quickly.', true)
        end
        if not E.executeCommand(src, line) then
            return refuse(src, 'unknown_command', ('Unknown command /%s.'):format(tostring(name)))
        end
        return ok({ forwarded = true })
    end
    if cmd.channel then
        if src == 0 then return refuse(0, 'console', 'Channel commands can only be used in game.') end
        return PL.send(src, cmd.channel, rest or '', opts)
    end
    if cmd.permission and src ~= 0 and not isStaff(src, cmd.permission) then
        return refuse(src, 'forbidden', ('You do not have permission to use /%s.'):format(name))
    end
    if src ~= 0 and not E.isAceAllowed(src, 'rpchat.bypass') and not R.take(src, 'commands') then
        return refuse(src, 'rate_limited', 'You are using commands too quickly.', true)
    end
    local success, res = pcall(cmd.handler, src, rest or '', opts or {})
    if not success then
        E.log('error', '/%s failed: %s', name, tostring(res))
        return refuse(src, 'internal_error', 'That command failed.')
    end
    if type(res) == 'string' then
        PL.system(src, res, 'info')
        return ok({ message = res })
    end
    if type(res) == 'table' and res.ok ~= nil then
        if res.message then PL.system(src, res.message, res.ok and 'success' or 'error') end
        return res
    end
    return ok()
end

-- A raw line from a player's chat window: a /command or text for `opts.channel`.
function PL.submit(src, line, opts)
    if type(line) ~= 'string' then return fail('invalid', 'Invalid message.') end
    if #line > 4096 then return refuse(src, 'too_long', 'That message is far too long.', true) end
    opts = type(opts) == 'table' and opts or {}
    local trimmed = line:match('^%s*(.-)%s*$')
    if trimmed == '' then return fail('empty', 'Type something first.') end
    local sendOpts = { replyTo = U.toInteger(opts.replyTo) }
    if trimmed:sub(1, 1) == '/' then
        local name, rest = U.splitCommand(trimmed)
        if not name then return refuse(src, 'unknown_command', 'Type a command after the slash.') end
        return PL.command(src, name, rest, sendOpts, trimmed, false)
    end
    local channelId = RPChat.Config.defaultChannel
    if type(opts.channel) == 'string' and opts.channel ~= channelId then
        local c = Reg.channel(opts.channel)
        if not c or not c.selectable then return refuse(src, 'unknown_channel', 'You cannot type into that channel.') end
        channelId = opts.channel
    end
    return PL.send(src, channelId, trimmed, sendOpts)
end
