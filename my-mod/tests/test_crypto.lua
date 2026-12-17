MyMod.Tests.suite('crypto', function(t)
    local C = MyMod.Crypto
    local hex = C.toHex

    t.test('SHA-256 known vectors (FIPS 180-2)', function(a)
        a.eq(hex(C.sha256('')), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855')
        a.eq(hex(C.sha256('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
        a.eq(hex(C.sha256('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')),
            '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1')
    end)

    t.test('HMAC-SHA256 (RFC 4231 cases 1 and 2)', function(a)
        a.eq(hex(C.hmacSha256(string.rep('\11', 20), 'Hi There')),
            'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7')
        a.eq(hex(C.hmacSha256('Jefe', 'what do ya want for nothing?')),
            '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843')
    end)

    t.test('PBKDF2-HMAC-SHA256 known vectors', function(a)
        a.eq(hex(C.pbkdf2('password', 'salt', 1, 32)), '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b')
        a.eq(hex(C.pbkdf2('password', 'salt', 2, 32)), 'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43')
        a.eq(hex(C.pbkdf2('passwd', 'salt', 1, 64)),
            '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783')
    end)

    t.test('password hash round trip', function(a)
        local h = C.hashPassword('Correct horse 1', 200)
        a.truthy(h:match('^pbkdf2%-sha256%$200%$%x+%$%x+$'), 'hash format')
        a.truthy(C.verifyPassword('Correct horse 1', h), 'correct password verifies')
        a.falsy(C.verifyPassword('Correct horse 2', h), 'wrong password fails')
        a.falsy(C.verifyPassword('Correct horse 1', 'garbage'), 'malformed hash fails')
        local _, rehash = C.verifyPassword('Correct horse 1', h, nil, 500)
        a.truthy(rehash, 'weaker hash flagged for rehash')
    end)

    t.test('salts differ between hashes', function(a)
        a.truthy(C.hashPassword('same', 10) ~= C.hashPassword('same', 10))
        a.eq(#C.randomBytes(16), 16)
    end)

    t.test('constant-time compare', function(a)
        a.truthy(C.constantTimeEquals('abc', 'abc'))
        a.falsy(C.constantTimeEquals('abc', 'abd'))
        a.falsy(C.constantTimeEquals('abc', 'abcd'))
    end)
end)
