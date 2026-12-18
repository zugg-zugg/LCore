LCore.Tests.suite('jobs', function(t)
    local H = LCore.Tests.helpers

    local alice = H.makeCharacter()
    local bob = H.makeCharacter()
    t.cleanup(function() H.destroy(alice) H.destroy(bob) end)

    t.test('jobs: set and get', function(a)
        local J = LCore.Jobs
        local info = a.ok(J.getJob(alice.characterId))
        a.eq(info.job, LCore.Config.Jobs.defaultJob)
        a.ok(J.setJob(alice.characterId, 'police', 1, 'test'))
        info = a.ok(J.getJob(alice.characterId))
        a.eq(info.job, 'police')
        a.eq(info.gradeLabel, 'Officer')
        a.fails(J.setJob(alice.characterId, 'pirate', 0, 'test'), 'unknown_job')
        a.fails(J.setJob(alice.characterId, 'police', 99, 'test'), 'unknown_grade')
        a.eq(a.ok(J.getJob(alice.characterId)).job, 'police', 'failed setJob left the job alone')
    end)
end)
