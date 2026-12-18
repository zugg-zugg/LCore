-- Built-in commands that are not channels. Each handler is registered under the name and
-- aliases given in config.commands, so servers rename or disable them there.
-- Handlers return a string (shown to the caller), a result table, or nothing.

RPChat.Commands = {}
local C = RPChat.Commands
local E, U = RPChat.Engine, RPChat.Util
local Reg, Players, K, I, PL, LF = RPChat.Registry, RPChat.Players, RPChat.Kinds, RPChat.Integration, RPChat.Pipeline, RPChat.LogFormat

C.EVENT_STATE = 'lcore-rpchat:state'

local function result(okv, message) return { ok = okv, message = message } end

function C.pushState(src)
    local st = Players.get(src)
    if not st then return end
    E.toClient(src, C.EVENT_STATE, {
        frequency = st.frequency and K.formatFrequency(st.frequency) or nil,
        departments = (I.departments(src)),
        muted = Players.muteOf(src) ~= nil,
    })
end

local handlers = {}

-- /radio <frequency|off>
function handlers.radio(src, rest)
    if src == 0 then return 'Only players have radios.' end
    local st = Players.get(src)
    local arg = U.trim(rest or '')
    local R = RPChat.Config.radio
    if arg == '' then
        return st.frequency and ('Your radio is on %s MHz. /radio off to turn it off.'):format(K.formatFrequency(st.frequency))
            or 'Your radio is off. /radio <frequency> to tune in.'
    end
    if arg:lower() == 'off' then
        st.frequency = nil
        C.pushState(src)
        return result(true, 'Radio off.')
    end
    local f = tonumber(arg)
    if not f or not U.isFinite(f) then return result(false, 'Usage: /radio <frequency|off>') end
    f = math.floor(f * 10 + 0.5) / 10
    if f < R.minFrequency or f > R.maxFrequency then
        return result(false, ('Frequencies go from %s to %s.'):format(K.formatFrequency(R.minFrequency), K.formatFrequency(R.maxFrequency)))
    end
    local staff = PL.isStaff(src)
    if R.requireItem and not staff and not I.hasItem(src, R.requireItem) then
        return result(false, 'You need a radio to do that.')
    end
    if not staff and not K.radioAllowed(src, f) then
        return result(false, 'That frequency is restricted.')
    end
    st.frequency = f
    C.pushState(src)
    return result(true, ('Radio tuned to %s MHz. Talk with /%s <text>.'):format(K.formatFrequency(f),
        (Reg.channel('radio') and Reg.channel('radio').commands[1]) or 'r'))
end

local function resolveOrSay(who)
    if not who or who == '' then return nil, 'Name a player by id or name.' end
    local t, why = K.findPlayer(who, E.players())
    if not t then
        return nil, why == 'ambiguous' and ('More than one player matches "%s"; use their id.'):format(who)
            or ('No player matches "%s".'):format(who)
    end
    return t
end

function handlers.ignore(src, rest)
    if src == 0 then return 'Only players can ignore.' end
    local t, why = resolveOrSay(U.trim(rest or ''))
    if not t then return result(false, why) end
    if t == src then return result(false, 'You cannot ignore yourself.') end
    if not Players.ignore(src, t) then return result(false, 'Could not ignore that player.') end
    return result(true, ('You no longer see messages from %s.'):format(E.playerName(t) or t))
end

function handlers.unignore(src, rest)
    if src == 0 then return 'Only players can ignore.' end
    local t, why = resolveOrSay(U.trim(rest or ''))
    if not t then return result(false, why) end
    if not Players.unignore(src, t) then return result(false, 'You were not ignoring that player.') end
    return result(true, ('You see messages from %s again.'):format(E.playerName(t) or t))
end

function handlers.ignorelist(src)
    if src == 0 then return 'Only players have ignore lists.' end
    local list = Players.ignoreList(src)
    if #list == 0 then return 'You are not ignoring anyone.' end
    return 'Ignoring: ' .. table.concat(list, ', ')
end

function handlers.clearscenes(src)
    if src == 0 then return 'Only players place scenes.' end
    local n = RPChat.Presence.clearScenes(src)
    return result(true, n == 0 and 'You have no scenes.' or ('Removed %d scene(s).'):format(n))
end

-- /chatmute <id|name> <minutes> [reason]
function handlers.chatmute(src, rest)
    local who, after = U.firstWord(rest or '')
    local minutesStr, reason = U.firstWord(after or '')
    local minutes = U.toInteger(minutesStr)
    if not who or not minutes or minutes <= 0 then return result(false, 'Usage: /chatmute <id|name> <minutes> [reason]') end
    local t, why = resolveOrSay(who)
    if not t then return result(false, why) end
    local by = src == 0 and 'console' or (E.playerName(src) or tostring(src))
    local r = PL.mute(t, minutes, reason, by)
    if not r.ok then return r end
    E.log('info', '%s muted %s (%d) for %d min: %s', by, E.playerName(t) or '?', t, r.data.minutes, reason or '')
    return result(true, ('Muted %s for %d minute(s).'):format(E.playerName(t) or t, r.data.minutes))
end

-- /chatunmute <id|name|license:...>
function handlers.chatunmute(src, rest)
    local arg = U.trim(rest or '')
    if arg == '' then return result(false, 'Usage: /chatunmute <id|name|license>') end
    local license = arg:match('^license:%x+$') and arg or nil
    if not license then
        local t, why = resolveOrSay(arg)
        if not t then return result(false, why) end
        license = (Players.get(t) or {}).license
    end
    if not license or not PL.unmuteLicense(license) then return result(false, 'That player is not muted.') end
    return result(true, 'Unmuted.')
end

-- /chatlog [export] filters...
function handlers.chatlog(src, rest)
    local first, after = U.firstWord(rest or '')
    local exporting = first and first:lower() == 'export'
    local query = exporting and after or (rest or '')
    local filters, e = LF.parseQuery(query, E.now())
    if not filters then return result(false, 'Query error: ' .. e) end
    local L = RPChat.Config.logging
    if exporting then
        local okExp, where, n = RPChat.LogStore.export(filters)
        if not okExp then return result(false, where) end
        E.log('info', '%s exported %d chat log rows to %s', src == 0 and 'console' or (E.playerName(src) or src), n, where)
        return result(true, ('Exported %d line(s) to %s.'):format(n, where))
    end
    local limit = src == 0 and (filters.limit or 200) or math.min(filters.limit or L.searchLimit, L.searchLimit)
    local records, err = RPChat.LogStore.search(filters, limit)
    if not records then return result(false, err) end
    if #records == 0 then return 'No log lines match.' end
    for _, r in ipairs(records) do PL.system(src, LF.pretty(r), 'info') end
    return ('%d line(s) shown (newest last).'):format(#records)
end

local KIND_TEXT = {
    global = 'Heard by everyone.',
    direct = 'Sent to one player.',
    radio = 'Heard on your radio frequency.',
    department = 'Heard by your department.',
    scene = 'A scene description for people nearby.',
}

-- One line for a channel with no `description` (for example one added through the API).
local function channelText(c)
    if type(c.description) == 'string' and c.description ~= '' then return c.description end
    if c.kind == 'proximity' and tonumber(c.radius) then
        return ('Heard by people within %d m.'):format(math.floor(c.radius + 0.5))
    end
    return KIND_TEXT[c.kind] or ('Speak in %s.'):format(c.label)
end

-- The commands this player may use, as { group, usage, aliases, text } entries.
function C.helpEntries(src)
    local entries = {}
    local staff = src == 0 or PL.isStaff(src)

    local chans = {}
    for _, c in pairs(Reg.channels()) do chans[#chans + 1] = c end
    table.sort(chans, function(a, b) return a.label:lower() < b.label:lower() end)
    for _, c in ipairs(chans) do
        local allowed = src == 0 or PL.canUse(src, c, staff)
        if allowed and c.kind == 'department' and src ~= 0 then allowed = #(I.departments(src)) > 0 end
        local names = {}
        for _, n in ipairs(c.commands) do
            local cmd = type(n) == 'string' and Reg.command(n)
            if cmd and cmd.channel == c.id then names[#names + 1] = '/' .. n:lower() end
        end
        if allowed and #names > 0 then
            entries[#entries + 1] = {
                group = 'Talking', usage = names[1] .. ' <text>',
                aliases = { table.unpack(names, 2) }, text = channelText(c),
            }
        end
    end

    -- Other commands, one entry per usage line, with their other names as aliases.
    local byHelp, order = {}, {}
    local names = {}
    for name in pairs(Reg.commands()) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local cmd = Reg.command(name)
        if not cmd.channel and (not cmd.permission or src == 0 or PL.isStaff(src, cmd.permission)) then
            local e = byHelp[cmd.help]
            if not e then
                e = { group = cmd.permission and 'Staff' or 'Commands', usage = cmd.help, aliases = {},
                    text = type(cmd.description) == 'string' and cmd.description or '' }
                byHelp[cmd.help] = e
                order[#order + 1] = e
            end
            local main = cmd.help:match('^/([%w_%-]+)')
            if main ~= name then e.aliases[#e.aliases + 1] = '/' .. name end
        end
    end
    for _, e in ipairs(order) do entries[#entries + 1] = e end
    return entries
end

C.EVENT_HELP = 'lcore-rpchat:help'

-- Players get a searchable window (the client event); the console gets text.
function handlers.chathelp(src)
    local entries = C.helpEntries(src)
    if src == 0 then
        local lines = {}
        for _, e in ipairs(entries) do lines[#lines + 1] = ('%s  %s'):format(e.usage, e.text) end
        return table.concat(lines, '\n')
    end
    E.toClient(src, C.EVENT_HELP, { entries = entries })
    return { ok = true, data = { entries = entries } }
end

C.handlers = handlers

-- Registers enabled built-ins from config. Returns how many names were registered.
function C.loadConfig()
    local n = 0
    for name, def in pairs(RPChat.Config.commands or {}) do
        local h = handlers[name]
        if def.enabled ~= false and h then
            local spec = { handler = h, permission = def.permission, help = def.help, description = def.description }
            if Reg.addCommand(name, spec) then n = n + 1 end
            for _, alias in ipairs(def.aliases or {}) do
                if Reg.addCommand(alias, spec) then n = n + 1 end
            end
        elseif not h then
            E.log('warn', 'config.commands.%s has no built-in handler', name)
        end
    end
    return n
end
