-- Voidborn LUS script: ch_cataract
local base = piece 'base'
local head = piece 'head'
local dish = piece 'dish'
function script.Create()
	Spin(dish, y_axis, math.rad(55))
end
-- the dish only turns while the jammer is switched on (it burns energy then)
function script.Activate() Spin(dish, y_axis, math.rad(55), math.rad(20)) end
function script.Deactivate() StopSpin(dish, y_axis, math.rad(20)) end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
