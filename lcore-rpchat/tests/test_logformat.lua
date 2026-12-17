Test.suite('log format and parser', function(t)
    local LF = RPChat.LogFormat
    local now = 1797541445 -- 2026-12-17T21:04:05Z

    local function rec(o)
        local r = { ts = now, channel = 'local', src = 3, license = 'license:abc', player = 'PlayerOne',
            character = 'John Smith', target = '', text = 'Hello' }
        for k, v in pairs(o or {}) do r[k] = v end
        return r
    end

    t.test('calendar maths matches known dates', function(a)
        a.eq(LF.daysFromCivil(1970, 1, 1), 0)
        a.eq(LF.daysFromCivil(2000, 3, 1), 11017)
        a.eq(LF.isoUtc(0), '1970-01-01T00:00:00Z')
        a.eq(LF.isoUtc(951782400), '2000-02-29T00:00:00Z')
        a.eq(LF.isoUtc(now), '2026-12-17T21:04:05Z')
        for _, days in ipairs({ -1, 0, 59, 60, 10957, 20804, 47482 }) do
            local y, m, d = LF.civilFromDays(days)
            a.eq(LF.daysFromCivil(y, m, d), days, 'round trip ' .. days)
        end
    end)

    t.test('encode/decode round-trips awkward text', function(a)
        local r = rec({ text = 'tab\there\nnew\\line \\t literal', character = 'Ana\tRuiz', target = 'to:Jane Doe' })
        local line = LF.encode(r)
        a.falsy(line:find('\n'), 'no raw newline')
        local _, tabs = line:gsub('\t', '')
        a.eq(tabs, 9, 'exactly nine separators')
        local back = assert(LF.decode(line))
        for _, k in ipairs({ 'ts', 'channel', 'src', 'license', 'player', 'character', 'target', 'text' }) do
            a.eq(back[k], r[k], k)
        end
        a.eq(back.iso, '2026-12-17T21:04:05Z')
    end)

    t.test('bad lines are rejected with a reason', function(a)
        a.eq(LF.decode(''), nil)
        local r, why = LF.decode('LCRP9\tx')
        a.eq(r, nil)
        a.contains(why, 'version')
        r, why = LF.decode('LCRP1\t2026\t123\tlocal')
        a.eq(r, nil)
        a.contains(why, 'fields')
        r, why = LF.decode(LF.encode(rec()):gsub('\t1797541445\t', '\tabc\t'))
        a.eq(r, nil)
        a.contains(why, 'timestamp')
        a.truthy(LF.decode(LF.encode(rec()) .. '\r'), 'CRLF tolerated')
    end)

    t.test('time values: relative, date, datetime, epoch, invalid', function(a)
        a.eq(LF.parseTime('2h', now), now - 7200)
        a.eq(LF.parseTime('30m', now), now - 1800)
        a.eq(LF.parseTime('1w', now), now - 604800)
        a.eq(LF.parseTime('2026-12-17', now), LF.daysFromCivil(2026, 12, 17) * 86400)
        a.eq(LF.parseTime('2026-12-17', now, true), LF.daysFromCivil(2026, 12, 17) * 86400 + 86399)
        a.eq(LF.parseTime('2026-12-17T21:04', now), now - 5)
        a.eq(LF.parseTime('2026-12-17T21:04:05Z', now), now)
        a.eq(LF.parseTime('1797541445', now), now)
        a.eq(LF.parseTime('2026-13-01', now), nil)
        a.eq(LF.parseTime('yesterday', now), nil)
        a.eq(LF.parseTime('2026-12-17T25:00', now), nil)
    end)

    t.test('queries: keys, quotes, bare words and errors', function(a)
        local f = assert(LF.parseQuery('ch=local char="John Smith" from=2h limit=5 hello world', now))
        a.eq(f.channel, 'local')
        a.eq(f.character, 'John Smith')
        a.eq(f.from, now - 7200)
        a.eq(f.limit, 5)
        a.eq(f.text, 'hello world')
        f = assert(LF.parseQuery('"exact phrase" player=12', now))
        a.eq(f.text, 'exact phrase')
        a.eq(f.player, '12')
        local bad, e = LF.parseQuery('char="unclosed', now)
        a.eq(bad, nil); a.contains(e, 'quote')
        bad, e = LF.parseQuery('from=whenever', now)
        a.eq(bad, nil); a.contains(e, 'time')
        bad, e = LF.parseQuery('from=1h to=2h', now)
        a.eq(bad, nil); a.contains(e, 'after')
        bad, e = LF.parseQuery('limit=-3', now)
        a.eq(bad, nil); a.contains(e, 'whole number')
        bad = LF.parseQuery('ch=', now)
        a.eq(bad, nil)
    end)

    t.test('matching: exact channel, substring names/text, numeric player = server id, time range', function(a)
        local r = rec({ text = 'Meet me at the docks' })
        a.truthy(LF.matches(r, { channel = 'LOCAL' }))
        a.falsy(LF.matches(r, { channel = 'ooc' }))
        a.truthy(LF.matches(r, { character = 'smith' }))
        a.truthy(LF.matches(r, { player = 'playerone' }))
        a.truthy(LF.matches(r, { player = '3' }))
        a.falsy(LF.matches(r, { player = '4' }))
        a.truthy(LF.matches(r, { text = 'DOCKS' }))
        a.truthy(LF.matches(r, { from = now - 1, to = now + 1 }))
        a.falsy(LF.matches(r, { from = now + 1 }))
        a.falsy(LF.matches(r, { license = 'license:other' }))
    end)

    t.test('search over a file skips bad lines and keeps the newest matches', function(a)
        local lines = {}
        for i = 1, 10 do lines[#lines + 1] = LF.encode(rec({ ts = now + i, text = 'line ' .. i, channel = i % 2 == 0 and 'ooc' or 'local' })) end
        table.insert(lines, 3, 'garbage line')
        local found, bad = LF.search(table.concat(lines, '\n'), { channel = 'ooc' })
        a.eq(#found, 5)
        a.eq(bad, 1)
        found = LF.search(table.concat(lines, '\n'), { channel = 'ooc', limit = 2 })
        a.eq(#found, 2)
        a.eq(found[1].text, 'line 8')
        a.eq(found[2].text, 'line 10')
    end)

    t.test('SQL filters return exactly what the line matcher returns', function(a)
        local E = RPChat.Engine
        E.db('CREATE TABLE IF NOT EXISTS lf_check (ts INTEGER, channel TEXT, src INTEGER, license TEXT, player_name TEXT, char_name TEXT, target TEXT, text TEXT)')
        E.db('DELETE FROM lf_check')
        local records = {
            rec({ ts = now - 100, text = '100% sure_thing' }),
            rec({ ts = now - 50, channel = 'ooc', character = 'Ana Ruiz', player = 'AnaP', src = 7, text = 'brb' }),
            rec({ ts = now, text = 'see you at the docks' }),
            rec({ ts = now + 50, character = 'Jo Smithers', text = 'Hello there' }),
        }
        for _, r in ipairs(records) do
            E.db('INSERT INTO lf_check VALUES (?, ?, ?, ?, ?, ?, ?, ?)', { r.ts, r.channel, r.src, r.license, r.player, r.character, r.target, r.text })
        end
        local queries = { 'ch=local', 'char=smith', 'player=7', 'player=anap', 'text=%', 'text=_thing', 'from=2026-12-17T21:03 to=2026-12-17T21:05',
            'docks', 'ch=ooc char=ana', '' }
        for _, q in ipairs(queries) do
            local f = assert(LF.parseQuery(q, now))
            local where, params = LF.toSql(f)
            local rows = E.db('SELECT ts FROM lf_check WHERE ' .. where .. ' ORDER BY ts', params)
            local expected = {}
            for _, r in ipairs(records) do
                if LF.matches(r, f) then expected[#expected + 1] = r.ts end
            end
            a.eq(#rows, #expected, 'count for "' .. q .. '"')
            for i, row in ipairs(rows) do a.eq(tonumber(row.ts), expected[i], q .. ' row ' .. i) end
        end
        E.db('DROP TABLE lf_check')
    end)

    t.test('pretty lines name the character and the player', function(a)
        local line = LF.pretty(rec({ target = 'freq:101.1' }))
        a.contains(line, 'John Smith (PlayerOne #3) freq:101.1: Hello')
        a.contains(line, '[local]')
    end)
end)
