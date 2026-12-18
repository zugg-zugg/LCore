Test.suite('sanitize', function(t)
    local S = RPChat.Sanitize
    local L = RPChat.Config.limits

    t.test('control characters become spaces and runs collapse', function(a)
        a.eq(S.clean('  hi\tthere\n\nfriend  '), 'hi there friend')
        a.eq(S.clean('a\0b\27c'), 'a b c')
    end)

    t.test('zero-width and direction-override characters are removed', function(a)
        a.eq(S.clean('he\u{200B}llo'), 'hello')
        a.eq(S.clean('abc\u{202E}def'), 'abcdef')
        a.eq(S.clean('\u{FEFF}x'), 'x')
    end)

    t.test('invalid UTF-8 bytes are dropped, valid multibyte kept', function(a)
        a.eq(S.clean('ok\255\254 ñandú'), 'ok ñandú')
    end)

    t.test('empty and non-string input is refused', function(a)
        a.eq(S.clean('   '), nil)
        a.eq(S.clean(nil), nil)
        a.eq(S.clean(42), nil)
        local r, code = S.message('\u{200B}\u{200B}')
        a.eq(r, nil)
        a.eq(code, 'empty')
    end)

    t.test('length limit counts characters, not bytes', function(a)
        local saved = L.maxLength
        L.maxLength = 5
        a.eq(S.message('ñññññ'), 'ñññññ')
        local r, code = S.message('ñññññx')
        a.eq(r, nil)
        a.eq(code, 'too_long')
        L.maxLength = saved
    end)

    t.test('repeated characters are cut', function(a)
        a.eq(S.limitRepeats('noooooooooo', 3), 'nooo')
        a.eq(S.limitRepeats('ññññ', 2), 'ññ')
        a.eq(S.message('hiiiiiiiiiiiiii'), 'hi' .. string.rep('i', L.maxRepeatedChars - 1))
    end)

    t.test('mostly-capitals messages are lowered or blocked', function(a)
        a.eq(S.message('THIS IS ALL CAPS SHOUTING'), 'this is all caps shouting')
        a.eq(S.message('OK fine'), 'OK fine') -- too short to judge
        L.capsAction = 'block'
        local r, code = S.message('THIS IS ALL CAPS SHOUTING')
        a.eq(r, nil)
        a.eq(code, 'caps')
        L.capsAction = 'lower'
    end)

    t.test('markup is kept as text (the UI never renders HTML)', function(a)
        a.eq(S.message('<img src=x onerror=alert(1)>'), '<img src=x onerror=alert(1)>')
    end)

    t.test('profanity filter masks whole words, blocks, and honours exemptions', function(a)
        local P = RPChat.Config.profanity
        P.enabled, P.words, P.mode, P.channelsExempt = true, { 'darn', 'h[e3]ck' }, 'mask', { 'department' }
        a.eq(S.profanity('Well darn it', 'local'), 'Well **** it')
        a.eq(S.profanity('what the H3CK', 'local'), 'what the ****')
        a.eq(S.profanity('darnation is fine', 'local'), 'darnation is fine')
        a.eq(S.profanity('darn', 'department'), 'darn')
        P.mode = 'block'
        local r, code = S.profanity('oh darn', 'local')
        a.eq(r, nil)
        a.eq(code, 'profanity')
        P.enabled, P.words, P.mode, P.channelsExempt = false, {}, 'mask', {}
    end)

    t.test('profanity entries that are not valid patterns are matched literally', function(a)
        local P = RPChat.Config.profanity
        P.enabled, P.words = true, { 'b(ad' }
        a.eq(S.profanity('so b(ad', 'local'), 'so *(**')
        P.enabled, P.words = false, {}
    end)

    t.test('tokens are cleaned and capped', function(a)
        a.eq(S.token('  John\nSmith  ', 4), 'John')
        a.eq(S.token('', 10), nil)
    end)
end)
