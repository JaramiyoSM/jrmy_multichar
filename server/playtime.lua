_G.jrmyActive = _G.jrmyActive or {}

CreateThread(function()
    while true do
        Wait(60000)
        for src, slot in pairs(_G.jrmyActive) do
            local owner = _G.jrmyLicense and _G.jrmyLicense(src)
            if not owner then
                _G.jrmyActive[src] = nil
            elseif _G.jrmyDatabaseReady then
                pcall(MySQL.update,
                    'UPDATE jrmy_characters SET playtime = playtime + 60, last_seen = CURRENT_TIMESTAMP WHERE owner = ? AND slot = ?',
                    { owner, slot })
            end
        end
    end
end)
