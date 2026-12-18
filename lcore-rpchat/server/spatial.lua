-- Positions and proximity queries.
--
-- Position.of(src) prefers the server's own record (GetEntityCoords). When the server has
-- none, a client-reported position is used, with sanity checks (finite, in bounds, no
-- impossible speed). Reports only gate who hears chat, never anything of value.
--
-- Spatial is a uniform grid rebuilt on a timer (position.gridRefreshMs), not per frame.
-- A proximity query reads only the cells around the sender, then checks exact distance
-- against fresh positions, so a full server costs O(players nearby) per message.

RPChat.Position = {}
RPChat.Spatial = {}
local Pos, Sp = RPChat.Position, RPChat.Spatial
local E, U = RPChat.Engine, RPChat.Util

local function pcfg() return RPChat.Config.position end

local REPORT_FRESH_MS = 15000
local WORLD_LIMIT = 100000.0

function Pos.of(src)
    local c = E.coords(src)
    if c then return c end
    if not pcfg().clientReports then return nil end
    local s = RPChat.Players.peek(src)
    local r = s and s.reportedPos
    if r and E.timeMs() - r.at <= REPORT_FRESH_MS then
        return { x = r.x, y = r.y, z = r.z }
    end
    return nil
end

-- Does the server need this client to report its position?
function Pos.needsReports(src)
    return pcfg().clientReports and E.coords(src) == nil
end

-- Accepts or rejects a client position report. Returns true when stored.
function Pos.report(src, x, y, z)
    if not (U.isFinite(x) and U.isFinite(y) and U.isFinite(z)) then return false end
    if math.abs(x) > WORLD_LIMIT or math.abs(y) > WORLD_LIMIT or math.abs(z) > WORLD_LIMIT then return false end
    local s = RPChat.Players.get(src)
    if not s then return false end
    local now = E.timeMs()
    local prev = s.reportedPos
    if prev then
        local dt = (now - prev.at) / 1000
        -- After a gap of 10 s any jump is accepted (teleports, respawns).
        if dt < 10 then
            local d = Sp.distance(prev, { x = x, y = y, z = z })
            if dt <= 0 or d / math.max(dt, 0.05) > pcfg().maxSpeed then return false end
        end
    end
    s.reportedPos = { x = x, y = y, z = z, at = now }
    return true
end

function Sp.distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Grid ---------------------------------------------------------------------------------

local grid = { cells = {}, builtAt = nil, size = 64.0 }

local function cellKey(cx, cy) return cx * 65536 + cy end

function Sp.rebuild()
    local size = pcfg().gridCellSize or 64.0
    local cells = {}
    for _, src in ipairs(E.players()) do
        local p = Pos.of(src)
        if p then
            local key = cellKey(math.floor(p.x / size), math.floor(p.y / size))
            local list = cells[key]
            if not list then
                list = {}
                cells[key] = list
            end
            list[#list + 1] = src
        end
    end
    grid.cells, grid.size, grid.builtAt = cells, size, E.timeMs()
end

-- Players within `radius` of `origin` (a position), in the same routing bucket as
-- `bucket` when buckets are respected. Returns a list of { src, dist }.
function Sp.near(origin, radius, bucket)
    local now = E.timeMs()
    local refresh = pcfg().gridRefreshMs or 1000
    if not grid.builtAt or now - grid.builtAt > refresh * 3 then Sp.rebuild() end
    -- People move between rebuilds; widen the cell search by how far they could go.
    local slack = math.min(30.0, (pcfg().maxSpeed or 120) * (now - grid.builtAt) / 1000)
    local reach = radius + slack
    local size = grid.size
    local x0, x1 = math.floor((origin.x - reach) / size), math.floor((origin.x + reach) / size)
    local y0, y1 = math.floor((origin.y - reach) / size), math.floor((origin.y + reach) / size)
    local respect = pcfg().respectRoutingBuckets
    local out = {}
    for cx = x0, x1 do
        for cy = y0, y1 do
            for _, src in ipairs(grid.cells[cellKey(cx, cy)] or {}) do
                local p = Pos.of(src)
                if p then
                    local d = Sp.distance(origin, p)
                    if d <= radius and (not respect or bucket == nil or E.bucket(src) == bucket) then
                        out[#out + 1] = { src = src, dist = d }
                    end
                end
            end
        end
    end
    return out
end

-- Players within radius of a player (including themselves). nil if src's position is unknown.
function Sp.nearPlayer(src, radius)
    local origin = Pos.of(src)
    if not origin then return nil end
    local list = Sp.near(origin, radius, E.bucket(src))
    local hasSelf = false
    for _, r in ipairs(list) do
        if r.src == src then hasSelf = true break end
    end
    if not hasSelf then table.insert(list, 1, { src = src, dist = 0 }) end
    return list, origin
end

function Sp.invalidate()
    grid.builtAt = nil
end
