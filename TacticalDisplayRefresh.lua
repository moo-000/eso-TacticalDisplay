TacticalDisplay = TacticalDisplay or {}
TacticalDisplay.Refresh = TacticalDisplay.Refresh or {}
local _Refresh = TacticalDisplay.Refresh

local _OpponentTable
local _HideAllOpponents = TacticalDisplay.Panel.HideAllOpponents
local _PinOpponent = TacticalDisplay.Panel.PinOpponent

local _LogDebug = TacticalDisplay.Utilities.LogDebug
local _LogInfo = TacticalDisplay.Utilities.LogInfo
local _LogError = TacticalDisplay.Utilities.LogError

local _debugLog -- boolean

-------------------------------------------------------------------------------

local function OnBattlegroundGScoreboardUpdateRow(row)
    if not row or not row.data then
        return
    end

    local data = row.data
    if not data.characterName then
        return
    end

    local opponentKey = zo_strformat(SI_PLAYER_NAME, data.characterName)
    -- FIXME: exclude group members

    local opponent = _OpponentTable[opponentKey]
    if opponent then
        if _debugLog then
            _LogDebug(string.format("Pin opponent: %s", opponentKey))
        end
        _PinOpponent(opponent)
    else
        _LogInfo(string.format("Cannot pin opponent: %s", opponentKey))
    end
end

local lastZoneId
local lastBgId

local function OnPlayerActivated(eventCode)
    local zoneIndex = GetUnitZoneIndex("player")
    local zoneId = GetZoneId(zoneIndex)
    local bgId = GetCurrentBattlegroundId()
    if zoneId ~= lastZoneId or bgId ~= lastBgId then
        if _debugLog then
            _LogDebug(string.format("Changed zone into %s", GetZoneNameByIndex(zoneIndex)))
        end
        _HideAllOpponents()
    end
    lastZoneId = zoneId
    lastBgId = bgId
end

-------------------------------------------------------------------------------
-- Public functions
-------------------------------------------------------------------------------

function _Refresh.Initialize(savedVars, debug)
    _debugLog = debug
    _OpponentTable = TacticalDisplay.Data.OpponentTable

    if ZO_Battleground_Scoreboard_Player_Row_Object then
        SecurePostHook(
            ZO_Battleground_Scoreboard_Player_Row_Object, "SetupOnAcquire",
            function(self, panel, poolKey, data)
                OnBattlegroundGScoreboardUpdateRow(self)
            end
        )
        SecurePostHook(
            ZO_Battleground_Scoreboard_Player_Row_Object, "UpdateRow",
            function(self)
                OnBattlegroundGScoreboardUpdateRow(self)
            end
        )
    else
        _LogError("failed to hook into battleground scoreboard")
    end
end

local PLAYER_ACTIVATED_NAME = "TacticalDisplayRefresh_PlayerActivated"

local _isRefreshEnabled

function _Refresh.Enable()
    if _isRefreshEnabled then
        return
    end

    EVENT_MANAGER:RegisterForEvent(PLAYER_ACTIVATED_NAME, EVENT_PLAYER_ACTIVATED, OnPlayerActivated)
    _isRefreshEnabled = true
end

function _Refresh.Disable()
    if not _isRefreshEnabled then
        return
    end

    EVENT_MANAGER:UnregisterForEvent(PLAYER_ACTIVATED_NAME, EVENT_PLAYER_ACTIVATED)
    _isRefreshEnabled = false
end

function _Refresh.UpdateParameters(debug)
    _debugLog = debug
end
