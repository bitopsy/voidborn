-- Voidborn LUS script: ty_conductor
local base = piece 'base'
local rings = piece 'rings'
local nano = piece 'nano'
function script.Create()
	Spin(rings, y_axis, math.rad(40))
end
local INBUILDSTANCE = (COB and COB.INBUILDSTANCE) or 5
function script.StartBuilding(heading, pitch) SetUnitValue(INBUILDSTANCE, 1) end
function script.StopBuilding() SetUnitValue(INBUILDSTANCE, 0) end
function script.QueryNanoPiece() return nano end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
