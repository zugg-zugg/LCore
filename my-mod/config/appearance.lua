-- Character appearance (shared with clients: no secrets here).
--
-- GTA VI dresses a person in MetaPed items, each in a slot. A slot is the game's own
-- 32-bit id, found with the appearance lab (/lab cats, /lab next). The face, skin and body
-- belong to the base person (the ped model) and cannot be moved to another person, so the
-- creator picks a person first and then the slots below on top of it.
--
-- Until there is a curated list, every item the lab has seen in a slot is offered.
--   optional = true   the slot can be left empty ("None")

MyMod.Config.Appearance = {
    -- After the first save the look is locked; staff reopen it with /resetlook.
    lockAfterCreation = true,

    sections = {
        { id = 'hair', label = 'Hair', slots = {
            { slot = 0x864B03AE, label = 'Hair style' },
            { slot = 0x83BC550A, label = 'Hair colour' },
            { slot = 0x44D2709F, label = 'Facial hair', optional = true },
        } },
        { id = 'details', label = 'Details', slots = {
            { slot = 0xF87BA513, label = 'Eyes' },
        } },
        { id = 'clothing', label = 'Clothing', slots = {
            { slot = 0xB7174333, label = 'Top' },
            { slot = 0x917311A8, label = 'Trousers' },
            { slot = 0xD7C6BADD, label = 'Shoes', optional = true },
        } },
        { id = 'accessories', label = 'Accessories', slots = {
            { slot = 0x9925C067, label = 'Hat', optional = true },
            { slot = 0xD49A5421, label = 'Glasses', optional = true },
            { slot = 0x284F1925, label = 'Necklace', optional = true },
        } },
    },

    -- Camera presets: metres from the ped's centre (about hip height).
    cameras = {
        face  = { dist = 0.9, z = 0.65, look = 0.62, fov = 30.0 },
        upper = { dist = 1.5, z = 0.40, look = 0.30, fov = 40.0 },
        legs  = { dist = 1.6, z = -0.30, look = -0.45, fov = 40.0 },
        feet  = { dist = 1.2, z = -0.60, look = -0.90, fov = 40.0 },
        full  = { dist = 3.0, z = 0.20, look = -0.05, fov = 45.0 },
    },
}
