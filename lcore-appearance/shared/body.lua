-- Body shape from sliders, height and weight (from Dashing's dashing_characters, used with his
-- permission). Shared: the server sends the result to everyone, the creator previews it.

LCore.Body = {}
local Body = LCore.Body

local function cfg() return LCore.Config.Appearance.body end
local function charCfg() return LCore.Config.Core.characters end

local known = nil
local function knownControls()
    if not known then
        known = {}
        for _, g in ipairs(cfg().groups) do
            for _, c in ipairs(g.controls) do known[c[1]] = true end
        end
    end
    return known
end

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function round(v) return math.floor(v * 100 + 0.5) / 100 end

function Body.enabled() return cfg().enabled == true end

function Body.clean(shape)
    local out = {}
    if type(shape) ~= 'table' then return out end
    local c = cfg()
    for name, v in pairs(shape) do
        v = tonumber(v)
        if knownControls()[name] and v and v == v then
            v = round(clamp(v, c.sliderMin, c.sliderMax))
            if v ~= 0 then out[name] = v end
        end
    end
    return out
end

local function spread(value, rule)
    if not rule or rule.enabled == false or not value then return 0 end
    local def = rule.default or ((rule.min + rule.max) / 2)
    if value >= def then
        return rule.max > def and (value - def) / (rule.max - def) or 0
    end
    return def > rule.min and -(def - value) / (def - rule.min) or 0
end

function Body.scale(height)
    if not Body.enabled() then return 1.0 end
    local t = spread(tonumber(height), charCfg().height)
    local h = cfg().height
    local s = t >= 0 and (1.0 + t * (h.maxScale - 1.0)) or (1.0 + t * (1.0 - h.minScale))
    return math.floor(s * 1000 + 0.5) / 1000
end

-- Returns shape (name -> offset) and scale for SetPedBodyShape / SetPedBodyScale.
function Body.final(shape, height, weight)
    if not Body.enabled() then return {}, 1.0 end
    local out = Body.clean(shape)
    local w = cfg().weight
    if w.enabled and weight then
        local t = spread(tonumber(weight), charCfg().weight)
        if t < 0 then t = t * 0.6 end
        for name, k in pairs(w.controls) do
            local v = round(clamp((out[name] or 0) + t * k, -0.5, 1.0))
            out[name] = v ~= 0 and v or nil
        end
    end
    return out, Body.scale(height)
end

-- What the creator page needs to draw the sliders.
function Body.view()
    local c = cfg()
    return { groups = c.groups, min = c.sliderMin, max = c.sliderMax }
end
