-- Chat mode: the inventory as chat lines, for players who pick /invmode chat. Based on
-- Dashing's dashing_inventory (server/chat.lua), used with his permission.

local I = LCore.Inventory
local U = LCore.Util

local Chat = {}
I.Chat = Chat

local function cfg() return LCore.Config.Inventory end

local function wrap(text, width)
    local lines, line = {}, ''
    for word in tostring(text):gmatch('%S+') do
        if #line == 0 then
            line = word
        elseif #line + 1 + #word <= width then
            line = line .. ' ' .. word
        else
            lines[#lines + 1] = line
            line = word
        end
        while #line > width do
            lines[#lines + 1] = line:sub(1, width)
            line = line:sub(width + 1)
        end
    end
    if #line > 0 then lines[#lines + 1] = line end
    return lines
end

function Chat.send(src, text, color)
    for _, l in ipairs(wrap(text, 145)) do
        TriggerClientEvent('chat:addMessage', src, { color = color or cfg().chat.text, args = { l } })
    end
end

function Chat.tip(src, text, kind) LCore.Notify.tip(src, text, kind or 'info') end
function Chat.error(src, text) LCore.Notify.tip(src, text, 'error') end

function Chat.kg(g)
    return U.formatNumber and U.formatNumber(g / 1000, 1) or ('%.1f'):format(g / 1000)
end

function Chat.money(n) return U.formatMoney(n) end

-- "Bread x3", "Cash $120", "Pistol (serial K4D2QX) (12 rounds)".
function Chat.moved(res)
    local d = I.def(res.name)
    if res.name == cfg().cashItem then return Chat.money(res.amount) end
    if d.stack > 1 then return ('%s x%d'):format(d.label, res.amount) end
    return d.label
end

function Chat.label(it)
    local d = I.def(it.name)
    if it.name == cfg().cashItem then return d.label .. ' ' .. Chat.money(it.amount) end
    local s = d.label
    if d.stack > 1 then s = s .. ' x' .. it.amount end
    if it.metadata and it.metadata.serial then s = s .. ' (serial ' .. it.metadata.serial .. ')' end
    local w = I.Weapons.detail(it)
    if w then s = s .. ' (' .. w:lower() .. ')' end
    if d.container then
        local c = I.find('item', it.id)
        s = s .. (' (%d/%d)'):format(c and I.used(c.id) or 0, d.container.slots)
    end
    return s
end

function Chat.container(src, cid, title)
    local c = I.container(cid)
    if not c then return end
    local slots, maxW = I.capacity(c)
    local list = I.items(cid)
    local head = ('%s · %d/%d slots'):format(title, #list, slots)
    if maxW and maxW > 0 then head = head .. (' · %s/%s kg'):format(Chat.kg(I.weight(cid)), Chat.kg(maxW)) end
    Chat.send(src, head, cfg().chat.head)
    if #list == 0 then return Chat.send(src, 'Empty.') end
    for _, it in ipairs(list) do Chat.send(src, ('[%d] %s'):format(it.slot, Chat.label(it))) end
end
