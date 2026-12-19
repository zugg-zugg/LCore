-- Timed actions: a progress bar, cancelled by moving, by /cancel or Backspace / Esc, or when the
-- player can no longer act. Based on Dashing's dashing_utils (server/actions.lua).
--
--   LCore.Actions.start(src, {
--       name = 'lockpick',        -- for hooks and allowWhileBusy (defaults to act)
--       label = 'Picking the lock',
--       duration = 8000,          -- ms
--       act = 'lockpick',         -- LCore.canAct is checked at start and while it runs
--       cancelOnMove = true,      -- true (config tolerance), a distance in metres, or false
--       canCancel = true,         -- /cancel, Backspace and Esc
--   }, function(done, reason) end)  -- reason: cancelled | moved | interrupted | left | stopped
--   -> true, id   or   false, reason (busy | player | duration | the canAct message)
--
--   LCore.Actions.cancel(src, reason), .get(src), .isBusy(src), .count()
--
-- While an action runs, LCore.canAct answers the config busy message for any other action
-- not in actions.allowWhileBusy. Hooks: player:actionStarted (src, name, duration),
-- player:actionEnded (src, name, done, reason).

LCore.Actions = {}
local A = LCore.Actions

local running = {}
local nextId = 0

local function cfg()
    return LCore.Config.Server.actions
end

local function finish(src, done, reason)
    local a = running[src]
    if not a then return false end
    running[src] = nil
    if LCore.Platform.exists(src) then TriggerClientEvent('lcore-ui:action:stop', src, a.id, done, reason) end
    if a.cb then
        local ok, e = pcall(a.cb, done, reason)
        if not ok then
            LCore.Log.error('actions', '%s callback failed: %s', a.name, tostring(e))
            if LCore.reportError then LCore.reportError('action ' .. a.name, e, a.owner) end
        end
    end
    LCore.Hooks.emit('player:actionEnded', src, a.name, done, reason)
    return true
end

function A.start(src, opts, cb)
    src = tonumber(src)
    if not src or not LCore.Platform.exists(src) then return false, 'player' end
    opts = type(opts) == 'table' and opts or {}
    if running[src] then return false, 'busy' end
    local duration = math.floor(tonumber(opts.duration) or 0)
    if duration < 1 then return false, 'duration' end
    nextId = nextId + 1
    local id = nextId
    if opts.act then
        local can, why = LCore.canAct(src, opts.act, { timedAction = id })
        if not can then return false, why or 'cantact' end
    end
    local move = opts.cancelOnMove
    local now = LCore.Platform.timer()
    local a = {
        id = id,
        name = tostring(opts.name or opts.act or 'action'),
        label = tostring(opts.label or 'Working'):sub(1, 60),
        act = opts.act,
        ends = now + duration,
        cb = cb,
        owner = GetInvokingResource and GetInvokingResource() or nil,
        moveLimit = move ~= false and (tonumber(move) or cfg().moveTolerance) or nil,
        canCancel = opts.canCancel ~= false,
    }
    if a.moveLimit then a.from = LCore.Players.coords(src) end
    running[src] = a
    TriggerClientEvent('lcore-ui:action:start', src, id, a.label, duration, a.canCancel)
    LCore.Hooks.emit('player:actionStarted', src, a.name, duration)
    return true, id
end

function A.cancel(src, reason)
    return finish(tonumber(src), false, reason or 'cancelled')
end

function A.get(src)
    local a = running[tonumber(src)]
    if not a then return nil end
    return { id = a.id, name = a.name, label = a.label, remaining = math.max(0, a.ends - LCore.Platform.timer()) }
end

function A.isBusy(src)
    return running[tonumber(src)] ~= nil
end

function A.count()
    return LCore.Util.count(running)
end

local function moved(src, a)
    if not a.from then return false end
    local now = LCore.Players.coords(src)
    if not now then return false end
    local dx, dy, dz = now.x - a.from.x, now.y - a.from.y, now.z - a.from.z
    return dx * dx + dy * dy + dz * dz > a.moveLimit * a.moveLimit
end

-- One pass over the running actions; the module's thread calls it every checkMs.
function A.tick()
    local now = LCore.Platform.timer()
    for src, a in pairs(running) do
        if not LCore.Platform.exists(src) then
            finish(src, false, 'left')
        elseif a.act and not LCore.canAct(src, a.act, { timedAction = a.id }) then
            finish(src, false, 'interrupted')
        elseif a.moveLimit and moved(src, a) then
            finish(src, false, 'moved')
        elseif now >= a.ends then
            finish(src, true)
        end
    end
end

-- Drops callbacks owned by a resource that stopped (their function references are dead).
function A.removeOwner(owner)
    for src, a in pairs(running) do
        if a.owner == owner then
            a.cb = nil
            finish(src, false, 'stopped')
        end
    end
end

local active = false

LCore.Modules.register({
    name = 'actions',
    required = true,
    onStart = function()
        active = true
        LCore.Hooks.on('player:canAct', function(allowed, src, action, info)
            if allowed ~= true or not src then return nil end
            local a = running[src]
            if not a then return nil end
            if type(info) == 'table' and info.timedAction == a.id then return nil end
            if cfg().allowWhileBusy[action] then return nil end
            return cfg().busyMessage
        end, 1)

        if cfg().cancelCommand then
            LCore.Commands.register(cfg().cancelCommand, { console = false, throttle = 500, help = 'Stop what you are doing' }, function(src)
                local a = running[src]
                if not a then return end
                if not a.canCancel then return LCore.Notify.tip(src, "You can't stop that.", 'error') end
                finish(src, false, 'cancelled')
            end)
        end

        CreateThread(function()
            while active do
                Wait(cfg().checkMs)
                A.tick()
            end
        end)
    end,
    onStop = function()
        active = false
        for src in pairs(running) do finish(src, false, 'stopped') end
    end,
})

RegisterNetEvent('lcore-core:action:cancel', function(id)
    local src = tonumber(source)
    local a = src and running[src]
    if a and a.canCancel and (id == nil or id == a.id) then finish(src, false, 'cancelled') end
end)

AddEventHandler('playerDropped', function()
    finish(tonumber(source), false, 'left')
end)
