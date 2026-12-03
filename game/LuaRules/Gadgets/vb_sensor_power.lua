-- Voidborn: radar and jammer buildings cost energy while they are on.
--
--   * every finished radar / jammer structure that is ACTIVE (on/off button) pays 20 E/s  (SENSOR_COST below)
--   * when the team cannot pay, the sensor is switched OFF (radar / jammer radius drops to 0, so the enemy
--     radar no longer sees through it and your own radar goes blind) and it is switched back ON by itself
--     once the team has some energy again.  A sensor YOU switched off stays off.
--   * publishes the unit rules param "vb_sensor_on" (1 = working, 0 = off or starved) for the sensor zone widget
--
-- If your unitdefs ALSO set energyUpkeep on these buildings, you are charged twice: remove it from the unitdefs
-- (this gadget is the only thing that should charge for them).
--
--   game/LuaRules/Gadgets/vb_sensor_power.lua

function gadget:GetInfo()
	return {
		name = "Voidborn Sensor Power", desc = "Radar and jammer cost 20 E/s while active and shut down when energy runs out",
		author = "Voidborn", date = "2026", license = "GPL", layer = 2, enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then return end

local SENSOR_COST = 20          -- energy per second, per radar / jammer building
local FPS         = 30
local TICK        = 6           -- frames between charges (charged in bigger, less frequent chunks)
local RESUME_SECS = 5           -- a starved sensor restarts when its team has this many seconds of its upkeep in stock

local sensors = {}              -- unitID -> { team, starved, hasOnOff, base = { radar, jam }, shown }
local isSensorDef = {}          -- unitDefID -> true

local function IsSensorDef(ud)
	local cp = ud.customParams
	if cp and cp.iscommander == "true" then return false end      -- the commander's built-in radar is not a sensor building
	if ud.canMove then return false end
	local kind = cp and cp.kind
	if not (ud.isBuilding or kind == "radar" or kind == "jammer") then return false end
	return (ud.radarRadius or 0) > 0 or (ud.jammerRadius or 0) > 0 or kind == "radar" or kind == "jammer"
end

local function Publish(uid, s, on)
	if s.shown ~= on then
		s.shown = on
		Spring.SetUnitRulesParam(uid, "vb_sensor_on", on and 1 or 0, { allied = true })
	end
end

-- switch a sensor on / off.  Normal route: the engine's on/off command (the engine then zeroes the radius itself).
-- Fallback for a unitdef without an on/off button: zero / restore the sensor radii directly.
local function Apply(uid, s, on)
	if s.hasOnOff then
		Spring.GiveOrderToUnit(uid, CMD.ONOFF, { on and 1 or 0 }, 0)
	else
		if on then
			if s.base.radar then Spring.SetUnitSensorRadius(uid, "radar", s.base.radar) end
			if s.base.jam   then Spring.SetUnitSensorRadius(uid, "radarJammer", s.base.jam) end
		else
			s.base.radar = (Spring.GetUnitSensorRadius(uid, "radar") or 0) > 0 and Spring.GetUnitSensorRadius(uid, "radar") or s.base.radar
			s.base.jam   = (Spring.GetUnitSensorRadius(uid, "radarJammer") or 0) > 0 and Spring.GetUnitSensorRadius(uid, "radarJammer") or s.base.jam
			Spring.SetUnitSensorRadius(uid, "radar", 0)
			Spring.SetUnitSensorRadius(uid, "radarJammer", 0)
		end
	end
end

function gadget:Initialize()
	for defID, ud in pairs(UnitDefs) do
		if IsSensorDef(ud) then isSensorDef[defID] = true end
	end
	if next(isSensorDef) == nil then gadgetHandler:RemoveGadget(self) return end
	for _, uid in ipairs(Spring.GetAllUnits()) do
		if isSensorDef[Spring.GetUnitDefID(uid)] and not Spring.GetUnitIsBeingBuilt(uid) then
			gadget:UnitFinished(uid, Spring.GetUnitDefID(uid), Spring.GetUnitTeam(uid))
		end
	end
end

function gadget:UnitFinished(uid, defID, teamID)
	if not isSensorDef[defID] then return end
	local s = {
		team = teamID, starved = false, shown = nil,
		hasOnOff = Spring.FindUnitCmdDesc(uid, CMD.ONOFF) ~= nil,
		base = {},
	}
	local r  = Spring.GetUnitSensorRadius(uid, "radar") or 0
	local jr = Spring.GetUnitSensorRadius(uid, "radarJammer") or 0
	if r  > 0 then s.base.radar = r end
	if jr > 0 then s.base.jam = jr end
	sensors[uid] = s
	Publish(uid, s, Spring.GetUnitIsActive(uid) and true or false)
end

function gadget:UnitDestroyed(uid) sensors[uid] = nil end
function gadget:UnitTaken(uid)     sensors[uid] = nil end
function gadget:UnitGiven(uid, defID, newTeam)
	local s = sensors[uid]
	if s then s.team = newTeam end
end

local amount = SENSOR_COST * TICK / FPS

function gadget:GameFrame(frame)
	if frame % TICK ~= 0 then return end

	local avail = {}                                   -- teamID -> energy still free this tick
	for uid, s in pairs(sensors) do
		if not Spring.ValidUnitID(uid) then
			sensors[uid] = nil
		else
			local team = s.team
			if avail[team] == nil then avail[team] = Spring.GetTeamResources(team, "energy") or 0 end
			local active = Spring.GetUnitIsActive(uid)
			if not s.hasOnOff then active = not s.starved end   -- without a button the unit is "on" unless we starved it

			if s.starved then
				-- stopped for lack of energy: restart once there is some in stock, never more than the team can carry
				local need = amount * RESUME_SECS * FPS / TICK
				if avail[team] >= need then
					avail[team] = avail[team] - need
					s.starved = false
					Apply(uid, s, true)
					Publish(uid, s, true)
				else
					if active and s.hasOnOff then Apply(uid, s, false) end    -- the player pressed "on" while we are broke
					Publish(uid, s, false)
				end
			elseif active then
				if avail[team] >= amount and Spring.UseUnitResource(uid, "e", amount) ~= false then
					avail[team] = avail[team] - amount
					Publish(uid, s, true)
				else
					s.starved = true
					Apply(uid, s, false)
					Publish(uid, s, false)
				end
			else
				Publish(uid, s, false)                  -- switched off by the player: free, and dark
			end
		end
	end
end

-- for /vbsensorcheck
GG.VBSensorPower = { Starved = function(uid) local s = sensors[uid]; return s and s.starved or false end, Cost = SENSOR_COST }
function gadget:Shutdown() GG.VBSensorPower = nil end
