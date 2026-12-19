-- Things on the ground: a pile is a 'drop' container at a spot (and routing bucket) that
-- expires after a while. Based on Dashing's dashing_inventory (server/drops.lua), used with
-- his permission. Players see piles as interaction points (client/drops.lua).

local I = LCore.Inventory
local DB, U = LCore.DB, LCore.Util

local D = {}
I.Drops = D

local counter = 0

local function cfg() return LCore.Config.Inventory.drops end

local function bucket(src)
    if type(GetPlayerRoutingBucket) ~= 'function' then return 0 end
    local good, b = pcall(GetPlayerRoutingBucket, src)
    return good and U.toInteger(b) or 0
end

local function live(b)
    local out = {}
    for _, r in ipairs(DB.select("SELECT * FROM lcore_inventory_containers WHERE owner_type = 'drop' AND bucket = ? AND expires_at > ?",
        { b, U.now() })) do
        out[#out + 1] = I.containerRow(r)
    end
    return out
end

function D.inReach(src, c)
    if c.bucket ~= bucket(src) then return false end
    return (LCore.Players.inRange(src, { x = c.x, y = c.y, z = c.z }, cfg().radius))
end

function D.nearest(src)
    local best, bestD
    for _, c in ipairs(live(bucket(src))) do
        local near, d = LCore.Players.inRange(src, { x = c.x, y = c.y, z = c.z }, cfg().radius)
        if near and (not bestD or d < bestD) then best, bestD = c, d end
    end
    return best
end

function D.create(src)
    local p = LCore.Players.coords(src)
    if not p then I.fail('nowhere') end
    counter = counter + 1
    local id = ('%d-%d-%d'):format(U.now(), counter, math.random(1000, 9999))
    return I.ensure('drop', id, { x = p.x, y = p.y, z = p.z, bucket = bucket(src), expires = U.now() + cfg().expiryMinutes * 60 })
end

function D.touchExpiry(cid)
    DB.exec('UPDATE lcore_inventory_containers SET expires_at = ? WHERE id = ?', { U.now() + cfg().expiryMinutes * 60, cid })
end

function D.cleanIfEmpty(cid)
    local c = I.container(cid)
    if c and c.owner_type == 'drop' and I.used(cid) == 0 then
        DB.exec('DELETE FROM lcore_inventory_containers WHERE id = ?', { cid })
    end
end

-- Drops (part of) a slot on the nearest pile, or a new one. Inside I.atomic.
function D.put(src, fromCid, slot, amount)
    if not I.atSlot(fromCid, slot) then I.fail('empty') end
    local drop = D.nearest(src) or D.create(src)
    local good, res = pcall(I.move, src, fromCid, slot, drop.id, nil, amount, 'drop')
    if not good and DB.parseAbort(res) and DB.parseAbort(res).code == 'full' then
        drop = D.create(src)
        res = I.move(src, fromCid, slot, drop.id, nil, amount, 'drop')
    elseif not good then
        error(res, 0)
    end
    D.touchExpiry(drop.id)
    DB.afterCommit(function() D.sync() end)
    return res
end

function D.list(b)
    local list = {}
    for _, c in ipairs(live(b)) do
        local props = {}
        for _, it in ipairs(I.items(c.id)) do props[#props + 1] = I.def(it.name).prop or cfg().prop end
        if #props > 0 then list[#list + 1] = { id = c.id, x = c.x, y = c.y, z = c.z, count = #props, props = props } end
    end
    return list
end

-- Sends the piles to one player, or to everyone playing.
function D.sync(target)
    if target then return LCore.RPC.push(target, 'inventory:drops', { list = D.list(bucket(target)) }) end
    local lists = {}
    for _, s in ipairs(LCore.Sessions.playing()) do
        local b = bucket(s.src)
        lists[b] = lists[b] or D.list(b)
        LCore.RPC.push(s.src, 'inventory:drops', { list = lists[b] })
    end
end

function D.purge()
    local rows = DB.select("SELECT id FROM lcore_inventory_containers WHERE owner_type = 'drop' AND expires_at <= ?", { U.now() })
    if #rows == 0 then return end
    for _, c in ipairs(rows) do
        local cid = U.toInteger(c.id)
        I.atomic(function()
            local gone = {}
            for _, it in ipairs(I.items(cid)) do gone[#gone + 1] = { item = it.name, amount = it.amount } end
            I.purgeContainer(cid)
            if #gone > 0 then LCore.Logs.add('inventory:expire', nil, { container = cid, items = gone }) end
        end)
    end
    D.sync()
end

function D.count()
    return U.toInteger(DB.value("SELECT COUNT(*) AS n FROM lcore_inventory_containers WHERE owner_type = 'drop'", nil, 'n')) or 0
end
