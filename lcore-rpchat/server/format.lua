-- Message templates -> display segments, plus the built-in text transforms.
--
-- A channel's `format` such as '{name} says{to}: {text}' becomes a list of segments:
--   { {t='name', v='John Smith'}, {t='fmt', v=' says'}, {t='fmt', v=' (to '},
--     {t='target', v='Jane'}, {t='fmt', v=')'}, {t='fmt', v=': '}, {t='text', v='Hi'} }
-- The UI styles each segment type and renders values with textContent, so player text
-- can never become markup.

RPChat.Format = {}
local F = RPChat.Format
local E = RPChat.Engine

-- Token -> segment type. Tokens not listed here render as literal text.
local TOKENS = {
    name = 'name', text = 'text', target = 'target', id = 'meta',
    freq = 'meta', dept = 'meta', result = 'meta',
}

local function push(out, t, v)
    if v == nil or v == '' then return end
    local last = out[#out]
    if t == 'fmt' and last and last.t == 'fmt' then
        last.v = last.v .. v              -- merge neighbouring literal text
    else
        out[#out + 1] = { t = t, v = v }
    end
end

local function render(template, vars, out, depth)
    local pos = 1
    while true do
        local a, b, token = template:find('{(%a+)}', pos)
        if not a then
            push(out, 'fmt', template:sub(pos))
            break
        end
        push(out, 'fmt', template:sub(pos, a - 1))
        if token == 'to' then
            if vars.target and depth == 0 then
                render(RPChat.Config.targetFormat or ' (to {target})', vars, out, depth + 1)
            end
        elseif TOKENS[token] then
            local v = vars[token]
            if v ~= nil then push(out, TOKENS[token], tostring(v)) end
        else
            push(out, 'fmt', '{' .. token .. '}')
        end
        pos = b + 1
    end
    return out
end

function F.render(template, vars)
    return render(template, vars or {}, {}, 0)
end

-- Segments -> plain text (for logs, TTS and copy).
function F.plain(segments)
    local parts = {}
    for i, s in ipairs(segments) do parts[i] = s.v end
    return table.concat(parts)
end

-- Built-in transforms ---------------------------------------------------------------------
-- A transform receives ctx (fields: src, channel, text, vars) and may change ctx.text or
-- add ctx.vars entries. It runs after sanitising and hooks, before rendering.

RPChat.Registry.addTransform('shout', function(ctx)
    local t = ctx.text:gsub('[%.,;:%s]+$', '')
    if not t:match('[!?]$') then t = t .. '!' end
    ctx.text = t
end)

RPChat.Registry.addTransform('try', function(ctx)
    local cfg = RPChat.Config.try or {}
    local success = E.random() < (cfg.successChance or 0.5)
    ctx.vars.result = success and (cfg.success or 'succeeds') or (cfg.failure or 'fails')
    ctx.success = success
    -- "tries to open the door." -> drop the trailing full stop the format adds itself.
    ctx.text = ctx.text:gsub('[%.%s]+$', '')
end)
