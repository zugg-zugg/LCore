-- Text chat for a text-only server (no voice). Messages typed into VI:MP's built-in chat are
-- caught on the server and re-sent in character, by range:
--   plain text -> "First Last says: ..."     (sayRange)
--   /me /do /shout /whisper /b /ooc /pm
-- Players who have not picked a character cannot chat.

local U = MyMod.Util
local err = MyMod.err

local Chat = {}
MyMod.Chat = Chat

local function cfg() return MyMod.Config.Server.chat end

function Chat.sanitize(msg)
    if type(msg) ~= 'string' then return nil end
    msg = U.trim(U.collapseSpaces(msg:gsub('%c', ' ')))
    if msg == '' then return nil end
    return U.utf8Truncate(msg, cfg().maxLength)
end

local function nameOf(src)
    local s = MyMod.Sessions.get(src)
    return s and s.character and s.character.fullName or ('Player ' .. tostring(src))
end

-- Players within `range` of src. Unknown positions fall back per config.
function Chat.recipients(src, range)
    local list = {}
    local origin = MyMod.Characters.positionOf(src)
    for _, s in ipairs(MyMod.Sessions.playing()) do
        if s.src == src then
            list[#list + 1] = s.src
        elseif origin then
            local d = MyMod.Characters.distanceBetween(src, s.src)
            if d and d <= range then list[#list + 1] = s.src end
        elseif cfg().globalFallback then
            list[#list + 1] = s.src
        end
    end
    return list
end

local function sendLocal(src, range, text)
    for _, target in ipairs(Chat.recipients(src, range)) do
        MyMod.Platform.chat(target, text)
    end
    if cfg().logToConsole then MyMod.Log.info('chat', '%s', text) end
end

function Chat.say(src, msg)
    msg = Chat.sanitize(msg)
    if not msg then return end
    sendLocal(src, cfg().sayRange, ('%s says: %s'):format(nameOf(src), msg))
end

function Chat.emote(src, action)
    action = Chat.sanitize(action)
    if not action then return end
    sendLocal(src, cfg().emoteRange, ('* %s %s'):format(nameOf(src), action))
end

function Chat.describe(src, text)
    text = Chat.sanitize(text)
    if not text then return end
    sendLocal(src, cfg().emoteRange, ('* %s (( %s ))'):format(text, nameOf(src)))
end

function Chat.shout(src, msg)
    msg = Chat.sanitize(msg)
    if not msg then return end
    sendLocal(src, cfg().shoutRange, ('%s shouts: %s!'):format(nameOf(src), (msg:gsub('[!%.]+$', ''))))
end

function Chat.whisper(src, msg)
    msg = Chat.sanitize(msg)
    if not msg then return end
    sendLocal(src, cfg().whisperRange, ('%s whispers: %s'):format(nameOf(src), msg))
end

function Chat.localOoc(src, msg)
    msg = Chat.sanitize(msg)
    if not msg then return end
    sendLocal(src, cfg().sayRange, ('(( %s [%d]: %s ))'):format(nameOf(src), src, msg))
end

function Chat.ooc(src, msg)
    msg = Chat.sanitize(msg)
    if not msg then return end
    local line = ('[OOC] %s [%d]: %s'):format(nameOf(src), src, msg)
    for _, s in ipairs(MyMod.Sessions.playing()) do MyMod.Platform.chat(s.src, line) end
    if cfg().logToConsole then MyMod.Log.info('chat', '%s', line) end
end

function Chat.pm(src, target, msg)
    msg = Chat.sanitize(msg)
    local ts = MyMod.Sessions.get(target)
    if not msg or not ts or ts.stage ~= 'playing' or target == src then
        return err('invalid_target', 'Usage: /pm <player id> <message>')
    end
    MyMod.Platform.chat(target, ('[PM from %s [%d]] %s'):format(nameOf(src), src, msg))
    MyMod.Platform.chat(src, ('[PM to %s [%d]] %s'):format(nameOf(target), target, msg))
end

MyMod.Modules.register({
    name = 'chat',
    dependsOn = { 'characters' },
    onStart = function()
        local Commands = MyMod.Commands

        -- Built-in chat messages (cancelable): replace the default broadcast with ranged IC chat.
        AddEventHandler('chatMessage', function(author, _, message)
            local src = tonumber(author) or tonumber(source)
            CancelEvent()
            if not src or type(message) ~= 'string' or message:sub(1, 1) == '/' then return end
            local s = MyMod.Sessions.get(src)
            if not s or s.stage ~= 'playing' then
                MyMod.Platform.chat(src, 'Pick a character before chatting.')
                return
            end
            Chat.say(src, message)
        end)

        local function textCommand(name, help, fn)
            Commands.player(name, { usage = '<text>', help = help }, function(src, _, _, raw)
                fn(src, Commands.restOf(raw, 0))
            end)
        end

        textCommand('me', 'Describe an action', Chat.emote)
        textCommand('do', 'Describe the environment', Chat.describe)
        textCommand('shout', 'Shout (longer range)', Chat.shout)
        textCommand('s', 'Shout (longer range)', Chat.shout)
        textCommand('whisper', 'Whisper (very short range)', Chat.whisper)
        textCommand('w', 'Whisper (very short range)', Chat.whisper)
        textCommand('b', 'Local out-of-character chat', Chat.localOoc)
        textCommand('ooc', 'Global out-of-character chat', Chat.ooc)

        Commands.player('pm', { usage = '<id> <text>', help = 'Private message' }, function(src, _, args, raw)
            return Chat.pm(src, U.toInteger(args[1]), Commands.restOf(raw, 1))
        end)
    end,
})
