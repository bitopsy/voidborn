-- Voidborn: sensor / jammer / burrow diagnostic.  Type /vbsensorcheck (sent by vb_sensor_zones.lua).
-- For your jammers: live radius, active?, and for every one of YOUR units inside it, whether each enemy ally team
--   sees it in LOS, sees it on radar, or only covers it with radar and is blanked (= jamming works).
-- For your burrowing towers: state, LOS, weapon reach, and the enemies in reach.
function gadget:GetInfo()
	return { name = "Voidborn Sensor Check", desc = "/vbsensorcheck: reports whether jammers jam and why towers do not fire",
		author = "Voidborn", date = "2026", license = "GPL", layer = 99, enabled = true }
end
if not gadgetHandler:IsSyncedCode() then return end

local function Say(team, msg) Spring.SendMessageToTeam(team, "[VB check] " .. msg) end
local function Dist2D(a, b, c, d) return math.sqrt((a - c) ^ 2 + (b - d) ^ 2) end

local function Report(teamID)
	local ally = select(6, Spring.GetTeamInfo(teamID, false))
	local gaia = select(6, Spring.GetTeamInfo(Spring.GetGaiaTeamID(), false))
	local enemies = {}
	for _, a in ipairs(Spring.GetAllyTeamList()) do if a ~= ally and a ~= gaia then enemies[#enemies + 1] = a end end

	local mine, radars = {}, {}
	for _, u in ipairs(Spring.GetAllUnits()) do
		local at = Spring.GetUnitAllyTeam(u)
		if at == ally then mine[#mine + 1] = u end
		local rr = Spring.GetUnitSensorRadius(u, "radar") or 0
		if at ~= ally and at ~= gaia and rr > 0 then
			local x, _, z = Spring.GetUnitPosition(u); radars[#radars + 1] = { at = at, x = x, z = z, r = rr }
		end
	end

	local nJam = 0
	for _, j in ipairs(mine) do
		local jr = Spring.GetUnitSensorRadius(j, "radarJammer") or 0
		local ud = UnitDefs[Spring.GetUnitDefID(j)]
		local defJr = ud and (ud.jammerRadius or 0) or 0
		if defJr > 0 or jr > 0 then
			nJam = nJam + 1
			local jx, _, jz = Spring.GetUnitPosition(j)
			local active = Spring.GetUnitIsActive(j)
			local msg = string.format("jammer %s #%d: def radius %d, live radius %d, active=%s, building=%s, powered=%s, starved=%s",
				ud.name, j, defJr, jr, tostring(active), tostring(Spring.GetUnitIsBeingBuilt(j)),
				tostring(Spring.GetUnitRulesParam(j, "vb_sensor_on")), tostring(GG.VBSensorPower and GG.VBSensorPower.Starved(j)))
			if jr <= 0 then
				msg = msg .. "  -> NOT JAMMING (live radius 0: switched off, unfinished or out of energy)"
				Say(teamID, msg)
			else
				Say(teamID, msg)
				for _, e in ipairs(enemies) do
					local covered, blanked, leaked, seen = 0, 0, 0, 0
					for _, u in ipairs(mine) do
						local x, _, z = Spring.GetUnitPosition(u)
						if x and Dist2D(x, z, jx, jz) <= jr then
							if Spring.IsUnitInLos(u, e) then seen = seen + 1
							else
								local cov = false
								for _, r in ipairs(radars) do
									if r.at == e and Dist2D(x, z, r.x, r.z) <= r.r then cov = true break end
								end
								if cov then
									covered = covered + 1
									if Spring.IsUnitInRadar(u, e) then leaked = leaked + 1 else blanked = blanked + 1 end
								end
							end
						end
					end
					Say(teamID, string.format("   vs enemy ally %d: %d in enemy LOS (jam cannot hide these), %d under enemy radar -> %d blanked, %d LEAKING%s",
						e, seen, covered, blanked, leaked, leaked > 0 and "  <-- jammer not working for these" or ""))
				end
			end
		end
	end
	if nJam == 0 then Say(teamID, "no jammers on your side (no unit has jammerRadius > 0)") end

	for _, t in ipairs(mine) do
		local ud = UnitDefs[Spring.GetUnitDefID(t)]
		if ud and ud.customParams and ud.customParams.burrow == "1" then
			local x, y, z = Spring.GetUnitPosition(t)
			local reach = 0
			for i = 1, #(ud.weapons or {}) do reach = math.max(reach, Spring.GetUnitWeaponState(t, i, "range") or 0) end
			local los = Spring.GetUnitSensorRadius(t, "los") or 0
			local inReach, inReachSeen = 0, 0
			for _, o in ipairs(Spring.GetUnitsInSphere(x, y, z, reach)) do
				local oa = Spring.GetUnitAllyTeam(o)
				if oa ~= ally and oa ~= gaia then
					inReach = inReach + 1
					if Spring.IsUnitInLos(o, ally) or Spring.IsUnitInRadar(o, ally) then inReachSeen = inReachSeen + 1 end
				end
			end
			local state = GG.VBBurrow and GG.VBBurrow.State and GG.VBBurrow.State(t) or "?"
			Say(teamID, string.format("tower %s #%d: state=%s rulesparam=%s cloaked=%s weaponRange=%d los=%d trigger=%s mincost=%s enemies in range=%d (visible %d)%s",
				ud.name, t, tostring(state), tostring(Spring.GetUnitRulesParam(t, "vb_burrow")), tostring(Spring.GetUnitIsCloaked(t)),
				reach, los, tostring(ud.customParams.burrow_trigger or "700"), tostring(ud.customParams.burrow_mincost or "60"), inReach, inReachSeen,
				(reach <= 0) and "  <-- NO WEAPON RANGE: weapon missing/zero range in its weapondef" or ""))
		end
	end
end

function gadget:RecvLuaMsg(msg, playerID)
	if msg ~= "vbsensorcheck" then return end
	local _, _, _, teamID = Spring.GetPlayerInfo(playerID, false)
	if teamID then Report(teamID) end
	return true
end
