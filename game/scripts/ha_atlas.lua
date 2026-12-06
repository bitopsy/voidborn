-- Voidborn LUS script: ha_atlas
local base = piece 'base'
local crown = piece 'crown'
local head = piece 'head'
local muzzle = piece 'muzzle'
local arms2 = piece 'arms2'
local SIG_AIM = {2, 4, 8, 16}
function script.Create()
	Spin(arms2, y_axis, math.rad(-14))
	Spin(crown, y_axis, math.rad(24))
end
function script.AimWeapon1(heading, pitch)
	Signal(SIG_AIM[1]) SetSignalMask(SIG_AIM[1])
	Turn(head, y_axis, heading, math.rad(420))
	Turn(head, x_axis, -pitch, math.rad(300))
	WaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
	return true
end
function script.AimFromWeapon1() return head end
function script.QueryWeapon1() return muzzle end
function script.FireWeapon1() end
function script.AimWeapon2(heading, pitch)
	Signal(SIG_AIM[2]) SetSignalMask(SIG_AIM[2])
	Turn(head, y_axis, heading, math.rad(420))
	Turn(head, x_axis, -pitch, math.rad(300))
	WaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
	return true
end
function script.AimFromWeapon2() return head end
function script.QueryWeapon2() return muzzle end
function script.FireWeapon2() end
function script.AimWeapon3(heading, pitch)
	Signal(SIG_AIM[3]) SetSignalMask(SIG_AIM[3])
	Turn(head, y_axis, heading, math.rad(420))
	Turn(head, x_axis, -pitch, math.rad(300))
	WaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
	return true
end
function script.AimFromWeapon3() return head end
function script.QueryWeapon3() return muzzle end
function script.FireWeapon3() end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
