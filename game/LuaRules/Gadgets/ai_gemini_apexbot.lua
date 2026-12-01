function gadget:GetInfo()
	return {
		name    = "gemini",
		desc    = "Adaptive tactical, economic, and ecological skirmish AI for Voidborn",
		author  = "AI Collaborator",
		date    = "2026",
		license = "GPL",
		layer   = 1,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then return false end

--------------------------------------------------------------------------------
-- Engine & Voidborn Constants
--------------------------------------------------------------------------------
local CMD_MOVE    = CMD.MOVE
local CMD_FIGHT   = CMD.FIGHT
local CMD_ATTACK  = CMD.ATTACK
local CMD_GUARD   = CMD.GUARD
local CMD_RECLAIM = CMD.RECLAIM
local CMD_PATROL  = CMD.PATROL
local CMD_UPGRADE = 34920 -- Toggle T1->T2 and T2->T3 factory upgrade (vb_factory_upgrade.lua)

local spGetTeamUnits          = Spring.GetTeamUnits
local spGetUnitDefID          = Spring.GetUnitDefID
local spGetUnitTeam           = Spring.GetUnitTeam
local spGetUnitPosition       = Spring.GetUnitPosition
local spGetUnitHealth         = Spring.GetUnitHealth
local spGetUnitCommandCount   = Spring.GetUnitCommandCount
local spGetUnitCommands       = Spring.GetUnitCommands
local spGetFactoryCmdCount    = Spring.GetFactoryCommandCount
local spGetUnitRulesParam     = Spring.GetUnitRulesParam
local spGetTeamUnitDefCount   = Spring.GetTeamUnitDefCount
local spGetTeamResources      = Spring.GetTeamResources
local spGetUnitsInCylinder    = Spring.GetUnitsInCylinder
local spGetAllFeatures        = Spring.GetAllFeatures
local spGetFeatureDefID       = Spring.GetFeatureDefID
local spGetFeaturePosition    = Spring.GetFeaturePosition
local spGetFeatureRulesParam  = Spring.GetFeatureRulesParam
local spGetGroundHeight       = Spring.GetGroundHeight
local spGetGroundNormal       = Spring.GetGroundNormal
local spTestBuildOrder        = Spring.TestBuildOrder
local spGiveOrderToUnit       = Spring.GiveOrderToUnit

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local sqrt, sin, cos, pi, random = math.sqrt, math.sin, math.cos, math.pi, math.random

local MAP_X, MAP_Z = Game.mapSizeX, Game.mapSizeZ
local THREAT_CELL  = 512
local GRID_W       = max(1, ceil(MAP_X / THREAT_CELL))
local GRID_H       = max(1, ceil(MAP_Z / THREAT_CELL))

local COMBAT_KINDS = {
	scout = true,
	raider = true, assault = true, art = true, support = true, heavy = true,
	raider2 = true, assault2 = true, art2 = true, support2 = true, heavy2 = true,
	heavy3 = true,
}
local FAC_KINDS     = { fac = true, fac2 = true, fac3 = true }
local SUPPORT_KINDS = { support = true, support2 = true }
local BUILDER_KINDS = { com = true, con = true }

-- Skill tuning (1 = Easy, 2 = Medium, 3 = Hard/Adaptive)
local SKILL_CFG = {
	[1] = { t2Frame = 16500, t3Frame = 32000, microInterval = 24, macroInterval = 45, aggression = 0.75 },
	[2] = { t2Frame = 10500, t3Frame = 22000, microInterval = 15, macroInterval = 30, aggression = 1.00 },
	[3] = { t2Frame = 6800,  t3Frame = 16500, microInterval = 10, macroInterval = 24, aggression = 1.25 },
}

--------------------------------------------------------------------------------
-- State Tables
--------------------------------------------------------------------------------
local bots          = {} -- teamID -> bot state
local spots         = {} -- metal spot list: { id, x, y, z, claimedUntil }
local mushrooms     = {} -- cached vb_graymatter patches: { fid, x, y, z, energy, cap, growth }
local defsByFaction = {} -- faction -> kind -> defID
local kindOf        = {} -- defID -> kind
local facOf         = {} -- defID -> faction
local unitStats     = {} -- defID -> { range, dps, speed, hp, metal, energy, role, canReclaim, canAssist, upgMetal, upgEnergy, upgSecs }
local graymatterDefID = nil

--------------------------------------------------------------------------------
-- Math & Spatial Helpers
--------------------------------------------------------------------------------
local function Dist2(ax, az, bx, bz)
	local dx, dz = ax - bx, az - bz
	return dx * dx + dz * dz
end

local function Dist(ax, az, bx, bz)
	return sqrt(Dist2(ax, az, bx, bz))
end

local function Clamp(v, lo, hi)
	if v < lo then return lo elseif v > hi then return hi end
	return v
end

local function CmdCount(u)
	local c = spGetUnitCommandCount and spGetUnitCommandCount(u) or spGetUnitCommands(u, 0)
	if type(c) == "table" then c = #c end
	return c or 0
end

local function IsIdle(u)
	return CmdCount(u) == 0
end

local function IsFinished(u)
	local hp, maxHp, _, _, build = spGetUnitHealth(u)
	return hp and maxHp and maxHp > 0 and (not build or build >= 1)
end

--------------------------------------------------------------------------------
-- Unit & Weapon Introspection (mirrors vb_cost.h.lua & vb_factory_upgrade.lua)
--------------------------------------------------------------------------------
local function ComputeWeaponStats(ud)
	local arm = (Game and Game.armorTypes and Game.armorTypes.default) or 0
	local maxRange, totalDps = 0, 0
	for _, w in ipairs(ud.weapons or {}) do
		local wd = w.weaponDef and WeaponDefs[w.weaponDef]
		if wd then
			maxRange = max(maxRange, wd.range or 0)
			local dmg = (wd.damages and (wd.damages[arm] or wd.damages[0] or wd.damages[1])) or 0
			local volley = dmg * (wd.salvoSize or 1) * (wd.projectiles or 1)
			local reload = max(0.1, wd.reload or 1)
			totalDps = totalDps + (volley / reload)
		end
	end
	return maxRange, totalDps
end

local function BuildUnitCatalog()
	if FeatureDefNames and FeatureDefNames["vb_graymatter"] then
		graymatterDefID = FeatureDefNames["vb_graymatter"].id
	end
	for id, ud in pairs(UnitDefs) do
		if type(id) == "number" then
			local cp = ud.customParams or {}
			if cp.faction and cp.kind then
				defsByFaction[cp.faction] = defsByFaction[cp.faction] or {}
				defsByFaction[cp.faction][cp.kind] = id
				kindOf[id] = cp.kind
				facOf[id] = cp.faction
			end
			local range, dps = ComputeWeaponStats(ud)
			unitStats[id] = {
				range      = range,
				dps        = dps,
				speed      = ud.speed or 0,
				hp         = ud.health or 100,
				metal      = ud.metalCost or 0,
				energy     = ud.energyCost or 0,
				kind       = cp.kind or "unknown",
				canReclaim = ud.canReclaim or false,
				canAssist  = ud.canAssist or false,
				upgMetal   = tonumber(cp.upgrade_metal) or 2000,
				upgEnergy  = tonumber(cp.upgrade_energy) or 2800,
				upgSecs    = tonumber(cp.upgrade_seconds) or 45,
			}
		end
	end
end

--------------------------------------------------------------------------------
-- Map Metal Spot Clustering
--------------------------------------------------------------------------------
local function ScanMetalSpots()
	spots = {}
	local cw, ch = floor(MAP_X / 16), floor(MAP_Z / 16)
	local seen = {}
	for cx = 0, cw - 1 do
		for cz = 0, ch - 1 do
			local key = cx * 4096 + cz
			if not seen[key] and Spring.GetMetalAmount(cx, cz) > 0 then
				local stack, sx, sz, n = { { cx, cz } }, 0, 0, 0
				seen[key] = true
				while #stack > 0 do
					local c = table.remove(stack)
					sx, sz, n = sx + c[1], sz + c[2], n + 1
					for dx = -1, 1 do
						for dz = -1, 1 do
							local nx, nz = c[1] + dx, c[2] + dz
							local k2 = nx * 4096 + nz
							if nx >= 0 and nz >= 0 and nx < cw and nz < ch and not seen[k2] and Spring.GetMetalAmount(nx, nz) > 0 then
								seen[k2] = true
								stack[#stack + 1] = { nx, nz }
							end
						end
					end
				end
				local wx, wz = (sx / n) * 16 + 8, (sz / n) * 16 + 8
				spots[#spots + 1] = {
					id = #spots + 1,
					x = wx,
					y = spGetGroundHeight(wx, wz),
					z = wz,
					claimedUntil = 0,
				}
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Threat Grid & Mushroom Ecology Scanning
--------------------------------------------------------------------------------
local function CellIndex(x, z)
	local gx = Clamp(floor(x / THREAT_CELL) + 1, 1, GRID_W)
	local gz = Clamp(floor(z / THREAT_CELL) + 1, 1, GRID_H)
	return (gz - 1) * GRID_W + gx
end

local function RefreshWorldIntel(bot)
	-- 1. Reset threat & enemy composition profile
	local threat = {}
	local comp = { raider = 0, assault = 0, art = 0, heavy = 0, defense = 0, totalPower = 0 }
	local enemyBases = {}

	for _, t in ipairs(Spring.GetTeamList()) do
		local _, _, dead, _, _, ally = Spring.GetTeamInfo(t, false)
		if ally ~= bot.ally and not dead then
			for _, u in ipairs(spGetTeamUnits(t)) do
				local ux, _, uz = spGetUnitPosition(u)
				if ux then
					local defID = spGetUnitDefID(u)
					local st = unitStats[defID]
					local k = kindOf[defID] or ""
					local power = st and (st.metal + st.dps * 2.5) or 100
					local idx = CellIndex(ux, uz)
					threat[idx] = (threat[idx] or 0) + power
					comp.totalPower = comp.totalPower + power

					if k:find("raider") or k == "scout" then comp.raider = comp.raider + power
					elseif k:find("art") then comp.art = comp.art + power
					elseif k:find("heavy") then comp.heavy = comp.heavy + power
					elseif k:find("def") then comp.defense = comp.defense + power
					elseif k:find("assault") then comp.assault = comp.assault + power end

					if FAC_KINDS[k] or k == "com" or k == "mex" then
						enemyBases[#enemyBases + 1] = { x = ux, z = uz, priority = FAC_KINDS[k] and 3 or (k == "com" and 4 or 1) }
					end
				end
			end
		end
	end

	bot.threat = threat
	bot.enemyComp = comp
	if #enemyBases > 0 then
		-- Compute weighted centroid of enemy infrastructure for directional defense placement
		local sx, sz, sw = 0, 0, 0
		for _, eb in ipairs(enemyBases) do
			sx, sz, sw = sx + eb.x * eb.priority, sz + eb.z * eb.priority, sw + eb.priority
		end
		bot.enemyCenterX = sx / sw
		bot.enemyCenterZ = sz / sw
	end

	-- 2. Scan vb_graymatter mushrooms (vb_mushrooms.lua)
	mushrooms = {}
	if graymatterDefID then
		for _, fid in ipairs(spGetAllFeatures()) do
			if spGetFeatureDefID(fid) == graymatterDefID then
				local fx, fy, fz = spGetFeaturePosition(fid)
				if fx then
					local e = spGetFeatureRulesParam(fid, "vb_e") or 0
					local c = spGetFeatureRulesParam(fid, "vb_c") or 1
					local g = spGetFeatureRulesParam(fid, "vb_g") or 0
					if e > 15 then
						mushrooms[#mushrooms + 1] = {
							fid = fid, x = fx, y = fy, z = fz,
							energy = e, cap = c, growth = g,
						}
					end
				end
			end
		end
	end
end

local function GetThreatAt(bot, x, z)
	return (bot.threat and bot.threat[CellIndex(x, z)]) or 0
end

--------------------------------------------------------------------------------
-- Building Placement & Economy Helpers
--------------------------------------------------------------------------------
local function CountKind(bot, kind)
	local d = defsByFaction[bot.fac][kind]
	return d and spGetTeamUnitDefCount(bot.team, d) or 0
end

local function QueuedKind(bot, kind, f)
	local n = 0
	for i = #bot.builds, 1, -1 do
		local b = bot.builds[i]
		if f - b.frame > 900 then
			table.remove(bot.builds, i)
		elseif b.kind == kind then
			n = n + 1
		end
	end
	return n
end

local function TotalKind(bot, kind, f)
	return CountKind(bot, kind) + QueuedKind(bot, kind, f)
end

local function TotalFactories(bot, f)
	return TotalKind(bot, "fac", f) + CountKind(bot, "fac2") + CountKind(bot, "fac3")
end

local function FindBuildSpot(defID, ox, oz, rmin, rmax, tries)
	for _ = 1, tries or 48 do
		local a = random() * 2 * pi
		local r = rmin + random() * (rmax - rmin)
		local x, z = ox + cos(a) * r, oz + sin(a) * r
		if x > 96 and z > 96 and x < MAP_X - 96 and z < MAP_Z - 96 then
			local y = spGetGroundHeight(x, z)
			local _, ny = spGetGroundNormal(x, z)
			if y > 5 and ny and ny > 0.93 and spTestBuildOrder(defID, x, y, z, 0) >= 2 then
				return x, y, z
			end
		end
	end
	return nil
end

-- Place defenses between a target anchor (base or forward mex) and the enemy centroid
local function FindDirectionalDefenseSpot(bot, defID, ax, az, offsetDist)
	local ex = bot.enemyCenterX or (MAP_X * 0.5)
	local ez = bot.enemyCenterZ or (MAP_Z * 0.5)
	local dx, dz = ex - ax, ez - az
	local len = sqrt(dx * dx + dz * dz)
	if len < 1 then dx, dz = 1, 0 else dx, dz = dx / len, dz / len end
	local tx, tz = ax + dx * offsetDist, az + dz * offsetDist
	return FindBuildSpot(defID, tx, tz, 20, 180, 36)
end

local function FindBestMetalSpot(bot, builder, maxR, f)
	local mexDef = defsByFaction[bot.fac].mex
	local ux, _, uz = spGetUnitPosition(builder)
	local bestScore, bestSpot = -1e18, nil

	for _, s in ipairs(spots) do
		local distHome = Dist(s.x, s.z, bot.bx, bot.bz)
		if distHome <= maxR and s.claimedUntil < f then
			local threat = GetThreatAt(bot, s.x, s.z)
			if threat < 350 and s.y > 5 and spTestBuildOrder(mexDef, s.x, s.y, s.z, 0) >= 2 then
				-- Verify no unit is already sitting on the spot
				local near = spGetUnitsInCylinder(s.x, s.z, 44)
				if #near == 0 then
					local distBuilder = Dist(s.x, s.z, ux, uz)
					local score = -distBuilder - distHome * 0.45 - threat * 2.0
					if score > bestScore then
						bestScore, bestSpot = score, s
					end
				end
			end
		end
	end
	return bestSpot
end

-- Tanh-aware Mushroom Harvest Selection:
-- Let young patches (growth < 0.62) mature unless energy is low/stalling!
local function FindBestMushroom(bot, ux, uz, maxR, energyUrgent)
	local bestScore, bestMush = 0, nil
	for _, m in ipairs(mushrooms) do
		if energyUrgent or m.growth >= 0.62 or m.energy >= 140 then
			local d = Dist(ux, uz, m.x, m.z)
			if d <= maxR then
				local threat = GetThreatAt(bot, m.x, m.z)
				if threat < 220 then
					-- Favor high-energy mature patches nearby; penalize contested zones
					local maturityBonus = energyUrgent and 1.0 or (0.6 + m.growth)
					local score = (m.energy * maturityBonus) / (d + 90) - threat * 0.25
					if score > bestScore then
						bestScore, bestMush = score, m
					end
				end
			end
		end
	end
	return bestMush
end

local function IssueBuildOrder(bot, builder, kind, x, y, z, f)
	local defID = defsByFaction[bot.fac][kind]
	if not defID then return false end
	spGiveOrderToUnit(builder, -defID, { x, y, z, 0 }, {})
	bot.builds[#bot.builds + 1] = { kind = kind, frame = f }
	return true
end

--------------------------------------------------------------------------------
-- Macro Economy & Builder AI
--------------------------------------------------------------------------------
local function BuilderThink(bot, u, k, f, res)
	local F = defsByFaction[bot.fac]
	local ux, _, uz = spGetUnitPosition(u)
	if not ux then return end

	-- Commander survival check (protects against vb_commander_end.lua)
	if k == "com" then
		local hp, maxHp = spGetUnitHealth(u)
		if hp and maxHp and (hp / maxHp) < 0.55 and GetThreatAt(bot, ux, uz) > 50 then
			spGiveOrderToUnit(u, CMD_MOVE, { bot.bx, 0, bot.bz }, {})
			return
		end
	end

	-- 1. Assist an active T2 or T3 factory upgrade (exploits GG.VB_AssistMul in vb_factory_upgrade.lua)
	if k == "con" and bot.upgradingFac and Spring.ValidUnitID(bot.upgradingFac) then
		if GG.VB_FactoryBusy and GG.VB_FactoryBusy(bot.upgradingFac) then
			if res.m > 120 and res.e > 160 then
				spGiveOrderToUnit(u, CMD_GUARD, { bot.upgradingFac }, {})
				return
			end
		else
			bot.upgradingFac = nil
		end
	end

	local mexN   = TotalKind(bot, "mex", f)
	local solarN = TotalKind(bot, "solar", f)
	local heartN = TotalKind(bot, "heart", f)
	local expandR = 850 + f * 0.42
	local energyUrgent = (res.e < res.es * 0.28) or (res.netE < -5)
	local metalLow     = (res.m < res.ms * 0.22) or (res.netM < 1.5)

	-- 2. First Factory immediately
	if TotalFactories(bot, f) == 0 then
		local x, y, z = FindBuildSpot(F.fac, bot.bx + 180, bot.bz, 40, 260)
		if x and IssueBuildOrder(bot, u, "fac", x, y, z, f) then return end
	end

	-- 3. Emergency Energy via Mushroom Reclaim or Solar
	if energyUrgent then
		if unitStats[spGetUnitDefID(u)].canReclaim then
			local mush = FindBestMushroom(bot, ux, uz, 950, true)
			if mush then
				spGiveOrderToUnit(u, CMD_RECLAIM, { mush.x, mush.y, mush.z, 64 }, {})
				return
			end
		end
		if solarN < 24 then
			local x, y, z = FindBuildSpot(F.solar, bot.bx, bot.bz, 60, 440)
			if x and IssueBuildOrder(bot, u, "solar", x, y, z, f) then return end
		end
	end

	-- 4. Core Metal Expansion (keep 1-2 builders expanding continuously)
	local wantMex = 4 + floor(f / 1400)
	if mexN < wantMex or metalLow then
		local s = FindBestMetalSpot(bot, u, expandR, f)
		if s then
			s.claimedUntil = f + 1200
			if IssueBuildOrder(bot, u, "mex", s.x, s.y, s.z, f) then
				-- Also queue a directional light turret if this is a contested mid-map spot
				if Dist(s.x, s.z, bot.bx, bot.bz) > 750 and res.m > 220 and TotalKind(bot, "def1", f) < mexN then
					local dx, dy, dz = FindDirectionalDefenseSpot(bot, F.def1, s.x, s.z, 95)
					if dx then
						spGiveOrderToUnit(u, -F.def1, { dx, dy, dz, 0 }, { "shift" })
						bot.builds[#bot.builds + 1] = { kind = "def1", frame = f }
					end
				end
				return
			end
		end
	end

	-- 5. Harvest Mature Mushrooms (growth >= 62%) for high-efficiency energy spikes
	if res.e < res.es * 0.78 and unitStats[spGetUnitDefID(u)].canReclaim then
		local mush = FindBestMushroom(bot, ux, uz, 1100, false)
		if mush then
			spGiveOrderToUnit(u, CMD_RECLAIM, { mush.x, mush.y, mush.z, 72 }, {})
			return
		end
	end

	-- 6. Scaling Energy Infrastructure (Solar -> Heart)
	local wantSolar = min(22, 3 + mexN * 2)
	if solarN < wantSolar and res.m > 65 then
		local x, y, z = FindBuildSpot(F.solar, bot.bx, bot.bz, 60, 450)
		if x and IssueBuildOrder(bot, u, "solar", x, y, z, f) then return end
	end

	local wantHeart = (f > 18000 and 4) or (f > 9500 and 2) or (f > 5500 and 1) or 0
	if heartN < wantHeart and res.m > 420 then
		local x, y, z = FindBuildSpot(F.heart, bot.bx - 70, bot.bz, 70, 400)
		if x and IssueBuildOrder(bot, u, "heart", x, y, z, f) then return end
	end

	-- 7. Radar & Resource Storage (critical before T2/T3 upgrade reserves)
	if TotalKind(bot, "radar", f) < 1 and mexN >= 3 then
		local x, y, z = FindDirectionalDefenseSpot(bot, F.radar, bot.bx, bot.bz, 240)
		if x and IssueBuildOrder(bot, u, "radar", x, y, z, f) then return end
	end

	local wantStore = (f > 11000 and 2) or (mexN >= 5 and 1) or 0
	if TotalKind(bot, "store", f) < wantStore and res.m > 260 then
		local x, y, z = FindBuildSpot(F.store, bot.bx, bot.bz, 60, 360)
		if x and IssueBuildOrder(bot, u, "store", x, y, z, f) then return end
	end

	-- 8. Directional Perimeter & Choke Defenses
	local d1 = TotalKind(bot, "def1", f)
	if d1 < 2 + floor(mexN * 0.65) and res.m > 160 and f > 2800 then
		local x, y, z = FindDirectionalDefenseSpot(bot, F.def1, ux, uz, 120)
		if x and IssueBuildOrder(bot, u, "def1", x, y, z, f) then return end
	end

	local wantD2 = min(5, floor(f / 6000))
	if TotalKind(bot, "def2", f) < wantD2 and res.m > 650 then
		local x, y, z = FindDirectionalDefenseSpot(bot, F.def2, bot.bx, bot.bz, 340)
		if x and IssueBuildOrder(bot, u, "def2", x, y, z, f) then return end
	end

	-- 9. Secondary Factory before upgrading the first (prevents production freeze during T2 upgrade)
	local wantFac = (f > 15000 and mexN >= 9 and 3) or (mexN >= 5 and 2) or 1
	if TotalFactories(bot, f) < wantFac and res.m > 550 then
		local x, y, z = FindBuildSpot(F.fac, bot.bx + 220, bot.bz, 80, 340)
		if x and IssueBuildOrder(bot, u, "fac", x, y, z, f) then return end
	end

	-- 10. Default: Guard/Assist active factory to accelerate unit/upgrade buildTime
	for _, o in ipairs(spGetTeamUnits(bot.team)) do
		local ok = kindOf[spGetUnitDefID(o)]
		if FAC_KINDS[ok] then
			spGiveOrderToUnit(u, CMD_GUARD, { o }, {})
			return
		end
	end
end

--------------------------------------------------------------------------------
-- Factory Tech Upgrades (T1 -> T2 -> T3) & Counter-Composition Production
--------------------------------------------------------------------------------
local function TryUpgradeFactory(bot, fac, k, f, res)
	local F = defsByFaction[bot.fac]
	local cfg = SKILL_CFG[bot.skill] or SKILL_CFG[2]
	local defID = spGetUnitDefID(fac)
	local st = unitStats[defID]
	if not st then return false end

	-- Never toggle an already-upgrading factory (CMD_UPGRADE cancels on second press)
	if (GG.VB_FactoryBusy and GG.VB_FactoryBusy(fac)) or spGetUnitRulesParam(fac, "vbu") ~= nil then
		bot.upgradingFac = fac
		return true
	end

	if bot.upgradeCooldown and f - bot.upgradeCooldown < 450 then return false end

	local canT2 = (k == "fac"  and F.fac2 and CountKind(bot, "fac2") == 0 and CountKind(bot, "fac3") == 0 and f >= cfg.t2Frame)
	local canT3 = (k == "fac2" and F.fac3 and CountKind(bot, "fac3") == 0 and f >= cfg.t3Frame)
	if not (canT2 or canT3) then return false end

	-- Verify economy can sustain the per-second drain over upgrade_seconds without stalling
	local mRateNeeded = (st.upgMetal / max(1, st.upgSecs)) * 0.65
	local eRateNeeded = (st.upgEnergy / max(1, st.upgSecs)) * 0.65
	local mReserve    = st.upgMetal * 0.45
	local eReserve    = st.upgEnergy * 0.45

	if CountKind(bot, "mex") >= 5 and CountKind(bot, "con") >= 2
		and res.m >= mReserve and res.e >= eReserve
		and res.mi >= mRateNeeded and res.ei >= eRateNeeded then
		bot.upgradeCooldown = f
		bot.upgradingFac = fac
		spGiveOrderToUnit(fac, CMD_UPGRADE, {}, {})
		return true
	end
	return false
end

local function ChooseCounterUnit(bot, facKind, F, f, res)
	local comp = bot.enemyComp or { raider = 0, assault = 0, art = 0, heavy = 0, defense = 0, totalPower = 1 }
	local tot = max(1, comp.totalPower)
	local rShare = comp.raider / tot
	local hShare = (comp.heavy + comp.defense) / tot
	local aShare = comp.art / tot

	-- Tier 3 Heavy Unlock (fac3)
	if facKind == "fac3" and F.heavy3 and res.m > 1600 and CountKind(bot, "heavy3") < 3 then
		return F.heavy3
	end

	-- Tier 2 Counter-Weights (fac2)
	if facKind == "fac2" or facKind == "fac3" then
		local wRaider2  = 0.18 + aShare * 0.35 -- raiders flank enemy artillery
		local wAssault2 = 0.36 + rShare * 0.30 -- brawlers shred light raiders
		local wArt2     = 0.22 + hShare * 0.35 -- artillery breaks heavy/turret lines
		local wHeavy2   = (res.m > 900 and CountKind(bot, "heavy2") < 4) and (0.16 + rShare * 0.15) or 0
		local wSupport2 = (CountKind(bot, "support2") < 3) and 0.10 or 0

		local sum = wRaider2 + wAssault2 + wArt2 + wHeavy2 + wSupport2
		local roll = random() * sum
		local pick
		if roll < wRaider2 then pick = F.raider2
		elseif roll < wRaider2 + wAssault2 then pick = F.assault2
		elseif roll < wRaider2 + wAssault2 + wArt2 then pick = F.art2
		elseif roll < wRaider2 + wAssault2 + wArt2 + wHeavy2 then pick = F.heavy2
		else pick = F.support2 end

		if pick and res.m >= (unitStats[pick].metal * 0.55) then
			return pick
		end
	end

	-- Tier 1 Counter-Weights
	if f < 2700 and CountKind(bot, "scout") < 2 then
		return F.scout
	end

	local wRaider  = 0.24 + aShare * 0.35
	local wAssault = 0.40 + rShare * 0.30
	local wArt     = 0.20 + hShare * 0.35
	local wSupport = (CountKind(bot, "support") < 3 and f > 3600) and 0.10 or 0
	local wHeavy   = (f > 11000 and res.m > 1100 and CountKind(bot, "heavy") < 3) and 0.14 or 0

	local sum = wRaider + wAssault + wArt + wSupport + wHeavy
	local roll = random() * sum
	if roll < wRaider then return F.raider
	elseif roll < wRaider + wAssault then return F.assault
	elseif roll < wRaider + wAssault + wArt then return F.art
	elseif roll < wRaider + wAssault + wArt + wSupport then return F.support
	else return F.heavy or F.assault end
end

local function FactoryThink(bot, fac, k, f, res)
	if TryUpgradeFactory(bot, fac, k, f, res) then return end

	local q = spGetFactoryCmdCount(fac) or 0
	if type(q) == "table" then q = #q end
	if q >= 2 then return end

	local F = defsByFaction[bot.fac]
	local cons = CountKind(bot, "con")
	local wantCons = min(6, 2 + floor(f / 4800))
	if cons + QueuedKind(bot, "con", f) < wantCons and res.m > 85 then
		spGiveOrderToUnit(fac, -F.con, {}, {})
		bot.builds[#bot.builds + 1] = { kind = "con", frame = f }
		return
	end

	local defID = ChooseCounterUnit(bot, k, F, f, res)
	if defID then
		spGiveOrderToUnit(fac, -defID, {}, {})
	end
end

--------------------------------------------------------------------------------
-- Tactical Squad Micro: Focus-Fire, Range Kiting, Retreat & Raid Lanes
--------------------------------------------------------------------------------
local function FindBestTarget(enemies, ux, uz, searchR)
	local bestScore, bestID, bestDist = 0, nil, 1e9
	local r2 = searchR * searchR
	for _, e in ipairs(enemies) do
		local d2 = Dist2(ux, uz, e.x, e.z)
		if d2 <= r2 then
			local d = sqrt(d2)
			-- Prioritize low-HP targets, artillery, builders, and support
			local hpFactor = 1.75 - e.hpFrac
			local roleBonus = (e.kind:find("art") and 1.45)
				or (e.kind == "com" and 1.55)
				or (e.kind == "con" and 1.35)
				or (SUPPORT_KINDS[e.kind] and 1.30)
				or 1.0
			local score = (hpFactor * roleBonus * 300) / (d + 80)
			if score > bestScore then
				bestScore, bestID, bestDist = score, e.id, d
			end
		end
	end
	return bestID, bestDist
end

local function FindRaidTarget(bot, ux, uz)
	-- Raiders hunt undefended metal spots or exposed enemy mexes/builders
	local bestScore, bestPos = -1e9, nil
	for _, s in ipairs(spots) do
		local threat = GetThreatAt(bot, s.x, s.z)
		if threat > 0 and threat < 260 then
			local d = Dist(ux, uz, s.x, s.z)
			local score = 1200 - d - threat * 2.5
			if score > bestScore then
				bestScore, bestPos = score, { s.x, s.y, s.z }
			end
		end
	end
	if bestPos then return bestPos end
	-- Otherwise scout unvisited spots
	local pick = spots[random(#spots)]
	return pick and { pick.x, pick.y, pick.z } or nil
end

local function ArmyMicro(bot, f)
	local cfg = SKILL_CFG[bot.skill] or SKILL_CFG[2]
	local combatUnits, healers, anchorUnit = {}, {}, nil
	local bestAnchorScore = 0

	for _, u in ipairs(spGetTeamUnits(bot.team)) do
		if IsFinished(u) then
			local defID = spGetUnitDefID(u)
			local k = kindOf[defID]
			local ux, _, uz = spGetUnitPosition(u)
			if ux and COMBAT_KINDS[k] then
				local hp, maxHp = spGetUnitHealth(u)
				local st = unitStats[defID]
				local entry = {
					id = u, defID = defID, kind = k, x = ux, z = uz,
					hpFrac = (hp and maxHp and maxHp > 0) and (hp / maxHp) or 1,
					range = st and st.range or 200,
					metal = st and st.metal or 100,
				}
				if SUPPORT_KINDS[k] then
					healers[#healers + 1] = entry
				else
					combatUnits[#combatUnits + 1] = entry
					local anchorScore = entry.metal * entry.hpFrac
					if not k:find("art") and k ~= "scout" and anchorScore > bestAnchorScore then
						bestAnchorScore = anchorScore
						anchorUnit = entry
					end
				end
			end
		end
	end

	-- Collect visible/radar enemy units
	local enemies = {}
	for _, t in ipairs(Spring.GetTeamList()) do
		local _, _, dead, _, _, ally = Spring.GetTeamInfo(t, false)
		if ally ~= bot.ally and not dead then
			for _, eu in ipairs(spGetTeamUnits(t)) do
				local ex, _, ez = spGetUnitPosition(eu)
				if ex then
					local edef = spGetUnitDefID(eu)
					local hp, maxHp = spGetUnitHealth(eu)
					enemies[#enemies + 1] = {
						id = eu, x = ex, z = ez,
						kind = kindOf[edef] or "",
						hpFrac = (hp and maxHp and maxHp > 0) and (hp / maxHp) or 1,
					}
				end
			end
		end
	end

	-- 1. Support units escort the highest-value frontline combat unit (or retreat home)
	for _, h in ipairs(healers) do
		if anchorUnit then
			spGiveOrderToUnit(h.id, CMD_GUARD, { anchorUnit.id }, {})
		else
			spGiveOrderToUnit(h.id, CMD_MOVE, { bot.bx, 0, bot.bz }, {})
		end
	end

	-- Determine wave launch threshold
	local waveNeed = floor((5 + floor(f / 1600)) / cfg.aggression)
	local launchWave = (#combatUnits >= waveNeed) and (f - bot.lastAttack > 450)
	if launchWave then
		bot.lastAttack = f
		bot.wave = bot.wave + 1
	end

	-- Rally point between home base and enemy centroid
	local ex = bot.enemyCenterX or (MAP_X * 0.5)
	local ez = bot.enemyCenterZ or (MAP_Z * 0.5)
	local rx = bot.bx + (ex - bot.bx) * 0.28
	local rz = bot.bz + (ez - bot.bz) * 0.28

	-- 2. Individual & Squad Micro
	for _, u in ipairs(combatUnits) do
		-- A. Tactical Retreat for damaged non-scout units (denies free vb_graymatter to enemy)
		if u.hpFrac < 0.32 and u.kind ~= "scout" then
			local tx, tz = bot.bx, bot.bz
			if #healers > 0 then
				tx, tz = healers[1].x, healers[1].z
			end
			spGiveOrderToUnit(u.id, CMD_MOVE, { tx, 0, tz }, {})

		-- B. Scouts patrol metal spots to maintain map awareness
		elseif u.kind == "scout" then
			if IsIdle(u.id) and #spots > 0 then
				local s = spots[random(#spots)]
				spGiveOrderToUnit(u.id, CMD_PATROL, { s.x, s.y, s.z }, {})
			end

		-- C. Local Engagement: Kiting & Focus Fire
		else
			local targetID, targetDist = FindBestTarget(enemies, u.x, u.z, u.range + 280)
			if targetID then
				-- Ranged / Artillery Kiting: step back if enemy closes inside 62% of max weapon range
				if u.range >= 360 and targetDist < u.range * 0.62 then
					local tx, _, tz = spGetUnitPosition(targetID)
					if tx then
						local dx, dz = u.x - tx, u.z - tz
						local len = max(1, sqrt(dx * dx + dz * dz))
						local kx = Clamp(u.x + (dx / len) * 160, 64, MAP_X - 64)
						local kz = Clamp(u.z + (dz / len) * 160, 64, MAP_Z - 64)
						spGiveOrderToUnit(u.id, CMD_MOVE, { kx, 0, kz }, {})
					end
				else
					spGiveOrderToUnit(u.id, CMD_ATTACK, { targetID }, {})
				end

			-- D. Raider Harassment Lanes (hit weak flanks / exposed mexes)
			elseif (u.kind == "raider" or u.kind == "raider2") and IsIdle(u.id) then
				local raidPos = FindRaidTarget(bot, u.x, u.z)
				if raidPos then
					spGiveOrderToUnit(u.id, CMD_FIGHT, raidPos, {})
				end

			-- E. Main Army Advance or Rally
			elseif launchWave or (bot.wave > 0 and IsIdle(u.id) and #combatUnits >= max(3, waveNeed - 2)) then
				spGiveOrderToUnit(u.id, CMD_FIGHT, { ex, 0, ez }, {})
			elseif IsIdle(u.id) and Dist2(u.x, u.z, rx, rz) > 360 * 360 then
				spGiveOrderToUnit(u.id, CMD_MOVE, { rx + random(-140, 140), 0, rz + random(-140, 140) }, {})
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Gadget Callins
--------------------------------------------------------------------------------
function gadget:Initialize()
	BuildUnitCatalog()
end

function gadget:GameStart()
	ScanMetalSpots()
	for _, teamID in ipairs(Spring.GetTeamList()) do
		local ai = Spring.GetTeamLuaAI(teamID)
		if ai and ai ~= "" and ai:find("ApexBot") then
			local _, _, _, _, _, allyTeam = Spring.GetTeamInfo(teamID, false)
			local sx, _, sz = Spring.GetTeamStartPosition(teamID)
			local fac0 = nil
			for _, u in ipairs(spGetTeamUnits(teamID)) do
				fac0 = facOf[spGetUnitDefID(u)] or fac0
			end
			bots[teamID] = {
				team         = teamID,
				ally         = allyTeam,
				bx           = sx or (MAP_X * 0.5),
				bz           = sz or (MAP_Z * 0.5),
				fac          = fac0,
				wave         = 0,
				lastAttack   = 0,
				builds       = {},
				threat       = {},
				enemyComp    = nil,
				enemyCenterX = MAP_X - (sx or (MAP_X * 0.5)),
				enemyCenterZ = MAP_Z - (sz or (MAP_Z * 0.5)),
				skill        = tonumber(Spring.GetModOptions().bot_skill) or 3,
			}
			Spring.Echo("[ApexBot] controlling team " .. teamID .. " (skill " .. bots[teamID].skill .. ")")
		end
	end
end

function gadget:GameFrame(f)
	if not next(bots) then return end

	for teamID, bot in pairs(bots) do
		if not bot.fac then
			local u = spGetTeamUnits(teamID)[1]
			if u then bot.fac = facOf[spGetUnitDefID(u)] end
		end

		if bot.fac then
			local cfg = SKILL_CFG[bot.skill] or SKILL_CFG[2]

			-- 1. Intel & Mushroom Ecology Scan (every 45 frames)
			if (f + teamID * 7) % 45 == 0 then
				RefreshWorldIntel(bot)
			end

			-- 2. Macro Economy, Mushroom Reclaim & Factory Tech (staggered by teamID)
			if (f + teamID * 5) % cfg.macroInterval == 0 then
				local m, ms, mp, mi = spGetTeamResources(teamID, "metal")
				local e, es, ep, ei = spGetTeamResources(teamID, "energy")
				local res = {
					m = m or 0, ms = ms or 1000, mi = mi or 0, netM = (mi or 0) - (mp or 0),
					e = e or 0, es = es or 1000, ei = ei or 0, netE = (ei or 0) - (ep or 0),
				}
				for _, u in ipairs(spGetTeamUnits(teamID)) do
					if IsFinished(u) then
						local k = kindOf[spGetUnitDefID(u)]
						if BUILDER_KINDS[k] and IsIdle(u) then
							BuilderThink(bot, u, k, f, res)
						elseif FAC_KINDS[k] then
							FactoryThink(bot, u, k, f, res)
						end
					end
				end
			end

			-- 3. Tactical Army Micro, Kiting & Focus-Fire
			if (f + teamID * 3) % cfg.microInterval == 0 then
				ArmyMicro(bot, f)
			end
		end
	end
end
