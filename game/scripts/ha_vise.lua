-- Voidborn LUS script: ha_vise   (Tier 2 defence: burrows, see LuaRules/Gadgets/vb_burrow.lua; swings like a crane when up)
local base = piece 'base'
local body = piece 'body'
local head = piece 'head'
local muzzle = piece 'muzzle'
local lidL = piece 'lidL'
local lidR = piece 'lidR'
local SIG_AIM = 2
local SIG_IDLE = 4
local SIG_BURROW = 8
local DEPTH = 144                    -- how far the body sinks: the whole turret ends up below the ground
local LID_OPEN = math.rad(80)
local LID_SPEED = math.rad(120)
local JIB_SPEED = math.rad(110)      -- how fast the whole arm slews (crane-like: slow and heavy)
local PITCH_SPEED = math.rad(160)
local SWEEP = math.rad(35)           -- idle scan to each side
local IDLE_AFTER = 3000              -- ms without a target before the arm starts scanning
local up = true                      -- true only when fully risen: AimWeapon1 refuses to aim otherwise

local lastAim = 0

local function Idle()
	Signal(SIG_IDLE) SetSignalMask(SIG_IDLE)
	local dir = 1
	while true do
		Sleep(250)
		if up and Spring.GetGameFrame() * 33 - lastAim > IDLE_AFTER then
			Turn(head, x_axis, 0, math.rad(40))
			Turn(body, y_axis, SWEEP * dir, math.rad(18))
			WaitForTurn(body, y_axis)
			dir = -dir
		end
	end
end

local function Raise()
	Signal(SIG_BURROW) SetSignalMask(SIG_BURROW)
	Turn(lidL, z_axis, LID_OPEN, LID_SPEED)
	Turn(lidR, z_axis, -LID_OPEN, LID_SPEED)
	WaitForTurn(lidL, z_axis)
	Move(body, y_axis, 0, DEPTH / 0.9)
	WaitForMove(body, y_axis)
	lastAim = Spring.GetGameFrame() * 33
	up = true
	StartThread(Idle)
end

local function Lower()
	Signal(SIG_BURROW) SetSignalMask(SIG_BURROW)
	up = false
	Signal(SIG_AIM) Signal(SIG_IDLE)
	Turn(head, x_axis, 0, PITCH_SPEED)
	Turn(body, y_axis, 0, JIB_SPEED)  -- the arm comes back square before it goes down
	WaitForTurn(head, x_axis) WaitForTurn(body, y_axis)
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
	StartThread(Idle)
end

function script.AimWeapon1(heading, pitch)
	if not up then return false end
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
