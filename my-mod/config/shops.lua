-- Shop definitions. Prices are integers in the server currency; omit `sell` to make
-- an item buy-only.
--
-- Locations: stand where a shop should be, type the built-in /pos command, and put the
-- numbers in `coords = { x = , y = , z = }`. A shop without coords can be used from anywhere
-- with /shop <id>. Shops with coords open with a plain /shop when you stand inside `radius`.

MyMod.Config.Shops = {
    -- When true, shops that have coords can only be used within their radius. The server uses
    -- its own view of the player position when the platform exposes one, otherwise the last
    -- position the client reported.
    requireProximity = true,

    list = {
        general = {
            label = '24/7 Supermarket',
            coords = nil, -- e.g. { x = -2280.0, y = -5930.0, z = 2.9 }
            radius = 15.0,
            payWith = 'cash',
            items = {
                bread = { buy = 6, sell = 2 },
                water = { buy = 4, sell = 1 },
                coffee = { buy = 5 },
                bandage = { buy = 45, sell = 15 },
            },
        },
        hardware = {
            label = 'Hardware Store',
            coords = nil,
            radius = 15.0,
            payWith = 'cash',
            items = {
                lockpick = { buy = 120, sell = 40 },
                repairkit = { buy = 350, sell = 120 },
                phone = { buy = 400, sell = 150 },
            },
        },
    },
}
