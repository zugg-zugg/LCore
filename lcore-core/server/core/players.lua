-- Player positions, ranges and script teleports. Based on Dashing's dashing_utils
-- (server/players.lua, server/movement.lua), on top of the position LCore already keeps
-- (LCore.Characters.positionOf: the server's view, else the client's last report).
--
--   Players.coords(src)                    {x, y, z, heading} or nil
--   Players.distance(a, b)                 a, b: server ids or {x, y, z}
--   Players.inRange(a, b, radius)          false across routing buckets; returns ok, distance
--   Players.near(origin, radius, opts)     { {id, distance}, ... } closest first
--                                          opts: includeSelf, bucket (when origin is a point)
--   Players.allowTeleport(src, ms)         call before any script teleport (VI:MP 0.3.5+)
--
-- VI:MP reports fast movement with 'playerMoveSuspicious'; it is logged as
-- 'player:moveSuspicious' (once a minute per player) and emitted as the same hook.

LCore.Players = {}
local Players = LCore.Players

local function bucketOf(src)
    local ok, b = pcall(GetPlayerRoutingBucket, src)
    return ok and b or 0
end

function Players.coords(src)
    src = tonumber(src)
    if not src or not LCore.Characters then return nil end
    return LCore.Characters.positionOf(src)
end

local function point(v)
    if type(v) == 'number' then return Players.coords(v) end
    if type(v) == 'table' and type(v.x) == 'number' then return v end
    return nil
end

function Players.distance(a, b)
    local pa, pb = point(a), point(b)
    if not pa or not pb then return nil end
    local dx, dy, dz = pa.x - pb.x, pa.y - pb.y, (pa.z or 0) - (pb.z or 0)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function Players.inRange(a, b, radius)
    if type(a) == 'number' and type(b) == 'number' and bucketOf(a) ~= bucketOf(b) then return false, nil end
    local d = Players.distance(a, b)
    if not d then return false, nil end
    return d <= radius, d
end

function Players.near(origin, radius, opts)
    opts = opts or {}
    local center, bucket, self
    if type(origin) == 'number' then
        self = origin
        center = Players.coords(origin)
        bucket = bucketOf(origin)
    else
        center = point(origin)
        bucket = opts.bucket
    end
    if not center then return {} end
    local out = {}
    for _, s in ipairs(LCore.Sessions.playing()) do
        local src = s.src
        if (src ~= self or opts.includeSelf) and (bucket == nil or bucketOf(src) == bucket) then
            local d = Players.distance(src, center)
            if d and d <= radius then out[#out + 1] = { id = src, distance = d } end
        end
    end
    table.sort(out, function(x, y) return x.distance < y.distance end)
    return out
end

function Players.allowTeleport(src, ms)
    src = tonumber(src)
    if not src or type(VimpAllowTeleport) ~= 'function' then return false end
    local grace = LCore.Config.Server.movement.teleportGraceMs
    local ok, res = pcall(VimpAllowTeleport, src, math.max(1, math.min(60000, math.floor(tonumber(ms) or grace))))
    return ok and res == true
end

local lastMoveLog = {}

AddEventHandler('playerMoveSuspicious', function(player, speed, from, to)
    local src = tonumber(player)
    if not src then return end
    local every = LCore.Config.Server.movement.logSeconds
    local now = LCore.Platform.now()
    if every and (not lastMoveLog[src] or now - lastMoveLog[src] >= every) and LCore.Logs then
        lastMoveLog[src] = now
        local function v(p) return p and { x = math.floor(p.x), y = math.floor(p.y), z = math.floor(p.z) } or nil end
        LCore.Logs.add('player:moveSuspicious', src, { speed = math.floor((tonumber(speed) or 0) + 0.5), from = v(from), to = v(to) })
    end
    LCore.Hooks.emit('player:moveSuspicious', src, tonumber(speed), from, to)
end)

AddEventHandler('playerDropped', function()
    lastMoveLog[tonumber(source) or -1] = nil
end)
