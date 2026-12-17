-- Accounts: username + password login portal. Every character belongs to an account.
-- Passwords are stored as salted PBKDF2-HMAC-SHA256 and never logged or echoed.

local DB, U, V = MyMod.DB, MyMod.Util, MyMod.Validate
local ok, err = MyMod.ok, MyMod.err

local A = {}
MyMod.Accounts = A

local function cfg()
    return MyMod.Config.Server.accounts
end

-- Lets long hashes yield to the scheduler when running inside a thread.
local function yieldTick()
    if coroutine.isyieldable() then Wait(0) end
end

local dummyHash
local function getDummyHash()
    if not dummyHash then dummyHash = MyMod.Crypto.hashPassword('dummy-password-0', cfg().pbkdf2Iterations, yieldTick) end
    return dummyHash
end

local function publicAccount(row)
    return { id = U.toInteger(row.id), username = row.username }
end

function A.findByUsername(username)
    if type(username) ~= 'string' then return nil end
    return DB.single('SELECT * FROM mymod_accounts WHERE username_lower = ?', { U.trim(username):lower() })
end

function A.get(accountId)
    return DB.single('SELECT id, username, created_at, last_login_at FROM mymod_accounts WHERE id = ?', { accountId })
end

A.register = MyMod.guard('accounts', function(username, password, license)
    if not cfg().allowRegistration then
        return err('registration_closed', 'Registration is currently closed.')
    end
    local u = V.username(username)
    if not u.ok then return u end
    local p = V.password(password)
    if not p.ok then return p end
    license = license or ''

    if A.findByUsername(u.data) then
        return err('username_taken', 'That username is already taken.', { field = 'username' })
    end
    local limit = cfg().maxAccountsPerLicense
    if license ~= '' and limit > 0 then
        local n = U.toInteger(DB.value('SELECT COUNT(*) AS n FROM mymod_accounts WHERE created_license = ?', { license }, 'n')) or 0
        if n >= limit then
            return err('too_many_accounts', ('You can only create %d accounts.'):format(limit))
        end
    end

    local hash = MyMod.Crypto.hashPassword(p.data, cfg().pbkdf2Iterations, yieldTick)
    -- The username may have been taken while hashing yielded; the UNIQUE index decides.
    local inserted, idOrErr = pcall(DB.insert,
        'INSERT INTO mymod_accounts (username, username_lower, password_hash, created_license, last_license, created_at) VALUES (?, ?, ?, ?, ?, ?)',
        { u.data, u.data:lower(), hash, license, license, U.now() })
    if not inserted then
        if tostring(idOrErr):lower():find('unique', 1, true) then
            return err('username_taken', 'That username is already taken.', { field = 'username' })
        end
        error(idOrErr, 0)
    end
    MyMod.Log.info('accounts', 'registered account #%d (%s)', idOrErr, u.data)
    MyMod.Hooks.emit('account:registered', idOrErr, u.data)
    return ok({ id = idOrErr, username = u.data })
end)

-- Checks credentials. Unknown usernames still spend the same hashing time.
A.authenticate = MyMod.guard('accounts', function(username, password)
    local invalid = err('invalid_credentials', 'Incorrect username or password.')
    if type(username) ~= 'string' or type(password) ~= 'string' or #password > 200 or #username > 64 then
        return invalid
    end
    local row = A.findByUsername(username)
    local now = U.now()
    if not row then
        MyMod.Crypto.verifyPassword(password, getDummyHash(), yieldTick)
        return invalid
    end
    if U.toInteger(row.banned) == 1 then
        return err('account_banned', 'This account has been suspended.')
    end
    local lockedUntil = U.toInteger(row.locked_until) or 0
    if lockedUntil > now then
        return err('account_locked', ('Too many failed attempts. Try again in %d minute(s).'):format(math.ceil((lockedUntil - now) / 60)))
    end

    local valid, needsRehash = MyMod.Crypto.verifyPassword(password, row.password_hash, yieldTick, cfg().pbkdf2Iterations)
    if not valid then
        local fails = (U.toInteger(row.failed_attempts) or 0) + 1
        local lockUntil = 0
        if fails >= cfg().lockAfterFailedLogins then
            lockUntil = now + cfg().lockMinutes * 60
            fails = 0
            MyMod.Log.warn('accounts', 'account #%s locked after repeated failed logins', tostring(row.id))
        end
        DB.exec('UPDATE mymod_accounts SET failed_attempts = ?, locked_until = ? WHERE id = ?', { fails, lockUntil, row.id })
        return invalid
    end

    local hash = row.password_hash
    if needsRehash then hash = MyMod.Crypto.hashPassword(password, cfg().pbkdf2Iterations, yieldTick) end
    DB.exec('UPDATE mymod_accounts SET failed_attempts = 0, locked_until = 0, last_login_at = ?, password_hash = ? WHERE id = ?',
        { now, hash, row.id })
    return ok(publicAccount(row))
end)

A.setPassword = MyMod.guard('accounts', function(accountId, newPassword)
    local p = V.password(newPassword)
    if not p.ok then return p end
    local hash = MyMod.Crypto.hashPassword(p.data, cfg().pbkdf2Iterations, yieldTick)
    local res = DB.exec('UPDATE mymod_accounts SET password_hash = ?, failed_attempts = 0, locked_until = 0 WHERE id = ?', { hash, accountId })
    if res.affectedRows == 0 then return err('not_found', 'Account not found.') end
    return ok({ message = 'Password updated.' })
end)

A.changePassword = MyMod.guard('accounts', function(accountId, currentPassword, newPassword)
    local row = DB.single('SELECT password_hash FROM mymod_accounts WHERE id = ?', { accountId })
    if not row then return err('not_found', 'Account not found.') end
    if not MyMod.Crypto.verifyPassword(currentPassword, row.password_hash, yieldTick) then
        return err('invalid_credentials', 'Your current password is incorrect.', { field = 'currentPassword' })
    end
    return A.setPassword(accountId, newPassword)
end)

-- Binds a verified account to a connected player's session.
function A.startSession(src, session, account)
    local other = MyMod.Sessions.findByAccount(account.id)
    if other and other ~= session then
        return err('already_online', 'This account is already logged in.')
    end
    session.accountId = account.id
    session.username = account.username
    session.failedLogins = 0
    DB.exec('UPDATE mymod_accounts SET last_license = ? WHERE id = ?', { session.license or '', account.id })
    MyMod.Sessions.setStage(session, 'select')
    MyMod.Log.info('accounts', '%s (%d) logged in as %s (#%d)', session.name, src, account.username, account.id)
    MyMod.Hooks.emit('account:login', src, MyMod.Sessions.publicView(session))
    MyMod.RPC.push(src, 'session:stage', { stage = 'select', username = account.username })
    return ok({ username = account.username })
end

function A.endSession(src, session)
    if not session.accountId then return end
    local accountId, username = session.accountId, session.username
    session.accountId, session.username = nil, nil
    MyMod.Hooks.emit('account:logout', src, accountId, username)
end

local function onFailedLogin(src, session, result)
    if result.error ~= 'invalid_credentials' then return result end
    session.failedLogins = (session.failedLogins or 0) + 1
    local max = cfg().maxFailedLoginsPerConnection
    if session.failedLogins >= max then
        MyMod.Log.warn('accounts', '%s (%d) kicked after %d failed logins', session.name, src, session.failedLogins)
        SetTimeout(250, function() MyMod.Platform.drop(src, 'Too many failed login attempts.') end)
    end
    result.details = { attemptsLeft = math.max(0, max - session.failedLogins) }
    return result
end

MyMod.Modules.register({
    name = 'accounts',
    required = true,  -- core: cannot be switched off
    migrations = {
        {
            version = 1,
            name = 'create_accounts',
            up = {
                [[CREATE TABLE IF NOT EXISTS mymod_accounts (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    username TEXT NOT NULL,
                    username_lower TEXT NOT NULL UNIQUE,
                    password_hash TEXT NOT NULL,
                    created_license TEXT NOT NULL DEFAULT '',
                    last_license TEXT NOT NULL DEFAULT '',
                    created_at INTEGER NOT NULL,
                    last_login_at INTEGER NOT NULL DEFAULT 0,
                    failed_attempts INTEGER NOT NULL DEFAULT 0,
                    locked_until INTEGER NOT NULL DEFAULT 0,
                    banned INTEGER NOT NULL DEFAULT 0
                )]],
                'CREATE INDEX IF NOT EXISTS idx_mymod_accounts_license ON mymod_accounts (created_license)',
            },
        },
    },

    onStart = function()
        local credentials = {
            username = { type = 'string', max = 64 },
            password = { type = 'string', max = 200 },
        }

        MyMod.RPC.register('auth:login', {
            stage = 'auth', exclusive = true, rate = { max = 5, per = 30000 }, schema = credentials,
        }, function(src, session, p)
            local res = A.authenticate(p.username, p.password)
            if MyMod.Sessions.get(src) ~= session then return err('gone', 'Session ended.') end
            if not res.ok then return onFailedLogin(src, session, res) end
            return A.startSession(src, session, res.data)
        end)

        MyMod.RPC.register('auth:register', {
            stage = 'auth', exclusive = true, rate = { max = 3, per = 60000 }, schema = credentials,
        }, function(src, session, p)
            local res = A.register(p.username, p.password, session.license)
            if MyMod.Sessions.get(src) ~= session then return err('gone', 'Session ended.') end
            if not res.ok then return res end
            return A.startSession(src, session, res.data)
        end)

        MyMod.RPC.register('auth:logout', { stage = 'select', exclusive = true }, function(src, session)
            A.endSession(src, session)
            MyMod.Sessions.setStage(session, 'auth')
            MyMod.RPC.push(src, 'session:stage', { stage = 'auth' })
            return ok()
        end)

        MyMod.RPC.register('auth:changePassword', {
            stage = { 'select', 'playing' }, exclusive = true, rate = { max = 3, per = 60000 },
            schema = { currentPassword = { type = 'string', max = 200 }, newPassword = { type = 'string', max = 200 } },
        }, function(_, session, p)
            return A.changePassword(session.accountId, p.currentPassword, p.newPassword)
        end)

        MyMod.Hooks.on('session:closing', function(src, session)
            A.endSession(src, session)
        end, 90)
    end,
})
