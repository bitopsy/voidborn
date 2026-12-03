-- Voidborn LUS script: ha_vise   (Tier 2 defence: ALWAYS UP, swings like a crane; no burrowing any more)
local base = piece 'base'
local body = piece 'body'
local head = piece 'head'
local muzzle = piece 'muzzle'
local lidL = piece 'lidL'
local lidR = piece 'lidR'
local SIG_AIM = 2
local SIG_IDLE = 4
local LID_OPEN = math.rad(80)
local JIB_SPEED = math.rad(110)      -- how fast the whole arm slews (crane-like: slow and heavy)
local PITCH_SPEED = math.rad(160)
local SWEEP = math.rad(35)           -- idle scan to each side
local IDLE_AFTER = 3000              -- ms without a target before the arm starts scanning

local lastAim = 0

local function Idle()
	Signal(SIG_IDLE) SetSignalMask(SIG_IDLE)
	local dir = 1
	while true do
		Sleep(250)
		if Spring.GetGameFrame() * 33 - lastAim > IDLE_AFTER then
			Turn(head, x_axis, 0, math.rad(40))
			Turn(body, y_axis, SWEEP * dir, math.rad(18))
			WaitForTurn(body, y_axis)
			dir = -dir
		end
	end
end

function script.Create()
	Turn(lidL, z_axis, LID_OPEN)      -- lids stay open for good
	Turn(lidR, z_axis, -LID_OPEN)
	StartThread(Idle)
end

function script.AimWeapon1(heading, pitch)
	Signal(SIG_AIM) SetSignalMask(SIG_AIM)
	lastAim = Spring.GetGameFrame() * 33
	Turn(body, y_axis, heading, JIB_SPEED)       -- the arm slews to the target ...
	Turn(head, x_axis, -pitch, PITCH_SPEED)      -- ... and the head tilts down onto it
	WaitForTurn(body, y_axis) WaitForTurn(head, x_axis)
	return true
end
function script.AimFromWeapon1() return head end
function script.QueryWeapon1() return muzzle end
function script.FireWeapon1() lastAim = Spring.GetGameFrame() * 33 end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
