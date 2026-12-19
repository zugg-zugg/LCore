-- On-screen notifications, drawn by lcore-ui's HUD page. Based on Dashing's dashing_utils
-- (server/notify.lua). Any lcore-* resource can include this file; it only sends events.
--
--   Notify.feed(src, text, title?, durationMs?)       message card on the left
--   Notify.tip(src, text, kind?, durationMs?)         small line bottom right;
--                                                     kind: info | add | remove | money | pay | error
--   Notify.objective(src, text, durationMs?)          line above the bottom; 0 = until cleared
--   Notify.clearObjective(src)
--   Notify.big(src, title, subtitle?, durationMs?)    big centred title (queued)
--   Notify.banner(src, title, subtitle?, durationMs?) place name banner at the top (queued)
--
-- Objective text takes ~p~ (pink), ~b~ (blue), ~s~ (back to plain) and ~n~ (new line).
-- src -1 sends to everyone.

LCore.Notify = {}
local N = LCore.Notify

local EVENT = 'lcore-ui:notify'

local function send(src, kind, ...)
    src = tonumber(src)
    if not src or src == 0 then
        if LCore.Log then LCore.Log.info('notify', '%s: %s', kind, tostring((...))) end
        return
    end
    TriggerClientEvent(EVENT, src, kind, ...)
end

function N.feed(src, text, title, duration) send(src, 'feed', text, title, duration) end
function N.tip(src, text, kind, duration) send(src, 'tip', text, kind, duration) end
function N.objective(src, text, duration) send(src, 'objective', text, duration) end
function N.clearObjective(src) send(src, 'clearObjective') end
function N.big(src, title, subtitle, duration) send(src, 'big', title, subtitle, duration) end
function N.banner(src, title, subtitle, duration) send(src, 'banner', title, subtitle, duration) end
