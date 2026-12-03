-- Voidborn LUS script: ty_resonator   (Tier 2 defence: burrows, see LuaRules/Gadgets/vb_burrow.lua)
local base = piece 'base'
local body = piece 'body'
local head = piece 'head'
local muzzle = piece 'muzzle'
local lidL = piece 'lidL'
local lidR = piece 'lidR'
local SIG_AIM = 2
local SIG_BURROW = 4
local DEPTH = 150                 -- how far the body sinks: the whole turret ends up below the ground
local LID_OPEN = math.rad(80)
local LID_SPEED = math.rad(120)
local up = true                      -- true only when fully risen: AimWeapon1 refuses to aim otherwise

local function Raise()
	Signal(SIG_BURROW) SetSignalMask(SIG_BURROW)
	Turn(lidL, z_axis, LID_OPEN, LID_SPEED)
	Turn(lidR, z_axis, -LID_OPEN, LID_SPEED)
	WaitForTurn(lidL, z_axis)
	Move(body, y_axis, 0, DEPTH / 0.9)
	WaitForMove(body, y_axis)
	up = true
end

local function Lower()
	Signal(SIG_BURROW) SetSignalMask(SIG_BURROW)
	up = false
	Signal(SIG_AIM)
	Turn(head, y_axis, 0, math.rad(240))
	Turn(head, x_axis, 0, math.rad(160))
	WaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
	Move(body, y_axis, -DEPTH, DEPTH / 1.2)
	WaitForMove(body, y_axis)
	Turn(lidL, z_axis, 0, LID_SPEED)
	Turn(lidR, z_axis, 0, LID_SPEED)
	WaitForTurn(lidL, z_axis)
end

-- vb_burrow.lua owns the state (rules param vb_burrow: 1 = go under, 0 = come up)
local function Watch()
	local last = 0
	while true do
		local want = (Spring.GetUnitRulesParam(unitID, "vb_burrow") or 0) == 1 and 1 or 0
		if want ~= last then
			last = want
			if want == 1 then StartThread(Lower) else up = false; StartThread(Raise) end
		end
		Sleep(100)
	end
end

function script.Create()
	Turn(lidL, z_axis, LID_OPEN)      -- a tower is built standing, with its lids open
	Turn(lidR, z_axis, -LID_OPEN)
	StartThread(Watch)
end

function script.AimWeapon1(heading, pitch)
	if not up then return false end
	Signal(SIG_AIM) SetSignalMask(SIG_AIM)
	Turn(head, y_axis, heading, math.rad(220))
	Turn(head, x_axis, -pitch, math.rad(160))
	WaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
	return true
end
function script.AimFromWeapon1() return head end
function script.QueryWeapon1() return muzzle end
function script.FireWeapon1() end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
