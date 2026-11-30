TacticalDisplay = TacticalDisplay or {}
TacticalDisplay.Data = TacticalDisplay.Data or {}
local _Data = TacticalDisplay.Data

local _HIDDEN_TARGET_NAMES = TacticalDisplay.Base.HIDDEN_TARGET_NAMES

local _ClearOpponentBuffs = TacticalDisplay.Data.Buffs.ClearOpponentBuffs
local _DoOpponentBuffsTick = TacticalDisplay.Data.Buffs.DoOpponentBuffsTick

local _EnsureOpponentDamages = TacticalDisplay.Data.Damages.EnsureOpponentDamages
local _UpdateOpponentDamages = TacticalDisplay.Data.Damages.UpdateOpponentDamages

local _UpdateOpponentMitigation = TacticalDisplay.Data.Mitigation.UpdateOpponentMitigation

local _ClearOpponentProcs = TacticalDisplay.Data.Procs.ClearOpponentProcs
local _DoOpponentProcsTick = TacticalDisplay.Data.Procs.DoOpponentProcsTick
local _RefillOpponentProcs = TacticalDisplay.Data.Procs.RefillOpponentProcs

local _ShieldEventHandlers = TacticalDisplay.Data.Shield.ShieldEventHandlers
local _PullShieldedDamage = TacticalDisplay.Data.Shield.PullShieldedDamage

local _EnsureOpponentSignature = TacticalDisplay.Data.Signature.EnsureOpponentSignature
local _UpdateOpponentSignature = TacticalDisplay.Data.Signature.UpdateOpponentSignature

local _InvokeCallbackList = TacticalDisplay.Utilities.InvokeCallbackList
local _GetAbilityIconCached = TacticalDisplay.Utilities.GetAbilityIconCached
local _LogError = TacticalDisplay.Utilities.LogError
local _LogDebug = TacticalDisplay.Utilities.LogDebug

-- DB tables from base are assigned by Initialize
local _HIDDEN_ABILITIES       -- [ability id] = ability name
local _TRACKED_DOT_ABILITIES  -- [ability id] = ability name

local _debugLog               -- boolean
local _minDamage              -- skip tracking if lower than this
local _testMode               -- include monsters and mark all their attacks as signature
local _opponentTable          -- [source_or_target] = opponent data, see GetOrCreateOpponent()
local _onOpponentUpdated = {} -- [caller_id] = func callback(opponent, activate or deactivate)

local DAMAGE_ACTION_RESULTS = {
    ACTION_RESULT_DAMAGE,
    ACTION_RESULT_CRITICAL_DAMAGE,
    -- ACTION_RESULT_REFLECTED_DAMAGE, -- FIXME: how to handle this??
    ACTION_RESULT_BLOCKED_DAMAGE,
}

local KILLING_ACTION_RESULTS = {
    ACTION_RESULT_KILLING_BLOW,
    ACTION_RESULT_DIED,
    ACTION_RESULT_DIED_XP,
}

local DOT_ACTION_RESULTS = {
    ACTION_RESULT_DOT_TICK,
    ACTION_RESULT_DOT_TICK_CRITICAL,
}

local BLOCKED_ACTION_RESULTS = {
    [ACTION_RESULT_BLOCKED_DAMAGE] = true,
}

local CRITICAL_ACTION_RESULTS = {
    [ACTION_RESULT_CRITICAL_DAMAGE] = true,
    [ACTION_RESULT_DOT_TICK_CRITICAL] = true,
}

-------------------------------------------------------------------------------
-- Opponent updates
-------------------------------------------------------------------------------

local function GetOrCreateOpponent(key)
    local opponent = _opponentTable[key]
    if opponent then
        return opponent
    end

    opponent = {
        name = key,
        lastSeen = 0,
        lastDied = 0,
        lastDealtAttack = nil,
        -- {
        --     abilityId = 123,
        --     abilityIcon = nil,
        --     abilityName = "Bash",
        --     damage = 100,
        --     isCritical = true,
        --     isBlocked = false,
        --     isShielded = false,
        --     sessionTimeMs = 10520,
        -- },
        -- Data.Damages module
        baseDamages = {},
        lastBaseDamage = 0,
        -- Data.Mitigation module
        lastMitigation = 0,
        -- Data.Buffs module
        buffs = {}, -- [abilityName] = {activeStartMs, activeEndMs}
        -- Data.Procs module
        procs = {}, -- [abilityName] = {def, numProc, updatedMs}
        -- Data.Signature module
        numAttacks = 0,
        signature = {}, -- [mainAbilityId] = {abilityName, abilityIcon, lastUsed}
    }
    _EnsureOpponentSignature(opponent)
    _EnsureOpponentDamages(opponent)
    _ClearOpponentBuffs(opponent)
    _ClearOpponentProcs(opponent)

    _opponentTable[key] = opponent
    return opponent
end

local function ResetOpponentSession(opponent)
    if opponent.lastDealtAttack then
        opponent.lastDealtAttack.sessionTimeMs = nil
    end
    _EnsureOpponentSignature(opponent)
    _EnsureOpponentDamages(opponent)
    _ClearOpponentBuffs(opponent)
    _ClearOpponentProcs(opponent)
end

local function DoOpponentTimeTick(opponent, timeMs)
    local changed = false
    if _DoOpponentBuffsTick(opponent, timeMs) then
        changed = true
    end
    if _DoOpponentProcsTick(opponent, timeMs) then
        changed = true
    end
    return changed
end

-------------------------------------------------------------------------------
-- Combat events
-------------------------------------------------------------------------------

local function OnIncomingCombatEvent(
    eventCode,
    result,
    isError,
    abilityName,
    abilityGraphic,
    abilityActionSlotType,
    sourceName,
    sourceType,
    targetName,
    targetType,
    hitValue,
    powerType,
    damageType,
    log,
    sourceUnitId,
    targetUnitId,
    abilityId,
    overflow
)
    if (targetType == COMBAT_UNIT_TYPE_PLAYER and sourceType == COMBAT_UNIT_TYPE_PLAYER)
        or not targetName or targetName == ""
        or not abilityName or abilityName == ""
        or _HIDDEN_ABILITIES[abilityId] ~= nil then
        return
    end

    if _HIDDEN_TARGET_NAMES[sourceName] then
        return
    end

    local sessionTimeMs = GetGameTimeMilliseconds()
    local shieldedDamage = _PullShieldedDamage(sessionTimeMs, sourceUnitId, targetUnitId)
    local totalDamage = hitValue + overflow + shieldedDamage
    if totalDamage == 0 then
        if _debugLog then
            _LogDebug(string.format("Exclude zero incoming damage from [%s]: %d %s: %d %d %d",
                sourceName, abilityId, abilityName,
                result, sourceUnitId, targetUnitId))
        end
        return
    elseif totalDamage < _minDamage then
        return
    end

    local isBlocked = BLOCKED_ACTION_RESULTS[result]
    local isCritical = CRITICAL_ACTION_RESULTS[result]

    local opponentKey = zo_strformat(SI_UNIT_NAME, sourceName)
    local opponent = GetOrCreateOpponent(opponentKey)

    local timestamp = GetTimeStamp()
    _RefillOpponentProcs(opponent, timestamp, opponent.signature)
    opponent.lastSeen = timestamp

    local previousAttack = opponent.lastDealtAttack
    if previousAttack ~= nil
        and previousAttack.abilityName == abilityName
        and previousAttack.sessionTimeMs ~= nil
        and previousAttack.sessionTimeMs <= sessionTimeMs
        and previousAttack.sessionTimeMs >= sessionTimeMs - 100 then
        previousAttack.abilityId = abilityId
        previousAttack.abilityIcon = _GetAbilityIconCached(abilityId) or previousAttack.abilityIcon
        previousAttack.damage = previousAttack.damage + totalDamage
        previousAttack.isCritical = isCritical
        previousAttack.isBlocked = isBlocked
        previousAttack.isShielded = shieldedDamage > 0
        previousAttack.sessionTimeMs = sessionTimeMs
    else
        opponent.lastDealtAttack = {
            abilityId = abilityId,
            abilityName = abilityName,
            abilityIcon = _GetAbilityIconCached(abilityId) or nil,
            damage = totalDamage,
            isCritical = isCritical,
            isBlocked = isBlocked,
            isShielded = shieldedDamage > 0,
            sessionTimeMs = sessionTimeMs,
        }
    end

    if not isBlocked
        and abilityActionSlotType == ACTION_SLOT_TYPE_LIGHT_ATTACK then
        _UpdateOpponentDamages(opponent, totalDamage)
    end

    _UpdateOpponentSignature(opponent, sourceType == COMBAT_UNIT_TYPE_NONE)

    if _debugLog then
        _LogDebug(string.format("Incoming from [%s]: %d %s, %d+%d+%d %s(base %d): %d %d %d",
            opponentKey, abilityId, abilityName,
            hitValue, overflow, shieldedDamage,
            (isCritical and "C" or "") .. (isBlocked and "B" or ""),
            opponent.lastBaseDamage,
            result, sourceUnitId, targetUnitId))
    end

    _InvokeCallbackList(_onOpponentUpdated, opponent, true)
end

local function OnOutgoingCombatEvent(
    eventCode,
    result,
    isError,
    abilityName,
    abilityGraphic,
    abilityActionSlotType,
    sourceName,
    sourceType,
    targetName,
    targetType,
    hitValue,
    powerType,
    damageType,
    log,
    sourceUnitId,
    targetUnitId,
    abilityId,
    overflow
)
    if (targetType == COMBAT_UNIT_TYPE_PLAYER and sourceType == COMBAT_UNIT_TYPE_PLAYER)
        or not targetName or targetName == ""
        or not abilityName or abilityName == ""
        or _HIDDEN_ABILITIES[abilityId] ~= nil then
        return
    end

    if _HIDDEN_TARGET_NAMES[targetName] then
        return
    end

    local shieldedDamage = _PullShieldedDamage(GetGameTimeMilliseconds(), sourceUnitId, targetUnitId)
    local totalDamage = hitValue + overflow + shieldedDamage
    if totalDamage == 0 then
        if _debugLog then
            _LogDebug(string.format("Exclude zero outgoing damage from [%s]: %d %s: %d %d %d",
                sourceName, abilityId, abilityName,
                result, sourceUnitId, targetUnitId))
        end
        return
    elseif totalDamage < _minDamage then
        return
    end

    local isBlocked = BLOCKED_ACTION_RESULTS[result]
    local isCritical = CRITICAL_ACTION_RESULTS[result]

    local opponentKey = zo_strformat(SI_UNIT_NAME, targetName)
    local opponent = GetOrCreateOpponent(opponentKey)

    local timestamp = GetTimeStamp()
    _RefillOpponentProcs(opponent, timestamp, opponent.signature)
    opponent.lastSeen = timestamp

    if not isBlocked
        and not isCritical
        and shieldedDamage == 0
        and overflow == 0 then
        _UpdateOpponentMitigation(opponent, abilityId, abilityName, totalDamage)
    end

    if _debugLog then
        _LogDebug(string.format("Outgoing to [%s]: %d %s, %d+%d+%d %s(%d%%): %d %d %d",
            opponentKey, abilityId, abilityName,
            hitValue, overflow, shieldedDamage,
            (isCritical and "C" or "") .. (isBlocked and "B" or ""),
            opponent.lastMitigation,
            result, sourceUnitId, targetUnitId))
    end

    _InvokeCallbackList(_onOpponentUpdated, opponent, true)
end

local function OnOutgoingKillingEvent(
    eventCode,
    result,
    isError,
    abilityName,
    abilityGraphic,
    abilityActionSlotType,
    sourceName,
    sourceType,
    targetName,
    targetType,
    hitValue,
    powerType,
    damageType,
    log,
    sourceUnitId,
    targetUnitId,
    abilityId,
    overflow
)
    if (targetType == COMBAT_UNIT_TYPE_PLAYER and sourceType == COMBAT_UNIT_TYPE_PLAYER)
        or not targetName or targetName == ""
        or not abilityName or abilityName == "" then
        return
    end

    if _HIDDEN_TARGET_NAMES[targetName] then
        return
    end

    local opponentKey = zo_strformat(SI_UNIT_NAME, targetName)
    local opponent = GetOrCreateOpponent(opponentKey)
    opponent.lastDied = GetTimeStamp()
    _ClearOpponentBuffs(opponent)
    _ClearOpponentProcs(opponent)

    if _debugLog then
        _LogDebug(string.format("Killed [%s]: %d %s", opponentKey, abilityId, abilityName))
    end

    _InvokeCallbackList(_onOpponentUpdated, opponent, false)
end

-------------------------------------------------------------------------------
-- Combat event registrations
-------------------------------------------------------------------------------

local INCOMING_COMBAT_EVENT_PREFIX = "TacticalDisplay_Data_Combat_In_"
local OUTGOING_COMBAT_EVENT_PREFIX = "TacticalDisplay_Data_Combat_Out_"

local _combatEventRegistrations = {}

local function RegisterForCombatEvents()
    local handlers = {}
    for actionResult, callbackPair in pairs(_ShieldEventHandlers()) do
        handlers[actionResult] = callbackPair
    end
    for _, actionResult in ipairs(DAMAGE_ACTION_RESULTS) do
        handlers[actionResult] = { OnIncomingCombatEvent, OnOutgoingCombatEvent }
    end
    for _, actionResult in ipairs(KILLING_ACTION_RESULTS) do
        handlers[actionResult] = { nil, OnOutgoingKillingEvent }
    end

    for actionResult, callbackPair in pairs(handlers) do
        local onIncoming, onOutgoing = unpack(callbackPair)

        if onIncoming then
            local inReg = INCOMING_COMBAT_EVENT_PREFIX .. tostring(actionResult)
            EVENT_MANAGER:RegisterForEvent(inReg, EVENT_COMBAT_EVENT, onIncoming)
            if not EVENT_MANAGER:AddFilterForEvent(
                    inReg, EVENT_COMBAT_EVENT,
                    REGISTER_FILTER_IS_ERROR, false,
                    ---@diagnostic disable-next-line: redundant-parameter
                    REGISTER_FILTER_TARGET_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER,
                    ---@diagnostic disable-next-line: redundant-parameter
                    REGISTER_FILTER_COMBAT_RESULT, actionResult
                ) then
                _LogError(string.format("Failed to apply filter for %s", inReg))
            end
            if not _testMode then
                if not EVENT_MANAGER:AddFilterForEvent(
                        inReg, EVENT_COMBAT_EVENT,
                        REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_OTHER
                    ) then
                    _LogError(string.format("Failed to apply player filter for %s", inReg))
                end
            end
            _combatEventRegistrations[#_combatEventRegistrations + 1] = inReg
        end

        if onOutgoing then
            local outReg = OUTGOING_COMBAT_EVENT_PREFIX .. tostring(actionResult)
            EVENT_MANAGER:RegisterForEvent(outReg, EVENT_COMBAT_EVENT, onOutgoing)
            if not EVENT_MANAGER:AddFilterForEvent(
                    outReg, EVENT_COMBAT_EVENT,
                    REGISTER_FILTER_IS_ERROR, false,
                    ---@diagnostic disable-next-line: redundant-parameter
                    REGISTER_FILTER_SOURCE_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER,
                    ---@diagnostic disable-next-line: redundant-parameter
                    REGISTER_FILTER_COMBAT_RESULT, actionResult
                ) then
                _LogError(string.format("Failed to apply filter for %s", outReg))
            end
            if not _testMode then
                if not EVENT_MANAGER:AddFilterForEvent(
                        outReg, EVENT_COMBAT_EVENT,
                        REGISTER_FILTER_TARGET_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_OTHER
                    ) then
                    _LogError(string.format("Failed to apply player filter for %s", outReg))
                end
            end
            _combatEventRegistrations[#_combatEventRegistrations + 1] = outReg
        end
    end

    -- Register for each of tracked DoT abilities as there are very few we need.
    -- Track incoming DoTs only. No reason to track outgoing DoTs yet.
    for _, actionResult in ipairs(DOT_ACTION_RESULTS) do
        for abilityId in pairs(_TRACKED_DOT_ABILITIES) do
            local dotReg = INCOMING_COMBAT_EVENT_PREFIX .. tostring(actionResult) .. "_" .. tostring(abilityId)
            EVENT_MANAGER:RegisterForEvent(dotReg, EVENT_COMBAT_EVENT, OnIncomingCombatEvent)
            if not EVENT_MANAGER:AddFilterForEvent(
                    dotReg,
                    EVENT_COMBAT_EVENT,
                    REGISTER_FILTER_IS_ERROR, false,
                    ---@diagnostic disable-next-line: redundant-parameter
                    REGISTER_FILTER_TARGET_COMBAT_UNIT_TYPE, COMBAT_UNIT_TYPE_PLAYER,
                    ---@diagnostic disable-next-line: redundant-parameter
                    REGISTER_FILTER_COMBAT_RESULT, actionResult,
                    ---@diagnostic disable-next-line: redundant-parameter
                    REGISTER_FILTER_ABILITY_ID, abilityId
                ) then
                _LogError(string.format("Failed to apply filter for %s", dotReg))
            end
            _combatEventRegistrations[#_combatEventRegistrations + 1] = dotReg
        end
    end

    if _debugLog then
        _LogDebug(string.format("Made %d combat event registrations", #_combatEventRegistrations))
    end
end

local function UnregisterForCombatEvents()
    if _debugLog then
        _LogDebug(string.format("Unregistering %d combat event registrations", #_combatEventRegistrations))
    end

    for i = #_combatEventRegistrations, 1, -1 do
        EVENT_MANAGER:UnregisterForEvent(_combatEventRegistrations[i], EVENT_COMBAT_EVENT)
        table.remove(_combatEventRegistrations, i)
    end
end

-------------------------------------------------------------------------------
-- Public functions
-------------------------------------------------------------------------------

_Data.DoOpponentTimeTick = DoOpponentTimeTick
_Data.OnOpponentUpdated = _onOpponentUpdated

function _Data.Initialize(savedVars, debug)
    _debugLog = debug

    local serverName = GetWorldName()
    savedVars.data = savedVars.data or {}
    savedVars.data[serverName] = savedVars.data[serverName] or {}
    savedVars.data[serverName].opponentTable = savedVars.data[serverName].opponentTable or {}

    _opponentTable = savedVars.data[serverName].opponentTable
    _Data.OpponentTable = _opponentTable

    _HIDDEN_ABILITIES = TacticalDisplay.Base.HIDDEN_ABILITIES
    _TRACKED_DOT_ABILITIES = TacticalDisplay.Base.TRACKED_DOT_ABILITIES

    _Data.Buffs.Initialize(savedVars, debug)
    _Data.Damages.Initialize(savedVars, debug)
    _Data.Mitigation.Initialize(savedVars, debug)
    _Data.Procs.Initialize(savedVars, debug)
    _Data.Shield.Initialize(savedVars, debug)
    _Data.Signature.Initialize(savedVars, debug)

    for _, opponent in pairs(_opponentTable) do
        ResetOpponentSession(opponent)
    end
end

local _enabled = false

function _Data.Enable()
    if _enabled then
        return
    end
    RegisterForCombatEvents()
    _Data.Buffs.Enable()
    _Data.Damages.Enable()
    _Data.Mitigation.Enable()
    _Data.Procs.Enable()
    _Data.Shield.Enable()
    _Data.Signature.Enable()
    _enabled = true
end

function _Data.Disable()
    if not _enabled then
        return
    end
    UnregisterForCombatEvents()
    _Data.Buffs.Disable()
    _Data.Damages.Disable()
    _Data.Mitigation.Disable()
    _Data.Procs.Disable()
    _Data.Shield.Disable()
    _Data.Signature.Disable()
    _enabled = false
end

function _Data.UpdateParameters(debug, minDamage, testMode, signatureTTL)
    _debugLog = debug
    _minDamage = minDamage
    _testMode = testMode

    _Data.Buffs.UpdateParameters(debug)
    _Data.Damages.UpdateParameters(debug)
    _Data.Mitigation.UpdateParameters(debug)
    _Data.Procs.UpdateParameters(debug)
    _Data.Shield.UpdateParameters(debug)
    _Data.Signature.UpdateParameters(debug, testMode, signatureTTL)
end
