-- Delivery kinds: how a channel picks its recipients. A channel names its kind in config;
-- other resources can add kinds through the API (registerKind).
--
-- A kind is { prepare = fn(ctx) -> true | false, message,  recipients = fn(ctx) -> {src...},
--             after = fn(ctx, msg)? }
-- ctx fields: src, channel (definition), text, vars (template values), extras (additional
-- deliveries: { recipients = {...}, format = '...' }).

RPChat.Kinds = {}
local K = RPChat.Kinds
local E, U = RPChat.Engine, RPChat.Util
local Reg, I, Sp, Players = RPChat.Registry, RPChat.Integration, RPChat.Spatial, RPChat.Players

-- Everyone who may receive chat.
function K.everyone()
    local out = {}
    for _, src in ipairs(E.players()) do
        if I.canChat(src) then out[#out + 1] = src end
    end
    return out
end

-- Resolves "12", "#12", "John", "John_Smith" or "John Smith" to one player among
-- `candidates` (default: everyone who can chat). Returns src, or nil, 'none' | 'ambiguous'.
function K.findPlayer(query, candidates)
    if type(query) ~= 'string' or query == '' then return nil, 'none' end
    candidates = candidates or K.everyone()
    local idq = query:match('^#?(%d+)$')
    if idq then
        local id = tonumber(idq)
        for _, src in ipairs(candidates) do
            if src == id then return src end
        end
        return nil, 'none'
    end
    local q = query:gsub('_', ' '):lower()
    local exact, partial = {}, {}
    for _, src in ipairs(candidates) do
        local names = { I.characterName(src), E.playerName(src) }
        local hitExact, hitPartial = false, false
        for _, n in ipairs(names) do
            if type(n) == 'string' then
                local ln = n:lower()
                if ln == q then hitExact = true end
                -- A whole first or last name counts as exact; a prefix as partial.
                for part in ln:gmatch('%S+') do
                    if part == q then hitExact = true end
                end
                if ln:sub(1, #q) == q then hitPartial = true end
            end
        end
        if hitExact then exact[#exact + 1] = src elseif hitPartial then partial[#partial + 1] = src end
    end
    local list = #exact > 0 and exact or partial
    if #list == 1 then return list[1] end
    if #list > 1 then return nil, 'ambiguous' end
    return nil, 'none'
end

local function filterCanChat(list)
    local out = {}
    for _, src in ipairs(list) do
        if I.canChat(src) then out[#out + 1] = src end
    end
    return out
end

-- Players within the channel radius; falls back per position.unknownFallback.
local function proximity(ctx, radius)
    local near = Sp.nearPlayer(ctx.src, radius)
    if not near then
        ctx.positionUnknown = true
        if RPChat.Config.position.unknownFallback == 'global' then return K.everyone() end
        return { ctx.src }
    end
    local list = {}
    for _, r in ipairs(near) do list[#list + 1] = r.src end
    return filterCanChat(list)
end
K.proximity = proximity

Reg.addKind('proximity', {
    recipients = function(ctx) return proximity(ctx, ctx.channel.radius) end,
})

Reg.addKind('global', {
    recipients = function() return K.everyone() end,
})

Reg.addKind('direct', {
    prepare = function(ctx)
        local who, rest = U.firstWord(ctx.text)
        if not who or rest == '' then
            return false, ('Usage: /%s <id or name> <message>'):format(ctx.channel.commands[1] or ctx.channel.id)
        end
        local target, why = K.findPlayer(who)
        if not target then
            return false, why == 'ambiguous' and ('More than one player matches "%s"; use their id.'):format(who)
                or ('No player matches "%s".'):format(who)
        end
        if target == ctx.src then return false, 'You cannot message yourself.' end
        if Players.ignores(target, ctx.src) and not ctx.bypass then
            return false, 'That player is not accepting your messages.'
        end
        ctx.text = rest
        ctx.target = target
        ctx.vars.target = I.displayName(target, ctx.channel.nameStyle)
        return true
    end,
    recipients = function(ctx) return { ctx.src, ctx.target } end,
})

-- Radio -----------------------------------------------------------------------------

function K.radioAllowed(src, freq)
    local R = RPChat.Config.radio
    for _, range in ipairs(R.restricted or {}) do
        if freq >= range.from and freq <= range.to then
            for _, d in ipairs(range.departments or {}) do
                if I.isInDepartment(src, d) then return true end
            end
            return false
        end
    end
    return true
end

function K.formatFrequency(f)
    return ('%.1f'):format(f)
end

Reg.addKind('radio', {
    prepare = function(ctx)
        local st = Players.get(ctx.src)
        if not st or not st.frequency then return false, 'Tune your radio first: /radio <frequency>.' end
        local R = RPChat.Config.radio
        if R.requireItem and not ctx.bypass and not I.hasItem(ctx.src, R.requireItem) then
            return false, 'You need a radio to do that.'
        end
        if not K.radioAllowed(ctx.src, st.frequency) and not ctx.bypass then
            st.frequency = nil
            return false, 'You are no longer allowed on that frequency.'
        end
        ctx.frequency = st.frequency
        ctx.vars.freq = K.formatFrequency(st.frequency)
        return true
    end,
    recipients = function(ctx)
        local list = {}
        local onFreq = {}
        for src, st in pairs(Players.all()) do
            if st.frequency == ctx.frequency and I.canChat(src) then
                list[#list + 1] = src
                onFreq[src] = true
            end
        end
        table.sort(list)
        -- Bystanders hear the speaker's half of the conversation.
        local R = RPChat.Config.radio
        if (R.overhearRadius or 0) > 0 then
            local near = Sp.nearPlayer(ctx.src, R.overhearRadius) or {}
            local overhear = {}
            for _, r in ipairs(near) do
                if not onFreq[r.src] and I.canChat(r.src) then overhear[#overhear + 1] = r.src end
            end
            if #overhear > 0 then
                ctx.extras[#ctx.extras + 1] = { recipients = overhear, format = R.overhearFormat, style = 'speech', channel = 'local' }
            end
        end
        return list
    end,
})

-- Departments ---------------------------------------------------------------------

Reg.addKind('department', {
    prepare = function(ctx)
        local list, set = I.departments(ctx.src)
        if #list == 0 then return false, 'You are not in a department.' end
        local dept = list[1]
        -- Members of several departments pick one with the first word: /dep ems Need backup.
        local first, rest = U.firstWord(ctx.text)
        if first and set[first:lower()] and rest ~= '' then
            dept = first:lower()
            ctx.text = rest
        end
        local def = RPChat.Config.departments[dept]
        ctx.department = dept
        ctx.vars.dept = def and def.label or dept
        return true
    end,
    recipients = function(ctx)
        local wanted = { [ctx.department] = true }
        local def = RPChat.Config.departments[ctx.department]
        for _, other in ipairs(def and def.hears or {}) do wanted[other] = true end
        local out = {}
        for _, src in ipairs(K.everyone()) do
            local _, set = I.departments(src)
            for d in pairs(wanted) do
                if set[d] then out[#out + 1] = src break end
            end
        end
        return out
    end,
})

-- Scenes ------------------------------------------------------------------------

Reg.addKind('scene', {
    recipients = function(ctx) return proximity(ctx, ctx.channel.radius) end,
    after = function(ctx, msg)
        if not ctx.positionUnknown then RPChat.Presence.addScene(ctx, msg) end
    end,
})
