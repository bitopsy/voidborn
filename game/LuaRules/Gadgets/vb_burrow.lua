-- Voidborn 0.30: Tier 2 defences burrow.
--
-- A unit whose def has customParams.burrow = "1" (the five T2 defences: Fovea, Gullet, Resonator,
-- Pitcher, Vise) sinks into the ground when it is finished and is cloaked there: enemy eyes, radar
-- and targeting cannot see it.  It rises (and uncloaks) when
--     * an enemy worth burrowing for (metal cost >= burrow_mincost, so scouts and raiders are ignored)
--       comes inside burrow_trigger elmos AND is in the tower's line of sight,
--     * it takes damage (splash, or anything that found it anyway),
--     * an enemy Tympan ear (customParams.hear) listens within hearing distance, or
--     * its owner orders it to stay up (the "Burrow" mode button).
-- It goes back down burrow_hold seconds after the last trigger.  While it is not fully risen its
-- script refuses to aim, so it cannot fire from underground.
--
-- The unit script reads the rules param "vb_burrow" (1 = go under, 0 = come up) and animates; this
-- gadget owns the state and the cloak.  Lobby option vb_burrow = 0 switches the whole thing off
-- (the towers then simply stand up all the time).
--
--   game/LuaRules/Gadgets/vb_burrow.lua

function gadget:GetInfo()
	return {
		name = "Voidborn Burrow", desc = "Tier 2 defences hide underground and rise to ambush",
		author = "goddot info@bitopsy.com", date = "2026", license = "GPL", layer = 2, enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then return end

local FPS = 30
local MO = Spring.GetModOptions() or {}
local ON = MO.vb_burrow ~= "0"
local HEAR_ON = MO.hear_cloak ~= "0"
-- DEFAULT: towers AMBUSH: they sink when finished and rise by themselves when an enemy comes close.  The "Stay up" button
-- (or the lobby option vb_burrow_default = up) keeps a tower raised and firing like any other defence.
local DEFAULT_PIN = MO.vb_burrow_default == "up"
local CMD_BURROW = 35010
local CLOAK_LEVEL = 3            -- free, and no decloaking by the engine (same as vb_cloak.lua)
local CHECK = 6                  -- frames between scans (5 times a second)
local SINK_FRAMES = 42           -- the sink animation; the cloak engages when it ends
local RISE_FRAMES = 32           -- the rise animation; the script allows aiming when it ends
local HEARD_LOCKOUT = 5 * FPS
local RETAIN = 1.12              -- once up, enemies count out to trigger * RETAIN (no flicker at the edge)

local burrower = {}              -- unitDefID -> { trigger, hold (frames), mincost }
local hearRange, maxHear = {}, 0
local B = {}                     -- unitID -> { state = "down"|"sinking"|"rising"|"up", t, seen, pin, hit }
local heardUntil = {}
local gaiaAlly

local function Say(teamID, msg) Spring.SendMessageToTeam(teamID, "[VB] " .. msg) end

local function Hide(uid)
	Spring.SetUnitCloak(uid, CLOAK_LEVEL, 0)
end

local function Reveal(uid)
	Spring.SetUnitCloak(uid, 0)
	Spring.SetUnitCloak(uid, false)
end

local function SetMode(uid, pin)
	local i = Spring.FindUnitCmdDesc(uid, CMD_BURROW)
	if i then Spring.EditUnitCmdDesc(uid, i, { params = { pin and "1" or "0", "Burrow", "Stay up" } }) end
end

local function Raise(uid, frame)
	local b = B[uid]
	if not b then return end
	b.seen = frame
	if b.state == "down" or b.state == "sinking" then
		Reveal(uid)
		Spring.SetUnitRulesParam(uid, "vb_burrow", 0, { public = true })
		b.state, b.t = "rising", frame + RISE_FRAMES
	end
end

local function Sink(uid, frame)
	local b = B[uid]
	Spring.SetUnitRulesParam(uid, "vb_burrow", 1, { public = true })
	b.state, b.t = "sinking", frame + SINK_FRAMES
end

-- is an enemy that is worth rising for inside `radius` of this tower (and seen by it)?
local function WeaponReach(uid)
	local reach = 0
	local ud = UnitDefs[Spring.GetUnitDefID(uid)]
	for i = 1, ud and ud.weapons and #ud.weapons or 0 do
		local r = Spring.GetUnitWeaponState(uid, i, "range")
		if r and r > reach then reach = r end
	end
	return reach
end

local function Threat(uid, d, radius)
	local x, y, z = Spring.GetUnitPosition(uid)
	if not x then return false end
	local reach = WeaponReach(uid)
	if reach > radius then radius = reach end
	local ally = Spring.GetUnitAllyTeam(uid)
	for _, o in ipairs(Spring.GetUnitsInSphere(x, y, z, radius)) do
		local oa = Spring.GetUnitAllyTeam(o)
		if oa ~= ally and oa ~= gaiaAlly then
			-- an enemy inside the tower's own weapon range is always a reason to rise: a tower that stays down there never shoots
			local ox, oy, oz = Spring.GetUnitPosition(o)
			if ox and (ox - x) ^ 2 + (oy - y) ^ 2 + (oz - z) ^ 2 <= reach * reach then return true end
			local od = UnitDefs[Spring.GetUnitDefID(o)]
			if od and od.metalCost >= d.mincost and (Spring.IsUnitInLos(o, ally) or Spring.IsUnitInRadar(o, ally)) then return true end
		end
	end
	return false
end

-- the ears of the Tympan Conclave also find burrowed things (same rule as the cloak gadget)
local function Heard(uid)
	if not HEAR_ON or maxHear <= 0 then return false end
	local x, y, z = Spring.GetUnitPosition(uid)
	if not x then return false end
	local team = Spring.GetUnitTeam(uid)
	for _, other in ipairs(Spring.GetUnitsInSphere(x, y, z, maxHear)) do
		local r = hearRange[Spring.GetUnitDefID(other)]
		if r and not Spring.AreTeamsAllied(Spring.GetUnitTeam(other), team) then
			local ox, oy, oz = Spring.GetUnitPosition(other)
			if ox and (ox - x) ^ 2 + (oy - y) ^ 2 + (oz - z) ^ 2 <= r * r then return true end
		end
	end
	return false
end

function gadget:Initialize()
	-- published for the faction guide widget (vb_faction_primer.lua), so the numbers it shows are the numbers used here
	if Spring.SetGameRulesParam then Spring.SetGameRulesParam("vb_fx_burrow_on", ON and 1 or 0, { public = true }) end
	if Spring.SetGameRulesParam then Spring.SetGameRulesParam("vb_fx_burrow_pinned", DEFAULT_PIN and 1 or 0, { public = true }) end
	gaiaAlly = select(6, Spring.GetTeamInfo(Spring.GetGaiaTeamID()))
	for defID, ud in pairs(UnitDefs) do
		local cp = ud.customParams or {}
		if cp.burrow == "1" then
			burrower[defID] = {
				trigger = tonumber(cp.burrow_trigger) or 700,
				hold = (tonumber(cp.burrow_hold) or 10) * FPS,
				mincost = tonumber(cp.burrow_mincost) or 60,
			}
		end
		local hear = tonumber(cp.hear)
		if hear and hear > 0 then hearRange[defID] = hear; if hear > maxHear then maxHear = hear end end
	end
	for _, uid in ipairs(Spring.GetAllUnits()) do
		local defID = Spring.GetUnitDefID(uid)
		gadget:UnitCreated(uid, defID)
		if not Spring.GetUnitIsBeingBuilt(uid) then gadget:UnitFinished(uid, defID) end
	end
end

function gadget:UnitCreated(uid, defID)
	if not burrower[defID] then return end
	-- the engine's own Cloak button goes: the tower manages its own cover
	local i = Spring.FindUnitCmdDesc(uid, CMD.CLOAK)
	if i then Spring.RemoveUnitCmdDesc(uid, i) end
	if Spring.FindUnitCmdDesc(uid, CMD_BURROW) then return end
	Spring.InsertUnitCmdDesc(uid, {
		id = CMD_BURROW, type = CMDTYPE.ICON_MODE, name = "Burrow", action = "vbburrow",
		queueing = false, hidden = false,
		tooltip = "Burrow: hides underground and rises when an enemy comes close. Stay up: keeps the tower raised",
		params = { "0", "Burrow", "Stay up" },
	})
end

function gadget:UnitFinished(uid, defID)
	if not ON or not burrower[defID] or B[uid] then return end
	local frame = Spring.GetGameFrame()
	B[uid] = { state = "up", t = frame, seen = frame - burrower[defID].hold, pin = DEFAULT_PIN, hit = -1e9 }
	SetMode(uid, DEFAULT_PIN)
	if not DEFAULT_PIN then Sink(uid, frame) end
end

function gadget:UnitDestroyed(uid) B[uid] = nil; heardUntil[uid] = nil end

function gadget:UnitTaken(uid)
	if B[uid] then Raise(uid, Spring.GetGameFrame()) end
end

function gadget:UnitDamaged(uid, defID, teamID, damage)
	local b = B[uid]
	if not b or damage <= 0 then return end
	local frame = Spring.GetGameFrame()
	b.hit = frame
	Raise(uid, frame)            -- found: show yourself and fight
end

function gadget:AllowCommand(uid, defID, teamID, cmdID, params)
	if cmdID ~= CMD_BURROW then return true end
	if not burrower[defID] then return false end
	local pin = params and tonumber(params[1]) == 1
	local b = B[uid]
	if b then
		b.pin = pin
		if pin then Raise(uid, Spring.GetGameFrame()) end
	end
	SetMode(uid, pin)
	return false
end

function gadget:GameFrame(frame)
	if not ON or frame % CHECK ~= 0 then return end
	for uid, b in pairs(B) do
		if not Spring.ValidUnitID(uid) or Spring.GetUnitIsDead(uid) then
			B[uid] = nil
		else
			local d = burrower[Spring.GetUnitDefID(uid)]
			local st = b.state
			if st == "down" then
				if Heard(uid) then
					heardUntil[uid] = frame + HEARD_LOCKOUT
					Say(Spring.GetUnitTeam(uid), "Burrow: heard by an enemy ear")
					Raise(uid, frame)
				elseif Threat(uid, d, d.trigger) then
					Raise(uid, frame)
				end
			elseif st == "sinking" then
				if Threat(uid, d, d.trigger) or Heard(uid) then
					Raise(uid, frame)
				elseif frame >= b.t then
					Hide(uid); b.state = "down"
				end
			elseif st == "rising" then
				if frame >= b.t then b.state = "up"; b.seen = frame end
			else -- "up"
				if b.pin or frame - b.hit < d.hold or Threat(uid, d, d.trigger * RETAIN) then
					b.seen = frame
				elseif Heard(uid) then
					heardUntil[uid] = frame + HEARD_LOCKOUT
					b.seen = frame
				elseif (heardUntil[uid] and frame < heardUntil[uid]) then
					b.seen = frame
				elseif frame - b.seen >= d.hold then
					Sink(uid, frame)
				end
			end
		end
	end
end

GG.VBBurrow = { State = function(uid) local b = B[uid]; return b and b.state end, IsHidden = function(uid) local b = B[uid]; return b ~= nil and b.state == "down" end }
function gadget:Shutdown() GG.VBBurrow = nil end
