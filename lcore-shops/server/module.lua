-- Shops: buy/sell against config.lua. Prices come only from config; the client sends
-- a shop id, item and count, and the server computes the total. Payment and item transfer
-- happen in one transaction across lcore-economy and lcore-inventory, so a failure leaves
-- neither money nor items changed. Item labels come from lcore-inventory's config.

local DB, U, V = LCore.DB, LCore.Util, LCore.Validate
local ok, err = LCore.ok, LCore.err

local S = {}
LCore.Shops = S
LCore.Economy = LCore.use('lcore-economy')
LCore.Inventory = LCore.use('lcore-inventory')

local function cfg() return LCore.Config.Shops end

function S.get(shopId)
    if type(shopId) ~= 'string' then return nil end
    return cfg().list[shopId]
end

function S.catalog(shopId)
    local shop = S.get(shopId)
    if not shop then return {} end
    local list = {}
    for item, price in pairs(shop.items) do
        local def = LCore.Config.Items[item]
        if def then
            list[#list + 1] = {
                item = item, label = def.label, description = def.description or '',
                buy = price.buy, sell = price.sell,
            }
        end
    end
    table.sort(list, function(a, b) return a.label < b.label end)
    return list
end

-- Nearest shop within its radius, or nil.
function S.nearest(src)
    local best, bestDist
    for id, shop in pairs(cfg().list) do
        if shop.coords then
            local d = LCore.Characters.distanceTo(src, shop.coords)
            if d and d <= (shop.radius or 10.0) and (not bestDist or d < bestDist) then
                best, bestDist = id, d
            end
        end
    end
    return best
end

function S.checkAccess(src, shopId)
    local shop = S.get(shopId)
    if not shop then return err('unknown_shop', 'That shop does not exist.') end
    if not cfg().requireProximity or not shop.coords then return ok(shop) end
    local d = LCore.Characters.distanceTo(src, shop.coords)
    if not d then return err('position_unknown', 'Your position is not known yet. Try again in a moment.') end
    if d > (shop.radius or 10.0) then return err('not_near_shop', 'You need to be at ' .. shop.label .. '.') end
    return ok(shop)
end

function S.buy(characterId, shopId, item, count)
    local shop = S.get(shopId)
    if not shop then return err('unknown_shop', 'That shop does not exist.') end
    local price = type(item) == 'string' and shop.items[item] or nil
    if not price or not price.buy then return err('not_sold_here', 'That item is not sold here.') end
    local n = V.count(count, 100)
    if not n.ok then return n end
    local total = price.buy * n.data
    return DB.atomic(function()
        DB.must(LCore.Economy.removeMoney(characterId, shop.payWith or 'cash', total, 'shop:' .. shopId .. ':buy:' .. item))
        DB.must(LCore.Inventory.addItem(characterId, item, n.data, 'shop:' .. shopId .. ':buy'))
        DB.afterCommit(function()
            LCore.Logs.add('shop:buy', nil, { character = characterId, shop = shopId, item = item, count = n.data, amount = total })
        end)
        return ok({ item = item, count = n.data, total = total,
            message = ('Bought %d x %s for %s.'):format(n.data, LCore.Config.Items[item].label, U.formatMoney(total)) })
    end)
end

function S.sell(characterId, shopId, item, count)
    local shop = S.get(shopId)
    if not shop then return err('unknown_shop', 'That shop does not exist.') end
    local price = type(item) == 'string' and shop.items[item] or nil
    if not price or not price.sell then return err('not_bought_here', 'This shop does not buy that item.') end
    local n = V.count(count, 100)
    if not n.ok then return n end
    local total = price.sell * n.data
    return DB.atomic(function()
        DB.must(LCore.Inventory.removeItem(characterId, item, n.data, 'shop:' .. shopId .. ':sell'))
        DB.must(LCore.Economy.addMoney(characterId, shop.payWith or 'cash', total, 'shop:' .. shopId .. ':sell:' .. item))
        DB.afterCommit(function()
            LCore.Logs.add('shop:sell', nil, { character = characterId, shop = shopId, item = item, count = n.data, amount = total })
        end)
        return ok({ item = item, count = n.data, total = total,
            message = ('Sold %d x %s for %s.'):format(n.data, LCore.Config.Items[item].label, U.formatMoney(total)) })
    end)
end

local function shopView(session, shopId)
    local shop = S.get(shopId)
    local balance = LCore.Economy.getBalance(session.character.id)
    local owned = {}
    for _, entry in ipairs(S.catalog(shopId)) do
        owned[entry.item] = LCore.Inventory.count(session.character.id, entry.item)
    end
    return {
        id = shopId, label = shop.label, payWith = shop.payWith or 'cash',
        items = S.catalog(shopId), owned = owned,
        balance = balance.ok and balance.data or { cash = 0, bank = 0 },
    }
end

-- Open a shop for a player: by id, or the nearest one when shopId is nil.
function S.open(src, session, shopId)
    shopId = shopId or S.nearest(src)
    if not shopId then
        local anywhere = {}
        for id, shop in pairs(cfg().list) do
            if not shop.coords or not cfg().requireProximity then anywhere[#anywhere + 1] = id end
        end
        table.sort(anywhere)
        if #anywhere > 0 then
            return err('choose_shop', 'Use /shop <name>. Available: ' .. table.concat(anywhere, ', '))
        end
        return err('not_near_shop', 'There is no shop nearby.')
    end
    local access = S.checkAccess(src, shopId)
    if not access.ok then return access end
    return ok(shopView(session, shopId))
end

LCore.Modules.register({
    name = 'shops',
    dependsOn = { 'economy', 'inventory' },
    onStart = function()
        LCore.RPC.register('shops:open', {
            stage = 'playing', schema = { shopId = { type = 'string', max = 32, optional = true } },
        }, function(src, session, p)
            return S.open(src, session, p.shopId)
        end)

        -- Typed chat commands run on the server (VI:MP sends /lines there), which then
        -- tells the client to open the panel.
        LCore.Commands.player('shop', { usage = '[name]', help = 'Open a shop (the nearest one, or by name)' },
            function(src, session, args)
                local res = S.open(src, session, args[1] and args[1]:lower() or nil)
                if not res.ok then return res end
                LCore.RPC.push(src, 'ui:panel', { panel = 'shop', data = res.data })
            end)

        local tradeSchema = {
            shopId = { type = 'string', max = 32 },
            item = { type = 'string', max = 32 },
            count = { type = 'integer' },
        }

        LCore.RPC.register('shops:buy', { stage = 'playing', exclusive = true, rate = { max = 8, per = 10000 }, schema = tradeSchema },
            function(src, session, p)
                local access = S.checkAccess(src, p.shopId)
                if not access.ok then return access end
                local res = S.buy(session.character.id, p.shopId, p.item, p.count)
                if not res.ok then return res end
                res.data.shop = shopView(session, p.shopId)
                return res
            end)

        LCore.RPC.register('shops:sell', { stage = 'playing', exclusive = true, rate = { max = 8, per = 10000 }, schema = tradeSchema },
            function(src, session, p)
                local access = S.checkAccess(src, p.shopId)
                if not access.ok then return access end
                local res = S.sell(session.character.id, p.shopId, p.item, p.count)
                if not res.ok then return res end
                res.data.shop = shopView(session, p.shopId)
                return res
            end)
    end,
})
