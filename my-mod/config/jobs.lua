-- Job registry. Grades are listed explicitly so their numbers are never ambiguous.
-- alwaysPaid: paid every paycheck regardless of duty. defaultDuty: duty state on login.

MyMod.Config.Jobs = {
    defaultJob = 'unemployed',
    paycheckMinutes = 15,
    payTo = 'bank', -- 'cash' or 'bank'

    list = {
        unemployed = {
            label = 'Unemployed',
            alwaysPaid = true,
            grades = {
                { grade = 0, label = 'Civilian', salary = 40 },
            },
        },
        police = {
            label = 'Police Department',
            defaultDuty = false,
            grades = {
                { grade = 0, label = 'Cadet', salary = 150 },
                { grade = 1, label = 'Officer', salary = 220 },
                { grade = 2, label = 'Sergeant', salary = 300 },
                { grade = 3, label = 'Chief', salary = 420 },
            },
        },
        mechanic = {
            label = 'Mechanic',
            defaultDuty = false,
            grades = {
                { grade = 0, label = 'Apprentice', salary = 110 },
                { grade = 1, label = 'Mechanic', salary = 170 },
                { grade = 2, label = 'Shop Owner', salary = 260 },
            },
        },
        taxi = {
            label = 'Downtown Cab Co.',
            defaultDuty = false,
            grades = {
                { grade = 0, label = 'Driver', salary = 120 },
                { grade = 1, label = 'Dispatcher', salary = 180 },
            },
        },
    },
}
