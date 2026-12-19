-- Copy of @lcore-appearance/config.lua for the client (VI:MP sends clients only the files inside a resource).
-- Do not edit: change the original and run node tools/client-libs/sync.js.
-- Character appearance (shared with clients: no secrets here).
--
-- GTA VI dresses a person in MetaPed items, each in a slot. A slot is the game's own
-- 32-bit id, found with the appearance lab (/lab cats, /lab next). The face, skin and body
-- belong to the base person (the ped model) and cannot be moved to another person, so the
-- creator picks a person first and then the slots below on top of it.
--
-- Until there is a curated list, every item the lab has seen in a slot is offered.
--   optional = true   the slot can be left empty ("None")

LCore.Config.Appearance = {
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

    -- Body shape (VI:MP 0.3.5+ SetPedBodyShape / SetPedBodyScale). Height and weight from the
    -- character change size and fat; the sliders below sit on top. Only the controls the chosen
    -- person has are shown. Other players see the same body.
    body = {
        enabled = true,
        sliderMin = -0.5,
        sliderMax = 0.5,
        height = { minScale = 0.942, maxScale = 1.15 },
        weight = {
            enabled = true,
            controls = {
                belly_fat = 0.9, love_handles = 0.7, chest_fat = 0.5, hip_fat = 0.6, butt_fat = 0.5, thigh_fat = 0.5,
                calf_fat = 0.3, upper_arm_fat = 0.5, forearm_fat = 0.3, shoulder_fat = 0.4, back_fat = 0.4, neck_fat = 0.5,
            },
        },
        groups = {
            { label = 'Chest', controls = {
                { 'chest_muscle', 'Chest muscle' }, { 'chest_fat', 'Chest fat' }, { 'chest_height', 'Chest height' },
                { 'breast_size', 'Breast size' }, { 'breast_height', 'Breast height' }, { 'breast_spacing', 'Breast spacing' },
                { 'breast_round', 'Breast shape' }, { 'cleavage', 'Cleavage' },
            } },
            { label = 'Arms', controls = {
                { 'shoulder_muscle', 'Shoulder muscle' }, { 'shoulder_fat', 'Shoulder fat' }, { 'upper_arm_muscle', 'Upper arm muscle' },
                { 'upper_arm_fat', 'Upper arm fat' }, { 'biceps', 'Biceps' }, { 'triceps', 'Triceps' },
                { 'forearm_muscle', 'Forearm muscle' }, { 'forearm_fat', 'Forearm fat' },
            } },
            { label = 'Core', controls = {
                { 'belly_muscle', 'Stomach muscle' }, { 'belly_fat', 'Stomach fat' }, { 'belly_round', 'Stomach shape' },
                { 'love_handles', 'Love handles' }, { 'love_handles_muscle', 'Side muscle' }, { 'back_muscle', 'Back muscle' },
                { 'back_fat', 'Back fat' }, { 'neck_muscle', 'Neck muscle' }, { 'neck_fat', 'Neck fat' },
            } },
            { label = 'Legs', controls = {
                { 'hip_width', 'Hip width' }, { 'hip_height', 'Hip height' }, { 'hip_muscle', 'Hip muscle' }, { 'hip_fat', 'Hip fat' },
                { 'butt_size', 'Bum size' }, { 'butt_muscle', 'Bum muscle' }, { 'butt_fat', 'Bum fat' },
                { 'thigh_muscle', 'Thigh muscle' }, { 'thigh_fat', 'Thigh fat' }, { 'calf_muscle', 'Calf muscle' }, { 'calf_fat', 'Calf fat' },
            } },
        },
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
