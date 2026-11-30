TacticalDisplay = TacticalDisplay or {}
TacticalDisplay.Data = TacticalDisplay.Data or {}
TacticalDisplay.Data.Damages = TacticalDisplay.Data.Damages or {}
local _Damages = TacticalDisplay.Data.Damages
-------------------------------------------------------------------------------
-- Track opponent damages
--
-- opponent = {
--     baseDamages = {},      -- list of recent light attack damages
--     lastBaseDamage = 2000, -- average of baseDamages
-- }
-------------------------------------------------------------------------------

local _SlideWindowAverage = TacticalDisplay.Utilities.SlideWindowAverage

local _debugLog             -- boolean

local MAX_BASE_DAMAGES = 20 -- window size to track base damages (num of recent light attacks)

-------------------------------------------------------------------------------

function _Damages.EnsureOpponentDamages(opponent)
    opponent.baseDamages = opponent.baseDamages or {}
end

function _Damages.UpdateOpponentDamages(opponent, totalDamage)
    opponent.lastBaseDamage = _SlideWindowAverage(totalDamage, opponent.baseDamages, MAX_BASE_DAMAGES)
end

-------------------------------------------------------------------------------

function _Damages.Initialize(savedVars, debug)
    _debugLog = debug
end

function _Damages.Enable()
end

function _Damages.Disable()
end

function _Damages.UpdateParameters(debug)
    _debugLog = debug
end
