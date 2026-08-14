function MC_Send(t)
    SendNUIMessage(t)
end

function MC_Focus(state)
    SetNuiFocus(state, state)
    if state then SetNuiFocusKeepInput(false) end
end
