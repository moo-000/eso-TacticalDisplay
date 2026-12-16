TacticalDisplay = TacticalDisplay or {}
local _TacticalDisplay = TacticalDisplay

local ADDON_NAME = "TacticalDisplay"
local LOAD_EVENT_NAME = "TacticalDisplay_Loaded"

local function OnAddonLoaded(_, addonName)
    if addonName ~= ADDON_NAME then
        return
    end

    EVENT_MANAGER:UnregisterForEvent(LOAD_EVENT_NAME, EVENT_ADD_ON_LOADED)

    local savedVars, debugLogs = _TacticalDisplay.Settings.CreateSavedVars()

    _TacticalDisplay.Utilities.Initialize()
    _TacticalDisplay.Base.Initialize(savedVars, debugLogs.base)
    _TacticalDisplay.Data.Initialize(savedVars, debugLogs.data)
    _TacticalDisplay.Inspector.Initialize(savedVars)
    _TacticalDisplay.Notice.Initialize(savedVars, debugLogs.notice)
    _TacticalDisplay.Panel.Initialize(savedVars)
    _TacticalDisplay.Refresh.Initialize(savedVars, debugLogs.refresh)
    _TacticalDisplay.Settings.Initialize(savedVars)
end

EVENT_MANAGER:RegisterForEvent(LOAD_EVENT_NAME, EVENT_ADD_ON_LOADED, OnAddonLoaded)
