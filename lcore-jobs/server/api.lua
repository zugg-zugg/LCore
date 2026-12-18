-- exports['lcore-jobs']:setJob(characterId, 'police', 1, 'hired by chief')

local J = LCore.Jobs

exports('getJob', J.getJob)
exports('setJob', J.setJob)
exports('setDuty', function(src, onDuty) return J.setDuty(tonumber(src), onDuty) end)
exports('isOnDuty', J.isOnDuty)
