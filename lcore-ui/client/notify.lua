-- Notifications on the HUD page. Based on Dashing's dashing_utils (client/notify.lua), used
-- with his permission. The server sends them with LCore.Notify (lcore-core); client scripts
-- call the exports directly:
--   exports['lcore-ui']:notify(text, title?, ms?)        feed card
--   exports['lcore-ui']:tip(text, kind?, ms?)            kind: info add remove money pay error
--   exports['lcore-ui']:objective(text, ms?) / clearObjective()
--   exports['lcore-ui']:bigMessage(title, subtitle?, ms?) / banner(title, subtitle?, ms?)

local cfg = LCoreUI.Config.notify

local function str(v, max)
    if v == nil then return nil end
    v = tostring(v)
    if v == '' then return nil end
    return v:sub(1, max)
end

local function ms(v, default)
    v = tonumber(v)
    if v == nil then return default end
    return math.max(0, math.floor(v))
end

local function send(kind, data)
    SendNUIMessage({ action = 'notify', kind = kind, data = data })
end

local function notify(text, title, duration)
    if type(text) == 'table' then text, title, duration = text.text, text.title, text.duration end
    text = str(text, 400)
    if not text then return end
    send('feed', { text = text, title = str(title, 60), duration = ms(duration, cfg.feed.duration) })
end

local tipKinds = { info = true, add = true, remove = true, money = true, pay = true, error = true }

local function tip(text, kind, duration)
    if type(text) == 'table' then text, kind, duration = text.text, text.kind, text.duration end
    text = str(text, 80)
    if not text then return end
    send('tip', { text = text, kind = tipKinds[kind] and kind or 'info', duration = ms(duration, cfg.tip.duration) })
end

local function objective(text, duration)
    if type(text) == 'table' then text, duration = text.text, text.duration end
    send('objective', { text = str(text, 200), duration = ms(duration, 0) })
end

local function clearObjective()
    send('objective', { text = nil })
end

local function bigMessage(title, subtitle, duration)
    if type(title) == 'table' then title, subtitle, duration = title.title, title.subtitle, title.duration end
    title = str(title, 32)
    if not title then return end
    send('big', { title = title, subtitle = str(subtitle, 120), duration = ms(duration, cfg.big.duration) })
end

local function banner(title, subtitle, duration)
    if type(title) == 'table' then title, subtitle, duration = title.title, title.subtitle, title.duration end
    title = str(title, 48)
    if not title then return end
    send('banner', { title = title, subtitle = str(subtitle, 120), duration = ms(duration, cfg.banner.duration) })
end

LCoreUI.tip = tip
exports('notify', notify)
exports('tip', tip)
exports('objective', objective)
exports('clearObjective', clearObjective)
exports('bigMessage', bigMessage)
exports('banner', banner)

local dispatch = {
    feed = notify,
    tip = tip,
    objective = objective,
    clearObjective = clearObjective,
    big = bigMessage,
    banner = banner,
}

RegisterNetEvent('lcore-ui:notify', function(kind, ...)
    local fn = dispatch[kind]
    if fn then fn(...) end
end)

SendNUIMessage({
    action = 'notifyConfig',
    feed = { left = cfg.feed.left, top = cfg.feed.top, max = cfg.feed.max },
    tip = { right = cfg.tip.right, bottom = cfg.tip.bottom, max = cfg.tip.max },
    objective = { bottom = cfg.objective.bottom },
    banner = { top = cfg.banner.top },
    progress = { bottom = cfg.progress.bottom },
})
