-- Voidborn LUS script: mi_rafflesia
local base = piece 'base'
local petals = piece 'petals'
local head = piece 'head'
local muzzle = piece 'muzzle'
local head2 = piece 'head2'
local head3 = piece 'head3'
local head4 = piece 'head4'
local EXTRA_HEADS = {
	{ head2, 44 },
	{ head3, -44 },
	{ head4, 180 },
}
-- the extra heads look where the main head looks, each keeping its own angle around the body
local function AimExtras(heading, pitch)
	for _, e in ipairs(EXTRA_HEADS) do
		Turn(e[1], y_axis, heading + math.rad(e[2]), math.rad(420))
		Turn(e[1], x_axis, -pitch, math.rad(300))
	end
end
local SIG_AIM = {2, 4, 8, 16}
function script.Create()
	Spin(petals, y_axis, math.rad(22))
	Turn(head2, y_axis, math.rad(44))
	Turn(head3, y_axis, math.rad(-44))
	Turn(head4, y_axis, math.rad(180))
end
function script.AimWeapon1(heading, pitch)
	Signal(SIG_AIM[1]) SetSignalMask(SIG_AIM[1])
	Turn(head, y_axis, heading, math.rad(420))
	Turn(head, x_axis, -pitch, math.rad(300))
	AimExtras(heading, pitch)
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
	AimExtras(heading, pitch)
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
	AimExtras(heading, pitch)
	WaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
	return true
end
function script.AimFromWeapon3() return head end
function script.QueryWeapon3() return muzzle end
function script.FireWeapon3() end
function script.AimWeapon4(heading, pitch)
	Signal(SIG_AIM[4]) SetSignalMask(SIG_AIM[4])
	Turn(head, y_axis, heading, math.rad(420))
	Turn(head, x_axis, -pitch, math.rad(300))
	AimExtras(heading, pitch)
	WaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
	return true
end
function script.AimFromWeapon4() return head end
function script.QueryWeapon4() return muzzle end
function script.FireWeapon4() end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
