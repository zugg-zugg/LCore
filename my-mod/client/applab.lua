-- Appearance lab, client side (developer tool; see server/modules/applab).
-- The server's /lab command pushes 'applab:*' here; results go back with the applab:report RPC,
-- which the server only accepts from players with command.lab.

local P, RPC, Push = MyModClient.Platform, MyModClient.RPC, MyModClient.Push
local Outfit, Camera = MyModClient.Outfit, MyModClient.Camera

local busy, stopRequested = false, false
local history = {}  -- outfits before each /lab add|remove|swap, for /lab undo

local function info(text)
    P.log('lab: ' .. text)
    RPC.call('applab:report', { kind = 'info', text = text })
end

local function report(model, list, note)
    RPC.call('applab:report', { kind = 'outfit', model = model or '?', data = json.encode(list), text = note })
end

local function run(fn)
    if busy then return info('Busy with another lab task (/lab stop).') end
    busy, stopRequested = true, false
    CreateThread(function()
        local good, e = pcall(fn)
        if not good then info('Task failed: ' .. tostring(e)) end
        busy = false
    end)
end

-- Models ------------------------------------------------------------------

Push.on('applab:model', function(d)
    run(function()
        if not P.setModel(d.key) then return info('Could not become ' .. tostring(d.key) .. ' (on foot? see vimp.log).') end
        report(d.key, Outfit.read(2500), 'now wearing this')
    end)
end)

Push.on('applab:wear', function()
    run(function()
        report(Outfit.currentModel(), Outfit.read(0), 'current outfit')
    end)
end)

Push.on('applab:stop', function()
    stopRequested = true
    info(busy and 'Stopping after this model.' or 'Nothing is running.')
end)

Push.on('applab:dump', function(d)
    if type(d.keys) ~= 'table' then return end
    run(function()
        local homeModel = Outfit.currentModel()
        local homeOutfit = Outfit.hashes(Outfit.read(0))
        local done, failed = 0, 0
        for i, key in ipairs(d.keys) do
            if stopRequested then break end
            if P.setModel(key) then
                local list = Outfit.read(3000, 8)
                local now = Outfit.currentModel()
                local note = ('%d/%d'):format(i, #d.keys)
                if now ~= key then note = note .. (' - model did not change (still %s)'):format(tostring(now)) end
                if #list == 0 then note = note .. ' - nothing worn (an animal, or not a MetaPed person?)' end
                report(key, list, note)
                done = done + 1
            else
                failed = failed + 1
                info(('%d/%d %s: model change failed'):format(i, #d.keys, key))
            end
        end
        if homeModel then
            P.setModel(homeModel)
            if #homeOutfit > 0 then
                Wait(1500)
                Outfit.dress(homeOutfit)
            end
        end
        RPC.call('applab:report', { kind = 'done', text = ('Dump finished: %d recorded, %d failed%s.'):format(
            done, failed, stopRequested and ', stopped early' or '') })
    end)
end)

-- Outfit tests --------------------------------------------------------------

Push.on('applab:outfit', function(d)
    run(function()
        local hash = math.tointeger(d.hash)
        if not hash then return end
        local before = Outfit.read(0)
        if #before == 0 then return info('No outfit read yet; wait a second and try again.') end
        local next = {}
        for _, it in ipairs(before) do
            local drop = (d.op == 'remove' and it.hash == hash) or (d.op == 'swap' and (it.slot or it.category) == d.category)
            if not drop then next[#next + 1] = it.hash end
        end
        if d.op ~= 'remove' then next[#next + 1] = hash end
        history[#history + 1] = Outfit.hashes(before)
        local accepted, reason = Outfit.dress(next)
        local after = Outfit.read(3000)
        local want = d.op ~= 'remove'
        local result = Outfit.wears(after, hash) == want and 'worked' or 'did NOT take'
        report(Outfit.currentModel(), after, ('%s %08X: request %s, %s. Ask a second player whether they see it.'):format(
            d.op, hash, accepted and 'accepted' or ('refused (' .. tostring(reason) .. ')'), result))
    end)
end)

Push.on('applab:undo', function()
    run(function()
        local last = table.remove(history)
        if not last then return info('Nothing to undo.') end
        Outfit.dress(last)
        report(Outfit.currentModel(), Outfit.read(3000), 'after undo')
    end)
end)

-- Camera tests ----------------------------------------------------------------

Push.on('applab:cam', function(d)
    if d.preset == 'off' then
        Camera.off()
        return info('Camera off.')
    end
    local presets = MyMod.Config.Appearance.cameras
    if d.preset ~= 'orbit' and not presets[d.preset] then
        return info('Presets: face, upper, legs, feet, full, off, or /lab orbit.')
    end
    run(function()
        if not Camera.on(d.preset == 'orbit' and 'full' or d.preset) then
            return info('CreateCamera gave no camera (DEFAULT_SCRIPTED_CAMERA may not exist in GTA VI).')
        end
        local cam = Camera.handle()
        info(('Camera %s: handle %s, exists %s, active %s. Is the view in front of you?'):format(
            d.preset, tostring(cam), tostring(P.call('DoesCamExist', cam)), tostring(P.call('IsCamActive', cam))))
        if d.preset == 'orbit' then
            local start = GetGameTimer()
            while GetGameTimer() - start < 8000 and Camera.active() and not stopRequested do
                Camera.orbit((GetGameTimer() - start) / 8000 * 360.0)
                Wait(0)
            end
            Camera.off()
            info('Orbit finished.')
        end
    end)
end)
