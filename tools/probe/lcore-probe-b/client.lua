-- LCore probe, side B (client): client exports with function references, and whether this
-- resource's page can load the kit from the lcore-ui resource (nui://lcore-ui/...).

local pageResult = nil

local function send(name, pass, detail)
    TriggerServerEvent('lcore-probe:clientResult', name, pass == true, detail)
end

RegisterNUICallback('kit', function(data, cb)
    pageResult = data
    cb({ ok = true })
end)

RegisterNetEvent('lcore-probe:runClient', function()
    local ok, res = pcall(function()
        local A = exports['lcore-probe-a']
        A:clientOn(function(v) return v + 1 end)
        local out = A:clientEmit(41)
        return out and out[1]
    end)
    send('client export with a function reference', ok and res == 42, ok and ('got ' .. tostring(res)) or tostring(res))

    -- The page reports once it has loaded; give it a moment if it has not yet.
    CreateThread(function()
        local deadline = GetGameTimer() + 5000
        while not pageResult and GetGameTimer() < deadline do Wait(100) end
        if not pageResult then
            return send('page loads kit from nui://lcore-ui', false, 'the page never reported (is lcore-ui started?)')
        end
        local p = pageResult
        send('page loads kit/controls.css from nui://lcore-ui', p.css == true, 'accent token = ' .. tostring(p.accent))
        send('page loads kit/controls.js from nui://lcore-ui', p.js == true, p.js and 'window.LKit present' or 'window.LKit missing')
        send('kit font (Inter) loads across resources', p.font == true, tostring(p.fontStatus))
    end)
end)
