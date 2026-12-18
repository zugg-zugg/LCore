Test.suite('rate limiting', function(t)
    local R = RPChat.RateLimit
    local cfg = RPChat.Config.rateLimit

    t.test('token bucket allows a burst, then refuses, then refills over time', function(a)
        R.forget(50)
        for i = 1, cfg.messages.max do a.truthy(R.take(50, 'messages'), 'burst ' .. i) end
        a.falsy(R.take(50, 'messages'), 'over the burst')
        Mock.advance(math.ceil(cfg.messages.per / cfg.messages.max) + 1) -- one token back
        a.truthy(R.take(50, 'messages'), 'refilled one')
        a.falsy(R.take(50, 'messages'))
        Mock.advance(cfg.messages.per * 3)
        for _ = 1, cfg.messages.max do a.truthy(R.take(50, 'messages')) end
        a.falsy(R.take(50, 'messages'), 'never more than the bucket size')
    end)

    t.test('buckets are per player and per kind', function(a)
        R.forget(51) R.forget(52)
        for _ = 1, cfg.messages.max do R.take(51, 'messages') end
        a.falsy(R.take(51, 'messages'))
        a.truthy(R.take(52, 'messages'), 'other player unaffected')
        a.truthy(R.take(51, 'commands'), 'other kind unaffected')
        a.truthy(R.take(51, 'no-such-kind'), 'unknown kinds are not limited')
    end)

    t.test('duplicate filter refuses the same text inside the window only', function(a)
        R.forget(53)
        a.falsy(R.isDuplicate(53, 'hello'))
        a.truthy(R.isDuplicate(53, 'HELLO'), 'case-insensitive')
        a.falsy(R.isDuplicate(53, 'something else'))
        a.falsy(R.isDuplicate(53, 'hello'), 'only the previous line counts')
        Mock.advance(cfg.duplicateWindowSec * 1000 + 1)
        a.falsy(R.isDuplicate(53, 'hello'), 'window expired')
    end)

    t.test('violations trigger auto-mute at the threshold, inside the window', function(a)
        R.forget(54)
        for i = 1, cfg.violationsBeforeMute - 1 do a.falsy(R.violation(54), 'violation ' .. i) end
        a.truthy(R.violation(54), 'threshold reached')
        a.falsy(R.violation(54), 'counter reset after muting')
        R.forget(54)
        for _ = 1, cfg.violationsBeforeMute - 1 do R.violation(54) end
        Mock.advance(cfg.violationWindowSec * 1000 + 1)
        a.falsy(R.violation(54), 'old violations expired')
    end)

    t.test('spamming through the pipeline mutes automatically', function(a)
        Mock.reset()
        Mock.connect(1, 'Spammer', { pos = { x = 500, y = 500, z = 5 } })
        local muted = false
        for i = 1, 40 do
            local r = RPChat.Pipeline.send(1, 'local', 'spam line ' .. i)
            if r.error == 'muted' then muted = true break end
        end
        a.truthy(muted, 'player ended up muted')
        a.truthy(RPChat.Players.muteOf(1) ~= nil)
        local last = Mock.lastText(1)
        a.contains(last, 'muted')
    end)
end)
