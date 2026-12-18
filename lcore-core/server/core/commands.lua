-- Command helpers.
--   Commands.admin(name, opts, handler)   ACE-restricted (command.<name>); console allowed.
--   Commands.player(name, opts, handler)  for players in a given stage (default 'playing').
-- Handlers run in their own thread and may return a string, a result, or nothing.

LCore.Commands = {}
local C = LCore.Commands
local U = LCore.Util

C.list = {}

function C.reply(src, message, kind)
    if src == 0 or src == nil then
        LCore.Log.info('command', '%s', message)
    else
        LCore.Platform.chat(src, message)
        if kind then LCore.RPC.notify(src, message, kind) end
    end
end

local function deliver(src, res)
    if res == nil then return end
    if type(res) == 'string' then return C.reply(src, res) end
    if LCore.isResult(res) then
        if res.ok then
            local msg = type(res.data) == 'table' and res.data.message or (type(res.data) == 'string' and res.data) or 'Done.'
            C.reply(src, msg, 'success')
        else
            C.reply(src, 'Error: ' .. (res.message or res.error), 'error')
        end
    end
end

local function run(name, src, handler, ...)
    local args = table.pack(...)
    CreateThread(function()
        local ok, res = pcall(handler, table.unpack(args, 1, args.n))
        if not ok then
            LCore.Log.error('command', '/%s failed: %s', name, tostring(res))
            res = LCore.err('internal_error', 'Command failed.')
        end
        deliver(src, res)
    end)
end

function C.admin(name, opts, handler)
    opts = opts or {}
    RegisterCommand(name, function(src, args, raw)
        src = tonumber(src) or 0
        -- Re-checked here as well as by the restricted flag (defence in depth).
        if not LCore.Permissions.has(src, 'command.' .. name) then
            return C.reply(src, 'You do not have permission to use /' .. name .. '.', 'error')
        end
        if src ~= 0 then
            LCore.Log.info('admin', '%s (%d) ran: /%s %s', LCore.Platform.getName(src) or '?', src, name, table.concat(args or {}, ' '))
        end
        run(name, src, handler, src, args or {}, raw or '')
    end, true)
    C.list[#C.list + 1] = { name = name, usage = opts.usage or '', help = opts.help or '', admin = true }
end

function C.player(name, opts, handler)
    opts = opts or {}
    local stage = opts.stage or 'playing'
    RegisterCommand(name, function(src, args, raw)
        src = tonumber(src) or 0
        if src == 0 then return C.reply(0, '/' .. name .. ' can only be used in game.') end
        local s = LCore.Sessions.get(src)
        if not s or not LCore.Sessions.stageAllowed(stage, s.stage) then
            return C.reply(src, 'You need to be playing a character to use /' .. name .. '.')
        end
        run(name, src, handler, src, s, args or {}, raw or '')
    end, false)
    C.list[#C.list + 1] = { name = name, usage = opts.usage or '', help = opts.help or '', admin = false }
end

-- Text after the first `skip` arguments of a raw command line.
function C.restOf(raw, skip)
    local rest = raw:gsub('^%s*/?%S+', '', 1)
    for _ = 1, skip or 0 do rest = rest:gsub('^%s*%S+', '', 1) end
    return U.trim(rest)
end

-- Resolves a target argument: a server id of someone playing, or "c<id>" for any character.
-- Returns ok({characterId, src?, name}) or err.
function C.resolveTarget(arg)
    if type(arg) ~= 'string' or arg == '' then
        return LCore.err('invalid_target', 'Specify a player id, or c<characterId> for an offline character.')
    end
    local charId = arg:match('^[cC](%d+)$')
    if charId then
        local ch = LCore.Characters and LCore.Characters.get(tonumber(charId))
        if not ch then return LCore.err('not_found', 'No character with id ' .. charId .. '.') end
        local s = LCore.Sessions.findByCharacter(ch.id)
        return LCore.ok({ characterId = ch.id, src = s and s.src or nil, name = ch.fullName })
    end
    local src = U.toInteger(arg)
    local s = src and LCore.Sessions.get(src)
    if not s or not s.character then
        return LCore.err('not_found', 'Player ' .. arg .. ' is not playing a character.')
    end
    return LCore.ok({ characterId = s.character.id, src = src, name = s.character.fullName })
end
