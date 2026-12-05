--[[
gpt - adaptive, faction-aware skirmish AI for Voidborn

Install: replace game/LuaRules/Gadgets/ai_chatgpt_voidmind.lua with this
file, then add the gpt entry from LuaAI_gpt_entry.txt to game/LuaAI.lua.
Select LuaAI=gpt for a team (or set mod option gpt_teams="1,3").

Design goals:
  * uses only Spring/Voidborn synced APIs and never reads hidden enemy positions;
  * plans economy, expansion, factories, T2/T3 upgrades and unit production;
  * builds faction-specific jammers, static defences and T2 burrowing towers;
  * keeps repair-capable builders and support units repairing damaged assets;
  * supports the five factions and their distinct T2 infrastructure;
  * scores units from live UnitDef stats and faction doctrine;
  * maintains attack groups, focus-fires visible targets, defends its home and
    preserves valuable/veteran units when a local fight is losing;
  * reclaims Voidborn's energy mushrooms/features when the economy needs them;
  * adapts its build weights and attack timing from combat/economy outcomes.

This is a standalone gadget. It does not replace or modify VoidBot, Darwin,
llmAI or Learner. The upgrade command is 34920 for each available factory tier,
as defined by LuaRules/Gadgets/vb_factory_upgrade.lua.
]]

function gadget:GetInfo()
	return {
		name = "gpt",
		desc = "Adaptive Voidborn AI: economy, doctrine, tactics and online learning",
		author = "OpenAI",
		date = "2026",
		license = "GPL-2.0-or-later",
		layer = 3,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then return false end

--------------------------------------------------------------------------------
-- Configuration and engine bindings
--------------------------------------------------------------------------------

local MO = Spring.GetModOptions() or {}
local DEBUG = (MO.gpt_debug == "1" or MO.gpt_debug == 1)
local TEAM_LIST = Spring.GetTeamList
local TEAM_UNITS = Spring.GetTeamUnits
local TEAM_INFO = Spring.GetTeamInfo
local TEAM_RESOURCES = Spring.GetTeamResources
local UNIT_DEF_ID = Spring.GetUnitDefID
local UNIT_TEAM = Spring.GetUnitTeam
local UNIT_POS = Spring.GetUnitPosition
local UNIT_HEALTH = Spring.GetUnitHealth
local GIVE_ORDER = Spring.GiveOrderToUnit
local TEST_BUILD = Spring.TestBuildOrder

local CMD_FIGHT = CMD.FIGHT
local CMD_MOVE = CMD.MOVE
local CMD_GUARD = CMD.GUARD
local CMD_ATTACK = CMD.ATTACK
local CMD_REPAIR = CMD.REPAIR
local CMD_RECLAIM = CMD.RECLAIM
local CMD_UPGRADE = 34920 -- vb_factory_upgrade.lua uses this for each upgrade tier

local floor, ceil = math.floor, math.ceil
local min, max = math.min, math.max
local sqrt, sin, cos, pi = math.sqrt, math.sin, math.cos, math.pi
local random = math.random
local mapX, mapZ = Game.mapSizeX, Game.mapSizeZ
local GAIA = Spring.GetGaiaTeamID()

local TICK = 30                   -- one decision pass per game second
local SPOT_GRID = 16
local SPOT_CLAIM_FRAMES = 2400
local BUILD_TIMEOUT = 6000
local INTEL_LIFETIME = 1200       -- 40 seconds; stale contacts are not attack targets
local LEARN_INTERVAL = 1800       -- one minute
local WAVE_REVIEW = 600

local ARMY_KINDS = {
	raider = true, assault = true, art = true, heavy = true,
	raider2 = true, assault2 = true, art2 = true, heavy2 = true,
	raider3 = true, assault3 = true, art3 = true, heavy3 = true,
}
local SUPPORT_KINDS = { support = true, support2 = true, support3 = true }
local FACTORY_KINDS = { fac = true, fac2 = true, fac3 = true }
local BUILDER_KINDS = { com = true, con = true, con2 = true, con3 = true }
local ROLE_BASES = { "raider", "assault", "art", "heavy" }

-- Default desired share of combat metal value, then faction-specific adjustments.
local DOCTRINE = {
	choir  = { raider = 0.12, assault = 0.36, art = 0.34, heavy = 0.18, support = 0.12 },
	maw    = { raider = 0.20, assault = 0.39, art = 0.18, heavy = 0.23, support = 0.10 },
	tympan = { raider = 0.15, assault = 0.39, art = 0.27, heavy = 0.19, support = 0.13 },
	miasma = { raider = 0.12, assault = 0.39, art = 0.30, heavy = 0.19, support = 0.12 },
	-- Haptic Grasp is slow and short-ranged, but its units hit exceptionally hard.
	haptic = { raider = 0.12, assault = 0.42, art = 0.24, heavy = 0.22, support = 0.10 },
}
local DOCTRINE_FALLBACK = { raider = 0.16, assault = 0.40, art = 0.24, heavy = 0.20, support = 0.10 }

local SKILL = {
	[1] = { wave = 1.30, tech2 = 1.35, tech3 = 1.25, retreat = 0.22, expand = 0.90 },
	[2] = { wave = 1.00, tech2 = 1.00, tech3 = 1.00, retreat = 0.19, expand = 1.00 },
	[3] = { wave = 0.76, tech2 = 0.78, tech3 = 0.82, retreat = 0.16, expand = 1.12 },
}

local bots = {}                 -- teamID -> bot state
local spots = {}                -- map-wide metal spot centres
local defsByFaction = {}        -- faction -> kind -> unitDefID
local kindOf, factionOf = {}, {}
local statsOf = {}              -- unitDefID -> derived combat / economy stats

local function Log(bot, msg)
	if DEBUG then Spring.Echo("[gpt] t" .. tostring(bot and bot.team or "?") .. " " .. msg) end
end

local function Dist2(ax, az, bx, bz)
	local dx, dz = ax - bx, az - bz
	return dx * dx + dz * dz
end

local function Clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function SafeNumber(v, fallback)
	v = tonumber(v)
	if v == nil then return fallback end
	return v
end

local function UnitCost(defID)
	local s = statsOf[defID]
	return s and s.metal or 0
end

local function IsBuilt(unitID)
	if Spring.GetUnitIsBeingBuilt then
		local building = Spring.GetUnitIsBeingBuilt(unitID)
		if building then return false end
	end
	local _, _, _, _, progress = UNIT_HEALTH(unitID)
	return (progress == nil or progress >= 1)
end

local function CommandCount(unitID)
	if Spring.GetUnitCommandCount then
		local n = Spring.GetUnitCommandCount(unitID)
		if type(n) == "number" then return n end
	end
	if Spring.GetUnitCommands then
		local commands = Spring.GetUnitCommands(unitID, 0)
		if type(commands) == "table" then return #commands end
	end
	return 0
end

local function IsIdle(unitID)
	return CommandCount(unitID) == 0
end

local function GetKind(defID)
	return kindOf[defID]
end

local function RoleOf(kind)
	if not kind then return nil end
	return kind:match("^(raider)") or kind:match("^(assault)") or kind:match("^(art)") or kind:match("^(heavy)")
end

local function IsBotTeam(teamID)
	if teamID == GAIA then return false end
	local ai = Spring.GetTeamLuaAI and Spring.GetTeamLuaAI(teamID)
	if type(ai) == "string" and string.lower(ai) == "gpt" then return true end
	local teamOption = tostring(MO.gpt_teams or "")
	for id in teamOption:gmatch("%d+") do
		if tonumber(id) == teamID then return true end
	end
	return false
end

--------------------------------------------------------------------------------
-- UnitDef analysis. Voidborn factions use customParams.faction/kind.
--------------------------------------------------------------------------------

local function WeaponProfile(ud)
	local bestDPS, maxRange = 0, 0
	for _, weaponSlot in ipairs(ud.weapons or {}) do
		local weaponID = weaponSlot.weaponDef or weaponSlot.def
		local wd = weaponID and WeaponDefs[weaponID]
		if wd and not wd.isShield then
			local damages = wd.damages or {}
			local damage = SafeNumber(damages.default, SafeNumber(wd.damage, 0))
			local reload = max(0.1, SafeNumber(wd.reload, 1))
			local salvo = max(1, SafeNumber(wd.salvoSize, 1))
			local projectiles = max(1, SafeNumber(wd.projectiles, 1))
			local dps = damage * salvo * projectiles / reload
			bestDPS = bestDPS + dps
			maxRange = max(maxRange, SafeNumber(wd.range, 0))
		end
	end
	return bestDPS, maxRange
end

local function IndexUnitDefs()
	for defID, ud in pairs(UnitDefs) do
		local cp = ud.customParams or {}
		local faction, kind = cp.faction, cp.kind
		if faction and kind then
			defsByFaction[faction] = defsByFaction[faction] or {}
			defsByFaction[faction][kind] = defID
			kindOf[defID] = kind
			factionOf[defID] = faction
		end
		local dps, range = WeaponProfile(ud)
		statsOf[defID] = {
			metal = SafeNumber(ud.metalCost, 0),
			energy = SafeNumber(ud.energyCost, 0),
			health = SafeNumber(ud.health, SafeNumber(ud.maxDamage, 1)),
			speed = SafeNumber(ud.speed, 0),
			dps = dps,
			range = range,
			buildPower = SafeNumber(ud.buildSpeed, SafeNumber(ud.workerTime, 0)),
			canMove = ud.canMove and true or false,
			canReclaim = ud.canReclaim and true or false,
			canRepair = ud.canRepair and true or false,
			repairSpeed = SafeNumber(ud.repairSpeed, 0),
			energyUpkeep = SafeNumber(ud.energyUpkeep, 0),
			radarDistance = SafeNumber(ud.radarDistance, 0),
			radarDistanceJam = SafeNumber(ud.radarDistanceJam, 0),
			isFactory = ud.isFactory and true or false,
		}
	end
end

--------------------------------------------------------------------------------
-- Metal spot discovery and map geometry
--------------------------------------------------------------------------------

local function ScanMetalSpots()
	spots = {}
	local cw, ch = floor(mapX / SPOT_GRID), floor(mapZ / SPOT_GRID)
	local seen = {}
	local function Key(x, z) return x * ch + z + 1 end
	for cx = 0, cw - 1 do
		for cz = 0, ch - 1 do
			local key = Key(cx, cz)
			if not seen[key] and (Spring.GetMetalAmount(cx, cz) or 0) > 0 then
				local stack = { { cx, cz } }
				local sx, sz, n = 0, 0, 0
				seen[key] = true
				while #stack > 0 do
					local cell = table.remove(stack)
					sx, sz, n = sx + cell[1], sz + cell[2], n + 1
					for dx = -1, 1 do
						for dz = -1, 1 do
							local nx, nz = cell[1] + dx, cell[2] + dz
							if nx >= 0 and nz >= 0 and nx < cw and nz < ch then
								local k = Key(nx, nz)
								if not seen[k] and (Spring.GetMetalAmount(nx, nz) or 0) > 0 then
									seen[k] = true
									stack[#stack + 1] = { nx, nz }
								end
							end
						end
					end
				end
				spots[#spots + 1] = {
					x = (sx / n) * SPOT_GRID + SPOT_GRID * 0.5,
					z = (sz / n) * SPOT_GRID + SPOT_GRID * 0.5,
					reservedUntil = 0,
					owner = nil,
				}
			end
		end
	end
	Spring.Echo("[gpt] discovered " .. #spots .. " metal spots")
end

local function GroundOK(x, z)
	if x < 80 or z < 80 or x > mapX - 80 or z > mapZ - 80 then return false end
	local y = Spring.GetGroundHeight(x, z)
	if not y or y <= 5 then return false end
	local _, ny = Spring.GetGroundNormal(x, z)
	return y, ny and ny > 0.88
end

local function GetEnemyStarts(bot)
	local bestD
	bot.enemyStarts = {}
	bot.ex, bot.ez, bot.enemyTeam = nil, nil, nil
	for _, teamID in ipairs(TEAM_LIST()) do
		if teamID ~= GAIA then
			local _, _, dead, _, _, ally = TEAM_INFO(teamID, false)
			if not dead and ally ~= bot.ally then
				local ex, _, ez = Spring.GetTeamStartPosition(teamID)
				if ex and ex > 80 and ex < mapX - 80 and ez and ez > 80 and ez < mapZ - 80 then
					bot.enemyStarts[#bot.enemyStarts + 1] = { x = ex, z = ez, team = teamID }
					local d = Dist2(ex, ez, bot.bx, bot.bz)
					if not bestD or d < bestD then bestD, bot.ex, bot.ez, bot.enemyTeam = d, ex, ez, teamID end
				end
			end
		end
	end
	if bot.ex then
		local dx, dz = bot.ex - bot.bx, bot.ez - bot.bz
		local len = max(1, sqrt(dx * dx + dz * dz))
		local advance = min(650, len * 0.28)
		bot.fx, bot.fz = bot.bx + dx / len * advance, bot.bz + dz / len * advance
	else
		bot.fx, bot.fz = bot.bx, bot.bz
	end
end

--------------------------------------------------------------------------------
-- State, counts, pending build ledger and resources
--------------------------------------------------------------------------------

local function NewBot(teamID)
	local _, _, dead, _, _, ally = TEAM_INFO(teamID, false)
	if dead then return nil end
	local sx, _, sz = Spring.GetTeamStartPosition(teamID)
	if not sx or sx <= 0 or sx >= mapX or not sz or sz <= 0 or sz >= mapZ then sx, sz = mapX * 0.5, mapZ * 0.5 end
	local skill = floor(SafeNumber(MO.bot_skill, 2))
	if skill < 1 or skill > 3 then skill = 2 end
	local bot = {
		team = teamID,
		ally = ally,
		bx = sx, bz = sz,
		fx = sx, fz = sz,
		fac = nil,
		skill = skill,
		wave = 0,
		lastAttack = -99999,
		lastDefend = -99999,
		lastMex = -99999,
		lastScout = -99999,
		lastLearn = 0,
		lastIntel = 0,
		lastCommanderRetreat = -99999,
		upgradeTried = {},
		pending = {},
		pendingLedger = {},
		retreat = {},
		enemyMemory = {},
		featureClaims = {},
		spotClaims = {},
		repairClaims = {},       -- target unit -> { builder = unitID, expires = frame }
		repairOrders = {},       -- repair-capable unit -> target unitID
		lastJammer = -99999,
		attackTarget = nil,
		waveMark = nil,
		attackMul = 1.0,
		kindMul = { raider = 1, assault = 1, art = 1, heavy = 1 },
		killedBy = { raider = 0, assault = 0, art = 0, heavy = 0 },
		lostBy = { raider = 0, assault = 0, art = 0, heavy = 0 },
		stats = { killed = 0, lost = 0, stallFrames = 0, floatFrames = 0, samples = 0, goodWaves = 0, badWaves = 0 },
		winMark = { frame = 0, stall = 0, float = 0 },
		solarMul = 1.0,
		spendMul = 1.0,
		visibleEnemies = {},
		lastUnits = {},
	}
	GetEnemyStarts(bot)
	return bot
end

local function Count(bot, kind)
	local factionDefs = defsByFaction[bot.fac]
	local defID = factionDefs and factionDefs[kind]
	if not defID then return 0 end
	return Spring.GetTeamUnitDefCount(bot.team, defID) or 0
end

local function Pending(bot, kind)
	return bot.pending[kind] or 0
end

local function Total(bot, kind)
	return Count(bot, kind) + Pending(bot, kind)
end

local function CountFactories(bot)
	return Total(bot, "fac") + Total(bot, "fac2") + Total(bot, "fac3")
end

local function NoteBuild(bot, kind)
	bot.pending[kind] = (bot.pending[kind] or 0) + 1
	bot.pendingLedger[#bot.pendingLedger + 1] = { kind = kind, frame = Spring.GetGameFrame() }
end

local function OnUnitCreated(bot, kind)
	if not kind then return end
	for i = 1, #bot.pendingLedger do
		local entry = bot.pendingLedger[i]
		if entry.kind == kind then
			bot.pending[kind] = max(0, (bot.pending[kind] or 1) - 1)
			table.remove(bot.pendingLedger, i)
			return
		end
	end
end

local function PrunePending(bot, frame)
	for i = #bot.pendingLedger, 1, -1 do
		local entry = bot.pendingLedger[i]
		if frame - entry.frame > BUILD_TIMEOUT then
			bot.pending[entry.kind] = max(0, (bot.pending[entry.kind] or 1) - 1)
			table.remove(bot.pendingLedger, i)
		end
	end
end

local function ReadResources(teamID)
	local m, ms, mp, mi, me = TEAM_RESOURCES(teamID, "metal")
	local e, es, ep, ei, ee = TEAM_RESOURCES(teamID, "energy")
	return {
		m = m or 0, ms = max(1, ms or 1), mp = mp or 0, mi = mi or 0, me = me or 0,
		e = e or 0, es = max(1, es or 1), ep = ep or 0, ei = ei or 0, ee = ee or 0,
		mNet = (mi or 0) - (me or 0), eNet = (ei or 0) - (ee or 0),
	}
end

local function EconomyStress(bot, res, frame)
	local mFrac, eFrac = res.m / res.ms, res.e / res.es
	local metalStress = Clamp((res.me - res.mi) / max(2, res.mi + 2), 0, 1)
	local energyStress = Clamp((res.ee - res.ei) / max(5, res.ei + 5), 0, 1)
	if mFrac < 0.18 then metalStress = max(metalStress, 0.7) end
	if eFrac < 0.18 then energyStress = max(energyStress, 0.85) end
	bot.metalStress = metalStress
	bot.energyStress = energyStress
	if res.e < max(15, res.es * 0.12) then bot.stats.stallFrames = bot.stats.stallFrames + TICK end
	if res.m > res.ms * 0.92 then bot.stats.floatFrames = bot.stats.floatFrames + TICK end
	bot.stats.samples = bot.stats.samples + TICK
end

--------------------------------------------------------------------------------
-- Enemy intelligence: use only LOS contacts, retain short-lived last-seen data.
--------------------------------------------------------------------------------

local function UnitVisibleTo(bot, unitID)
	if not Spring.GetUnitLosState then return false end
	local los = Spring.GetUnitLosState(unitID, bot.ally, false)
	if type(los) == "table" then return los.los and true or false end
	return los == true
end

local function RefreshEnemyIntel(bot, frame)
	local visible, memory = {}, bot.enemyMemory
	for _, teamID in ipairs(TEAM_LIST()) do
		if teamID ~= GAIA then
			local _, _, dead, _, _, ally = TEAM_INFO(teamID, false)
			if not dead and ally ~= bot.ally then
				for _, unitID in ipairs(TEAM_UNITS(teamID) or {}) do
					if UnitVisibleTo(bot, unitID) then
						local defID = UNIT_DEF_ID(unitID)
						local x, y, z = UNIT_POS(unitID)
						if defID and x then
							local kind = kindOf[defID]
							local hp, mhp = UNIT_HEALTH(unitID)
							local contact = {
								id = unitID, def = defID, team = teamID, kind = kind,
								x = x, y = y, z = z, frame = frame,
								hp = hp or 1, maxHP = mhp or 1,
								cost = UnitCost(defID),
							}
							visible[#visible + 1] = contact
							memory[unitID] = contact
						end
					end
				end
			end
		end
	end
	for unitID, contact in pairs(memory) do
		if frame - contact.frame > INTEL_LIFETIME then memory[unitID] = nil end
	end
	bot.visibleEnemies = visible
	bot.lastIntel = frame
end

local function VisibleEnemyValue(bot, x, z, radius)
	local value = 0
	local r2 = radius * radius
	for _, enemy in ipairs(bot.visibleEnemies or {}) do
		if Dist2(x, z, enemy.x, enemy.z) <= r2 then
			local role = RoleOf(enemy.kind)
			local kind = enemy.kind
			if role or kind == "com" or kind == "con" or kind == "con2" then
				value = value + max(40, enemy.cost)
			elseif kind == "def1" then
				value = value + max(30, enemy.cost * 0.35)
			elseif kind == "def2" or kind == "def3" then
				value = value + max(50, enemy.cost * 0.70)
			end
		end
	end
	return value
end

local function ClosestEnemyStart(bot)
	local best, bestD
	for _, p in ipairs(bot.enemyStarts or {}) do
		local d = Dist2(bot.bx, bot.bz, p.x, p.z)
		if not bestD or d < bestD then bestD, best = d, p end
	end
	return best
end

local function TargetPriority(kind, raid)
	if kind == "com" then return raid and 5 or 10 end
	if kind == "fac" or kind == "fac2" or kind == "fac3" then return 9 end
	if kind == "con" then return raid and 10 or 7 end
	if kind == "mex" then return raid and 12 or 6 end
	if kind == "art" or kind == "art2" or kind == "art3" then return 7 end
	if kind == "heavy" or kind == "heavy2" or kind == "heavy3" then return 6 end
	if kind == "def2" or kind == "def3" then return 5 end
	if kind == "jammer" then return 6 end
	if kind == "def1" then return 4 end
	if kind == "assault" or kind == "assault2" or kind == "assault3" then return 4 end
	if kind == "raider" or kind == "raider2" or kind == "raider3" then return 3 end
	return 2
end

local function SelectEnemyTarget(bot, raid, fromX, fromZ)
	local best, bestScore
	fromX, fromZ = fromX or bot.fx, fromZ or bot.fz
	for _, enemy in ipairs(bot.visibleEnemies or {}) do
		local priority = TargetPriority(enemy.kind, raid)
		local dist = sqrt(Dist2(fromX, fromZ, enemy.x, enemy.z))
		local hpFrac = Clamp(enemy.hp / max(1, enemy.maxHP), 0, 1)
		local value = priority * 1000 + min(1800, enemy.cost * 0.45) + (1 - hpFrac) * 650
		if raid and enemy.kind == "mex" then value = value + 1800 end
		if raid and enemy.kind == "con" then value = value + 1300 end
		local score = value / (1 + dist / 1900)
		if not bestScore or score > bestScore then bestScore, best = score, enemy end
	end
	return best
end

--------------------------------------------------------------------------------
-- Placement, extractor ownership and repair helpers
--------------------------------------------------------------------------------

local function BuildSite(bot, defID, ox, oz, rMin, rMax, avoidFront, teamUnits, spacingKind, minSpacing)
	if not defID then return nil end
	local best, bestScore
	for i = 1, 56 do
		local a = random() * 2 * pi
		local r = rMin + random() * (rMax - rMin)
		local x, z = ox + cos(a) * r, oz + sin(a) * r
		local y, good = GroundOK(x, z)
		local spaced = true
		if good and teamUnits and spacingKind and minSpacing then
			for _, otherID in ipairs(teamUnits) do
				if kindOf[UNIT_DEF_ID(otherID)] == spacingKind then
					local px, _, pz = UNIT_POS(otherID)
					if px and Dist2(x, z, px, pz) < minSpacing * minSpacing then
						spaced = false
						break
					end
				end
			end
		end
		if good and spaced and TEST_BUILD(defID, x, y, z, 0) >= 2 then
			local score = Dist2(x, z, ox, oz)
			if avoidFront and bot.ex then
				local enemyD = sqrt(Dist2(x, z, bot.ex, bot.ez))
				if enemyD < 360 then score = score + (360 - enemyD) * 900 end
			end
			if not bestScore or score < bestScore then
				bestScore = score
				best = { x = x, y = y, z = z }
			end
		end
	end
	if best then return best.x, best.y, best.z end
	return nil
end

local function RefreshSpotOwners(bot, frame)
	for _, spot in ipairs(spots) do spot.owner = nil end
	for _, teamID in ipairs(TEAM_LIST()) do
		if teamID ~= GAIA then
			local _, _, dead, _, _, ally = TEAM_INFO(teamID, false)
			if not dead and (ally == bot.ally or teamID == bot.team) then
				for _, unitID in ipairs(TEAM_UNITS(teamID) or {}) do
					local defID = UNIT_DEF_ID(unitID)
					if defID and kindOf[defID] == "mex" then
						local x, _, z = UNIT_POS(unitID)
						if x then
							for _, spot in ipairs(spots) do
								if Dist2(x, z, spot.x, spot.z) < 145 * 145 then spot.owner = teamID end
							end
						end
					end
				end
			elseif not dead and ally ~= bot.ally then
				-- Do not read fogged enemy extractor positions. Only contacts already
				-- in this bot's LOS can reserve an enemy-owned metal spot.
				for _, unitID in ipairs(TEAM_UNITS(teamID) or {}) do
					if UnitVisibleTo(bot, unitID) then
						local defID = UNIT_DEF_ID(unitID)
						if defID and kindOf[defID] == "mex" then
							local x, _, z = UNIT_POS(unitID)
							if x then
								for _, spot in ipairs(spots) do
									if Dist2(x, z, spot.x, spot.z) < 145 * 145 then spot.owner = teamID end
								end
							end
						end
					end
				end
			end
		end
	end
	for _, spot in ipairs(spots) do
		if spot.reservedUntil < frame then spot.reservedUntil = 0 end
	end
end

local function FreeMetalSpot(bot, builder, frame)
	local ux, _, uz = UNIT_POS(builder)
	if not ux then return nil end
	local best, bestScore
	for _, spot in ipairs(spots) do
		if not spot.owner and (not spot.reservedUntil or spot.reservedUntil <= frame) then
			local y, good = GroundOK(spot.x, spot.z)
			local mexDef = defsByFaction[bot.fac] and defsByFaction[bot.fac].mex
			if good and mexDef and TEST_BUILD(mexDef, spot.x, y, spot.z, 0) >= 2 then
				local travel = sqrt(Dist2(ux, uz, spot.x, spot.z))
				local home = sqrt(Dist2(bot.bx, bot.bz, spot.x, spot.z))
				local enemyD = bot.ex and sqrt(Dist2(bot.ex, bot.ez, spot.x, spot.z)) or 2000
				local risk = 0
				if enemyD < 700 then risk = (700 - enemyD) * 2.4 end
				local exposed = VisibleEnemyValue(bot, spot.x, spot.z, 650)
				risk = risk + exposed * 0.30
				-- Prefer nearby, forward but not suicidal spots. A small home-distance
				-- penalty avoids leaving all peripheral deposits untouched forever.
				local score = travel + home * 0.12 + risk - min(240, home * 0.06)
				if not bestScore or score < bestScore then bestScore, best = score, spot end
			end
		end
	end
	return best
end

local function BuilderCanBuild(builder, buildDefID)
	if not builder or not buildDefID then return false end
	local builderDefID = UNIT_DEF_ID(builder)
	local builderDef = builderDefID and UnitDefs[builderDefID]
	if not builderDef then return false end
	local options = builderDef.buildOptions
	if not builderDef.isBuilder and not builderDef.builder and type(options) ~= "table" then return false end
	if type(options) ~= "table" or #options == 0 then return true end
	local buildName = UnitDefs[buildDefID] and UnitDefs[buildDefID].name
	for _, option in ipairs(options) do
		if option == buildDefID or (buildName and option == buildName) then return true end
		if type(option) == "string" and UnitDefNames and UnitDefNames[option]
			and UnitDefNames[option].id == buildDefID then return true end
	end
	return false
end

local function IssueBuilding(bot, builder, kind, x, y, z)
	local defID = defsByFaction[bot.fac] and defsByFaction[bot.fac][kind]
	if not defID or not x or not BuilderCanBuild(builder, defID) then return false end
	GIVE_ORDER(builder, -defID, { x, y, z, 0 }, {})
	NoteBuild(bot, kind)
	Log(bot, "build " .. kind .. " at " .. floor(x) .. "," .. floor(z))
	return true
end

local function CanAffordBuilding(bot, kind, res, metalFraction, energyFraction)
	local defID = defsByFaction[bot.fac] and defsByFaction[bot.fac][kind]
	local s = defID and statsOf[defID]
	if not s then return false end
	metalFraction = metalFraction or 0.25
	energyFraction = energyFraction or 0.20
	return res.m >= max(25, s.metal * metalFraction) and res.e >= max(30, s.energy * energyFraction)
end

local function FindRepairTarget(bot, builder, teamUnits, frame, radius, repairBelow)
	local builderStats = statsOf[UNIT_DEF_ID(builder)] or {}
	if not builderStats.canRepair then return nil end
	local x, _, z = UNIT_POS(builder)
	if not x then return nil end
	radius = radius or 700
	repairBelow = repairBelow or 0.86
	local best, bestScore
	for _, unitID in ipairs(teamUnits) do
		if unitID ~= builder and IsBuilt(unitID) then
			local hp, maxHP = UNIT_HEALTH(unitID)
			if hp and maxHP and maxHP > 0 then
				local fraction = hp / maxHP
				local claim = bot.repairClaims[unitID]
				local claimFree = not claim or claim.expires <= frame or claim.builder == builder
				if fraction < repairBelow and claimFree then
					local ux, _, uz = UNIT_POS(unitID)
					if ux then
						local d = sqrt(Dist2(x, z, ux, uz))
						if d < radius then
							local defID = UNIT_DEF_ID(unitID)
							local kind = kindOf[defID]
							local cost = UnitCost(defID)
							local damage = 1 - fraction
							-- Repair scarce, expensive and strategically important assets first.
							local valueWeight = 0.75 + min(2.2, cost / 520)
							if kind == "com" then valueWeight = valueWeight * 2.0 end
							if FACTORY_KINDS[kind] then valueWeight = valueWeight * 1.45 end
							if kind == "def1" or kind == "def2" or kind == "def3"
								or kind == "radar" or kind == "jammer" then valueWeight = valueWeight * 1.30 end
							local repairWeight = 0.65 + min(1.0, builderStats.repairSpeed / 180)
							local danger = VisibleEnemyValue(bot, ux, uz, 480)
							local dangerPenalty = 1 + danger / 550
							local score = (damage ^ 1.25) * valueWeight * repairWeight
								/ ((1 + d / 260) * dangerPenalty)
							if not bestScore or score > bestScore then
								bestScore, best = score, unitID
							end
						end
					end
				end
			end
		end
	end
	return best
end

local function IssueRepair(bot, builder, target, frame)
	if not target then return false end
	if bot.repairOrders[builder] ~= target or IsIdle(builder) then
		GIVE_ORDER(builder, CMD_REPAIR, { target }, {})
		bot.repairOrders[builder] = target
	end
	bot.repairClaims[target] = { builder = builder, expires = frame + 1800 }
	return true
end

local function PruneRepairClaims(bot, frame)
	for target, claim in pairs(bot.repairClaims) do
		local hp, maxHP = UNIT_HEALTH(target)
		if frame >= claim.expires or not hp or not maxHP or maxHP <= 0 or hp / maxHP >= 0.97 then
			bot.repairClaims[target] = nil
		end
	end
	for builder, target in pairs(bot.repairOrders) do
		local hp, maxHP = UNIT_HEALTH(target)
		if not hp or not maxHP or maxHP <= 0 or hp / maxHP >= 0.97 then
			bot.repairOrders[builder] = nil
		end
	end
end

local function NearestEnemyStartDistance(bot, x, z)
	local best = 1000000000
	for _, enemy in ipairs(bot.enemyStarts or {}) do
		best = min(best, Dist2(x, z, enemy.x, enemy.z))
	end
	return sqrt(best)
end

local function FindDefenseAnchor(bot, teamUnits)
	local bestX, bestZ, bestScore = bot.fx or bot.bx, bot.fz or bot.bz, -1
	for _, unitID in ipairs(teamUnits) do
		local kind = kindOf[UNIT_DEF_ID(unitID)]
		if kind == "mex" or FACTORY_KINDS[kind] or kind == "heart" then
			local x, _, z = UNIT_POS(unitID)
			if x then
				local nearbyDefense = 0
				for _, otherID in ipairs(teamUnits) do
					local otherKind = kindOf[UNIT_DEF_ID(otherID)]
					if otherKind == "def1" or otherKind == "def2" or otherKind == "def3" then
						local ox, _, oz = UNIT_POS(otherID)
						if ox and Dist2(x, z, ox, oz) < 430 * 430 then
							nearbyDefense = nearbyDefense + 1
						end
					end
				end
				local enemyDistance = NearestEnemyStartDistance(bot, x, z)
				local visiblePressure = VisibleEnemyValue(bot, x, z, 850)
				local strategic = kind == "mex" and 1.0 or 0.65
				local exposure = 1 / (0.45 + enemyDistance / 1300)
				local score = (strategic + exposure + visiblePressure / 550)
					/ (1 + nearbyDefense * 1.8)
				if score > bestScore then
					bestScore, bestX, bestZ = score, x, z
				end
			end
		end
	end
	return bestX, bestZ
end

local function StrategicAssetThreat(bot, teamUnits)
	local worst = 0
	for _, unitID in ipairs(teamUnits) do
		local kind = kindOf[UNIT_DEF_ID(unitID)]
		if kind == "mex" or FACTORY_KINDS[kind] or kind == "heart" then
			local x, _, z = UNIT_POS(unitID)
			if x then
				local pressure = VisibleEnemyValue(bot, x, z, 850)
				if pressure > worst then worst = pressure end
			end
		end
	end
	return worst
end

local function EnemyRadarPressure(bot)
	local pressure = 0
	for _, enemy in ipairs(bot.visibleEnemies or {}) do
		local s = statsOf[enemy.def] or {}
		if enemy.kind == "radar" or s.radarDistance >= 500 then
			pressure = pressure + 1 + min(1.5, s.radarDistance / 1400)
		end
	end
	return pressure
end

--------------------------------------------------------------------------------
-- Reclaim: Voidborn's gray-matter/mushroom patches are renewable energy.
--------------------------------------------------------------------------------

local function FindReclaimFeature(bot, unitID, radius, res, frame)
	if not Spring.GetFeaturesInCylinder or not Game.maxUnits then return nil end
	local x, _, z = UNIT_POS(unitID)
	if not x then return nil end
	local best, bestScore
	local features = Spring.GetFeaturesInCylinder(x, z, radius) or {}
	for _, featureID in ipairs(features) do
		local defID = Spring.GetFeatureDefID(featureID)
		local fd = defID and FeatureDefs[defID]
		if fd and fd.reclaimable then
			local metal, _, energy = Spring.GetFeatureResources(featureID)
			metal, energy = metal or 0, energy or 0
			local lastClaim = bot.featureClaims[featureID] or 0
			if frame - lastClaim > 180 then
				local fx, _, fz = Spring.GetFeaturePosition(featureID)
				if fx then
					local d = sqrt(Dist2(x, z, fx, fz))
					local energyValue = energy * (res.e < res.es * 0.65 and 1.8 or 0.45)
					local metalValue = metal * (res.m < res.ms * 0.55 and 1.7 or 0.55)
					local score = (energyValue + metalValue * 1.2) / (1 + d / 180)
					if d < radius and score > 0.2 and (not bestScore or score > bestScore) then
						bestScore, best = score, featureID
					end
				end
			end
		end
	end
	return best
end

local function SendToReclaim(bot, unitID, res, frame)
	if not CMD_RECLAIM or not Game.maxUnits then return false end
	local unitStats = statsOf[UNIT_DEF_ID(unitID)] or {}
	if not unitStats.canReclaim then return false end
	local featureID = FindReclaimFeature(bot, unitID, 780, res, frame)
	if not featureID then return false end
	GIVE_ORDER(unitID, CMD_RECLAIM, { featureID + Game.maxUnits }, {})
	bot.featureClaims[featureID] = frame
	return true
end

--------------------------------------------------------------------------------
-- Economy planning and builder task allocation
--------------------------------------------------------------------------------

local function DesiredMex(bot, frame, res)
	local timeTarget = 4 + floor(frame / 1700)
	local incomeTarget = 4 + floor(max(0, res.mi - 3) * 0.65)
	local skill = SKILL[bot.skill] or SKILL[2]
	local target = floor(max(timeTarget, incomeTarget) * skill.expand + 0.5)
	if bot.energyStress and bot.energyStress > 0.6 then target = max(3, target - 1) end
	return min(max(3, #spots), target)
end

local function DesiredSolar(bot, res)
	-- Use the observed power balance rather than assuming metal income maps to
	-- a fixed solar count. Hearts, unit upkeep and reclaim all affect this balance.
	local gap = max(0, res.ee * 1.12 - res.ei)
	local target = 3 + floor(gap / 14)
	if res.eNet < -5 then target = target + 1 end
	if res.e < res.es * 0.20 then target = target + 2 end
	if bot.solarMul then target = floor(target * bot.solarMul + 0.5) end
	return Clamp(target, 3, 22)
end

local function DesiredBuilders(bot, frame, res)
	local economic = 2 + floor(max(0, res.mi - 4) / 5)
	local time = 2 + floor(frame / 9000)
	return Clamp(max(economic, time), 2, 8)
end

local function DesiredFactories(bot, res)
	local target = 1
	if res.mi > 9 then target = 2 end
	if res.mi > 18 then target = 3 end
	if res.mi > 30 then target = 4 end
	return target
end

local function DesiredJammers(bot, frame, res)
	local t2Factories = Count(bot, "fac2") + Count(bot, "fac3")
	if t2Factories <= 0 or Total(bot, "con2") <= 0 then return 0 end
	local radarPressure = EnemyRadarPressure(bot)
	local goal = 0
	if frame > 10500 and res.mi >= 8 then goal = 1 end
	if radarPressure > 0 and frame > 9000 and res.mi >= 7 then goal = max(goal, 1) end
	if frame > 23000 and res.mi >= 19 then goal = max(goal, 2) end
	if frame > 35000 and res.mi >= 34 and radarPressure >= 1 then goal = max(goal, 3) end
	return min(3, goal)
end

local function BuilderThink(bot, builder, frame, res, teamUnits, unitIndex)
	local F = defsByFaction[bot.fac]
	if not F then return end
	local x, _, z = UNIT_POS(builder)
	if not x then return end
	local mexN = Total(bot, "mex")
	local solarN = Total(bot, "solar")
	local factoryN = CountFactories(bot)
	local emergency = VisibleEnemyValue(bot, bot.bx, bot.bz, 1300)
	local assetThreat = StrategicAssetThreat(bot, teamUnits)
	local defensiveThreat = max(emergency, assetThreat)

	-- A threatened commander/builder should not continue walking into the fight.
	local ownHP, ownMax = UNIT_HEALTH(builder)
	local builderThreat = VisibleEnemyValue(bot, x, z, 760)
	if ownHP and ownMax and ownMax > 0 and ownHP / ownMax < 0.28 and builderThreat > 0 then
		GIVE_ORDER(builder, CMD_MOVE, { bot.bx, Spring.GetGroundHeight(bot.bx, bot.bz), bot.bz }, {})
		return
	end

	-- First factory is the hard opening prerequisite.
	if factoryN == 0 and F.fac and BuilderCanBuild(builder, F.fac)
		and CanAffordBuilding(bot, "fac", res, 0.12, 0.12) then
		local bx, by, bz = BuildSite(bot, F.fac, bot.bx + 210, bot.bz, 35, 250, false)
		if bx and IssueBuilding(bot, builder, "fac", bx, by, bz) then return end
	end

	-- Builders repair critical structures and badly damaged units before expanding.
	local repair = FindRepairTarget(bot, builder, teamUnits, frame, 720, 0.82)
	if repair and IssueRepair(bot, builder, repair, frame) then return end

	-- Reclaim energy-rich corpses/mushrooms when the economy is under pressure.
	if (res.e < res.es * 0.55 or res.eNet < -4) and F.support and (unitIndex == 1 or emergency > 0) then
		if SendToReclaim(bot, builder, res, frame) then return end
	end

	-- Metal expansion: choose unclaimed extractors across the map, with a danger penalty.
	local mexGoal = DesiredMex(bot, frame, res)
	local shouldExpand = mexN < mexGoal or res.mi < max(3, res.me * 0.88) or res.m < res.ms * 0.16
	if shouldExpand and (mexN < 4 or frame - bot.lastMex >= 240 or res.m < res.ms * 0.22)
		and F.mex and BuilderCanBuild(builder, F.mex) then
		local spot = FreeMetalSpot(bot, builder, frame)
		if spot and CanAffordBuilding(bot, "mex", res, 0.18, 0.12) then
			local y = Spring.GetGroundHeight(spot.x, spot.z)
			if IssueBuilding(bot, builder, "mex", spot.x, y, spot.z) then
				spot.reservedUntil = frame + SPOT_CLAIM_FRAMES
				bot.lastMex = frame
				return
			end
		end
	end

	-- Energy: increase generation when stores/income indicate a real deficit.
	local solarGoal = DesiredSolar(bot, res)
	if solarN < solarGoal and F.solar and BuilderCanBuild(builder, F.solar)
		and CanAffordBuilding(bot, "solar", res, 0.15, 0.12) then
		local sx, sy, sz = BuildSite(bot, F.solar, bot.bx, bot.bz, 50, 440, false)
		if sx and IssueBuilding(bot, builder, "solar", sx, sy, sz) then return end
	end

	-- High-yield advanced energy after the initial economy is safe.
	local heartGoal = frame > 9000 and (res.mi > 6 and 2 or 1) or 0
	if Total(bot, "heart") < heartGoal and F.heart and BuilderCanBuild(builder, F.heart)
		and res.m > 420 and res.e > res.es * 0.28
		and CanAffordBuilding(bot, "heart", res, 0.30, 0.25) then
		local hx, hy, hz = BuildSite(bot, F.heart, bot.bx - 90, bot.bz, 55, 390, false)
		if hx and IssueBuilding(bot, builder, "heart", hx, hy, hz) then return end
	end

	-- Radar provides scouting and counter-battery information.
	if Total(bot, "radar") < 1 and mexN >= 2 and F.radar and BuilderCanBuild(builder, F.radar)
		and CanAffordBuilding(bot, "radar", res, 0.25, 0.20) then
		local rx, ry, rz = BuildSite(bot, F.radar, bot.bx + 260, bot.bz, 40, 320, false)
		if rx and IssueBuilding(bot, builder, "radar", rx, ry, rz) then return end
	end

	-- Add storage only when resources are actually approaching their caps.
	if Total(bot, "store") < 2 and F.store and BuilderCanBuild(builder, F.store)
		and ((res.m > res.ms * 0.82) or (res.e > res.es * 0.88))
		and CanAffordBuilding(bot, "store", res, 0.20, 0.15) then
		local tx, ty, tz = BuildSite(bot, F.store, bot.bx, bot.bz, 65, 360, false)
		if tx and IssueBuilding(bot, builder, "store", tx, ty, tz) then return end
	end

	-- Light defence protects exposed mexes and the home approach.
	local def1Goal = 0
	if defensiveThreat > 0 then
		def1Goal = min(5, 1 + floor(defensiveThreat / 600))
	elseif frame > 5400 and mexN >= 6 then
		def1Goal = min(6, 1 + floor(mexN / 8))
	end
	if Total(bot, "def1") < def1Goal and F.def1 and BuilderCanBuild(builder, F.def1)
		and res.m > 160 and CanAffordBuilding(bot, "def1", res, 0.25, 0.20) then
		local ox, oz
		if emergency > 0 then ox, oz = bot.bx, bot.bz
		else ox, oz = FindDefenseAnchor(bot, teamUnits) end
		local dx, dy, dz = BuildSite(bot, F.def1, ox, oz, 70, 190, true, teamUnits, "def1", 260)
		if dx and IssueBuilding(bot, builder, "def1", dx, dy, dz) then return end
	end

	-- T2 radar jammers. Every faction has its own jammer; all are built by its
	-- T2 constructor. Keep enough energy income and storage to pay their upkeep.
	local jammerGoal = DesiredJammers(bot, frame, res)
	local jammerDef = F.jammer
	local jammerStats = jammerDef and statsOf[jammerDef] or {}
	local jammerUpkeep = jammerStats.energyUpkeep or 0
	local jammerEnergyReserve = max(500, jammerUpkeep * 50, res.es * 0.20)
	local jammerEnergyIncome = max(5, jammerUpkeep * 0.60)
	if jammerGoal > Total(bot, "jammer") and jammerDef and BuilderCanBuild(builder, jammerDef)
		and res.m > max(260, (jammerStats.metal or 0) * 0.75)
		and res.e > jammerEnergyReserve and res.eNet > jammerEnergyIncome
		and (bot.energyStress or 0) < 0.60 then
		local jx, jy, jz = BuildSite(bot, jammerDef, bot.fx, bot.fz, 90, 280, true,
			teamUnits, "jammer", 900)
		if jx and IssueBuilding(bot, builder, "jammer", jx, jy, jz) then
			bot.lastJammer = frame
			return
		end
	end

	-- Conventional heavy guns are a T2-constructor job, not a failed T1 order.
	local t2Factories = Count(bot, "fac2") + Count(bot, "fac3")
	local def2Goal = 0
	if t2Factories > 0 and frame > 13500 and (res.mi > 10 or defensiveThreat > 1400) then def2Goal = 1 end
	if t2Factories > 0 and frame > 27000 and res.mi > 27 then def2Goal = max(def2Goal, 2) end
	if Total(bot, "def2") < def2Goal and F.def2 and BuilderCanBuild(builder, F.def2)
		and res.m > 650 and CanAffordBuilding(bot, "def2", res, 0.30, 0.25) then
		local ox, oz = FindDefenseAnchor(bot, teamUnits)
		local dx, dy, dz = BuildSite(bot, F.def2, ox, oz, 90, 250, true, teamUnits, "def2", 420)
		if dx and IssueBuilding(bot, builder, "def2", dx, dy, dz) then return end
	end

	-- Special T2 burrowing towers (def3) are expensive; add them when the
	-- economy can support layered perimeter defence.
	local def3Goal = 0
	if t2Factories > 0 and frame > 18500 and mexN >= 7 and res.mi >= 15 then def3Goal = 1 end
	if t2Factories > 0 and frame > 33000 and res.mi >= 30 then def3Goal = max(def3Goal, 2) end
	if defensiveThreat > 1900 and t2Factories > 0 and res.mi >= 12 then def3Goal = max(def3Goal, 1) end
	if Total(bot, "def3") < def3Goal and F.def3 and BuilderCanBuild(builder, F.def3)
		and res.m > 1050 and CanAffordBuilding(bot, "def3", res, 0.35, 0.30) then
		local ox, oz = FindDefenseAnchor(bot, teamUnits)
		local dx, dy, dz = BuildSite(bot, F.def3, ox, oz, 110, 300, true, teamUnits, "def3", 620)
		if dx and IssueBuilding(bot, builder, "def3", dx, dy, dz) then return end
	end

	-- Parallel factories are a response to income, not a hard-coded minute mark.
	local factoryGoal = DesiredFactories(bot, res)
	if factoryN < factoryGoal and mexN >= 5 and F.fac and BuilderCanBuild(builder, F.fac)
		and res.m > 620 and res.e > res.es * 0.25
		and CanAffordBuilding(bot, "fac", res, 0.35, 0.30) then
		local side = (random() < 0.5) and -1 or 1
		local fx, fy, fz = BuildSite(bot, F.fac, bot.bx + 300, bot.bz + side * 230, 60, 330, false)
		if fx and IssueBuilding(bot, builder, "fac", fx, fy, fz) then return end
	end

	-- Keep construction capacity aligned with income and time.
	local builderCount = Count(bot, "com") + Total(bot, "con") + Total(bot, "con2")
	local builderGoal = DesiredBuilders(bot, frame, res)
	if builderCount < builderGoal and res.m > 300 and factoryN > 0 then
		bot.wantConstructor = true
	end

	-- Nothing urgent: help the nearest factory. Guard is cheap and supports its
	-- build rate through VB_AssistMul in the factory-upgrade gadget.
	local bestFactory, bestD
	for _, unitID in ipairs(teamUnits) do
		local kind = kindOf[UNIT_DEF_ID(unitID)]
		if FACTORY_KINDS[kind] then
			local fx, _, fz = UNIT_POS(unitID)
			if fx then
				local d = Dist2(x, z, fx, fz)
				if not bestD or d < bestD then bestD, bestFactory = d, unitID end
			end
		end
	end
	if bestFactory then GIVE_ORDER(builder, CMD_GUARD, { bestFactory }, {}) end
end

--------------------------------------------------------------------------------
-- Tech progression, unit composition and factory production
--------------------------------------------------------------------------------

local function CombatMetalValue(bot, units)
	local values = { raider = 0, assault = 0, art = 0, heavy = 0 }
	local total = 0
	for _, unitID in ipairs(units) do
		local defID = UNIT_DEF_ID(unitID)
		local kind = kindOf[defID]
		local role = RoleOf(kind)
		if role and IsBuilt(unitID) then
			local cost = UnitCost(defID)
			values[role] = values[role] + cost
			total = total + cost
		end
	end
	return total, values
end

local function AnyFactoryUpgrading(bot)
	if not GG.VB_FactoryBusy then return false end
	for _, unitID in ipairs(TEAM_UNITS(bot.team) or {}) do
		local defID = UNIT_DEF_ID(unitID)
		if defID and FACTORY_KINDS[kindOf[defID]] and GG.VB_FactoryBusy(unitID) then return true end
	end
	return false
end

local function MaybeUpgrade(bot, factory, frame, res, armyValue)
	local defID = UNIT_DEF_ID(factory)
	local ud = defID and UnitDefs[defID]
	local cp = ud and ud.customParams or {}
	local targetName = cp.upgrade_to
	if not targetName or not UnitDefNames or not UnitDefNames[targetName] then return false end
	if GG.VB_FactoryBusy and GG.VB_FactoryBusy(factory) then return true end
	-- Avoid starting two long, resource-intensive factory upgrades at once.
	if AnyFactoryUpgrading(bot) then return false end
	local attempted = bot.upgradeTried[factory]
	if attempted and frame - attempted < 900 then return false end

	local targetDef = UnitDefNames[targetName].id
	local targetKind = kindOf[targetDef]
	if not targetKind then return false end
	local tier = floor(SafeNumber(cp.upgrade_tier, targetKind == "fac3" and 3 or 2))
	if tier == 2 and (Count(bot, "fac2") + Count(bot, "fac3")) > 0 then return false end
	if tier >= 3 and Count(bot, "fac3") > 0 then return false end

	local skill = SKILL[bot.skill] or SKILL[2]
	local minFrame = (tier == 2 and 9000 * skill.tech2) or (tier >= 3 and 27000 * skill.tech3) or 999999
	local minMex = tier == 2 and 5 or 9
	local minCon = tier == 2 and 2 or 3
	if frame < minFrame or Total(bot, "mex") < minMex or (Count(bot, "com") + Count(bot, "con")) < minCon then return false end
	if armyValue < (tier == 2 and 1250 or 4200) then return false end

	local needM = SafeNumber(cp.upgrade_metal, tier == 2 and 2000 or 4200)
	local needE = SafeNumber(cp.upgrade_energy, tier == 2 and 2800 or 5600)
	local reserveM = min(needM * 0.82, res.ms * 0.82)
	local reserveE = min(needE * 0.82, res.es * 0.82)
	if res.m < reserveM or res.e < reserveE or res.mNet < -2 or res.eNet < -12 then return false end

	bot.upgradeTried[factory] = frame
	GIVE_ORDER(factory, CMD_UPGRADE, {}, {})
	Log(bot, "starts tier " .. tier .. " upgrade (factory " .. factory .. ")")
	return true
end

local function FactoryBuildOptions(factory)
	local defID = UNIT_DEF_ID(factory)
	local ud = defID and UnitDefs[defID]
	return ud and ud.buildOptions
end

local function CanFactoryBuild(factory, buildDefID)
	local opts = FactoryBuildOptions(factory)
	if type(opts) ~= "table" or #opts == 0 then return true end
	local buildName = UnitDefs[buildDefID] and UnitDefs[buildDefID].name
	for _, option in ipairs(opts) do
		if option == buildDefID or (buildName and option == buildName) then return true end
		if type(option) == "string" and UnitDefNames and UnitDefNames[option] and UnitDefNames[option].id == buildDefID then return true end
	end
	return false
end

local function CurrentComposition(bot, units)
	local byRole = { raider = 0, assault = 0, art = 0, heavy = 0 }
	local total = 0
	for _, unitID in ipairs(units) do
		local defID = UNIT_DEF_ID(unitID)
		local role = RoleOf(kindOf[defID])
		if role and IsBuilt(unitID) then
			local cost = UnitCost(defID)
			byRole[role] = byRole[role] + cost
			total = total + cost
		end
	end
	return byRole, total
end

local function FactionDoctrine(bot)
	return DOCTRINE[bot.fac] or DOCTRINE_FALLBACK
end

local function PickCombatUnit(bot, factory, frame, res, units)
	local F = defsByFaction[bot.fac]
	if not F then return nil, nil end
	local factoryKind = kindOf[UNIT_DEF_ID(factory)] or "fac"
	local tier = factoryKind == "fac3" and 3 or (factoryKind == "fac2" and 2 or 1)
	local doctrine = FactionDoctrine(bot)
	local roleValue, armyValue = CurrentComposition(bot, units)
	local visibleStructures, visibleArt, visibleFast = 0, 0, 0
	for _, enemy in ipairs(bot.visibleEnemies or {}) do
		if enemy.kind == "fac" or enemy.kind == "fac2" or enemy.kind == "fac3" or enemy.kind == "mex" then visibleStructures = visibleStructures + 1 end
		if enemy.kind == "art" or enemy.kind == "art2" or enemy.kind == "art3" then visibleArt = visibleArt + 1 end
		if enemy.kind == "raider" or enemy.kind == "raider2" then visibleFast = visibleFast + 1 end
	end

	local totalUnits = Count(bot, "raider") + Count(bot, "raider2") + Count(bot, "raider3")
		+ Count(bot, "assault") + Count(bot, "assault2") + Count(bot, "assault3")
		+ Count(bot, "art") + Count(bot, "art2") + Count(bot, "art3")
		+ Count(bot, "heavy") + Count(bot, "heavy2") + Count(bot, "heavy3")
	local heavyCount = Count(bot, "heavy") + Count(bot, "heavy2") + Count(bot, "heavy3")
	local candidates, sum = {}, 0
	for _, base in ipairs(ROLE_BASES) do
		local kind = base .. (tier > 1 and tostring(tier) or "")
		local defID = F[kind]
		if defID and CanFactoryBuild(factory, defID) then
			local s = statsOf[defID] or {}
			local cost = max(1, s.metal or 1)
			local affordable = res.m >= max(70, cost * 0.62) and res.e >= max(60, (s.energy or 0) * 0.45)
			if tier > 1 and res.m < cost * 0.8 then affordable = false end
			if base == "heavy" and (frame < 12000 or res.m < cost * 1.25 or res.mi < 9 or heavyCount >= 2 + floor(frame / 18000)) then affordable = false end
			if base == "art" and res.m < cost * 0.7 then affordable = false end
			if affordable then
				local desired = doctrine[base] or 0.2
				local currentShare = roleValue[base] / max(1, armyValue)
				local deficit = max(0, desired - currentShare)
				local baseWeight = (0.25 + deficit * 5.2) * (bot.kindMul[base] or 1)
				if base == "raider" and visibleArt > 0 then baseWeight = baseWeight * 1.16 end
				if base == "assault" and visibleFast > 0 then baseWeight = baseWeight * 1.20 end
				if base == "art" and visibleStructures > 0 then baseWeight = baseWeight * 1.12 end
				if base == "art" and bot.fac == "choir" then baseWeight = baseWeight * 1.22 end
				if base == "assault" and (bot.fac == "maw" or bot.fac == "miasma") then baseWeight = baseWeight * 1.12 end
				if base == "assault" and bot.fac == "tympan" then baseWeight = baseWeight * 1.10 end
				-- Favor efficient units when the economy is stressed; expensive tech
				-- is a luxury, not an instruction to stall the factory.
				local efficiency = ((s.dps or 0) * 3 + (s.health or 0) * 0.025 + (s.range or 0) * 0.10 + 1) / cost
				baseWeight = baseWeight * Clamp(efficiency * 32, 0.55, 1.65)
				if res.m < res.ms * 0.22 then baseWeight = baseWeight / (1 + cost / 850) end
				if totalUnits < 5 and base == "raider" then baseWeight = baseWeight * 1.22 end
				if baseWeight > 0 then
					candidates[#candidates + 1] = { def = defID, kind = kind, weight = baseWeight }
					sum = sum + baseWeight
				end
			end
		end
	end

	-- A T3 factory may not have a full T3 roster. Fall back through available
	-- tiers, but never issue a unit its factory cannot build.
	if sum <= 0 and tier == 3 then
		local oldKind = kindOf[UNIT_DEF_ID(factory)]
		if oldKind == "fac3" then
			for _, fallbackTier in ipairs({ 2, 1 }) do
				for _, base in ipairs(ROLE_BASES) do
					local kind = base .. tostring(fallbackTier)
					local defID = F[kind]
					if defID and CanFactoryBuild(factory, defID) then
						local cost = UnitCost(defID)
						if res.m >= max(70, cost * 0.55) then
							candidates[#candidates + 1] = { def = defID, kind = kind, weight = 1 }
							sum = sum + 1
						end
					end
				end
				if sum > 0 then break end
			end
		end
	end

	if sum <= 0 then return nil, nil end
	local pick, run = random() * sum, 0
	for _, c in ipairs(candidates) do
		run = run + c.weight
		if run >= pick then return c.def, c.kind end
	end
	return candidates[#candidates].def, candidates[#candidates].kind
end

local function DesiredAdvancedBuilders(bot, frame, res)
	local t2Factories = Count(bot, "fac2") + Count(bot, "fac3")
	if t2Factories <= 0 or frame < 11000 or res.mi < 8 then return 0 end
	local goal = 1
	if frame > 23000 and res.mi >= 20 then goal = 2 end
	if frame > 36000 and res.mi >= 38 then goal = 3 end
	return min(3, goal)
end

local function FactoryThink(bot, factory, frame, res, units, armyValue)
	if GG.VB_FactoryBusy and GG.VB_FactoryBusy(factory) then return end
	if MaybeUpgrade(bot, factory, frame, res, armyValue) then return end
	local queue = Spring.GetFactoryCommandCount and Spring.GetFactoryCommandCount(factory) or 0
	if type(queue) == "table" then queue = #queue end
	queue = tonumber(queue) or 0
	local queueLimit = (bot.spendMul > 1.25 and 3 or 2)
	if queue >= queueLimit then return end

	local factoryKind = kindOf[UNIT_DEF_ID(factory)] or "fac"
	local factoryTier = factoryKind == "fac3" and 3 or (factoryKind == "fac2" and 2 or 1)

	-- T2 constructors unlock the entire advanced structure set: heavy guns,
	-- burrowing towers and each faction's radar jammer.
	if factoryTier >= 2 then
		local advancedGoal = DesiredAdvancedBuilders(bot, frame, res)
		local advancedDef = defsByFaction[bot.fac] and defsByFaction[bot.fac].con2
		if advancedDef and Total(bot, "con2") < advancedGoal and CanFactoryBuild(factory, advancedDef)
			and res.m > max(350, UnitCost(advancedDef) * 0.85)
			and res.e > 260 and res.eNet > -5 then
			GIVE_ORDER(factory, -advancedDef, {}, {})
			NoteBuild(bot, "con2")
			return
		end
	end

	local builderGoal = DesiredBuilders(bot, frame, res)
	local builders = Count(bot, "com") + Total(bot, "con") + Total(bot, "con2")
	if builders < builderGoal and res.m > 95 and res.e > 120 then
		local conDef = defsByFaction[bot.fac] and defsByFaction[bot.fac].con
		if conDef and CanFactoryBuild(factory, conDef) then
			GIVE_ORDER(factory, -conDef, {}, {})
			NoteBuild(bot, "con")
			return
		end
	end

	local scoutGoal = min(4, 1 + floor(sqrt(mapX * mapX + mapZ * mapZ) / 4300))
	if Total(bot, "scout") < scoutGoal and frame < 25000 and res.m > 70 then
		local scoutDef = defsByFaction[bot.fac] and defsByFaction[bot.fac].scout
		if scoutDef and CanFactoryBuild(factory, scoutDef) then
			GIVE_ORDER(factory, -scoutDef, {}, {})
			NoteBuild(bot, "scout")
			return
		end
	end

	local supportGoal = frame > 15000 and 2 or 1
	if Total(bot, "support") + Total(bot, "support2") + Total(bot, "support3") < supportGoal and res.m > 150 then
		local supportKind = kindOf[UNIT_DEF_ID(factory)] == "fac3" and "support3"
			or (kindOf[UNIT_DEF_ID(factory)] == "fac2" and "support2" or "support")
		local supportDef = defsByFaction[bot.fac] and defsByFaction[bot.fac][supportKind]
		if supportDef and CanFactoryBuild(factory, supportDef) and res.m >= UnitCost(supportDef) * 0.65 then
			GIVE_ORDER(factory, -supportDef, {}, {})
			NoteBuild(bot, supportKind)
			return
		end
	end

	local defID, kind = PickCombatUnit(bot, factory, frame, res, units)
	if not defID then
		-- Fallback to the faction's basic assault/raider if resource thresholds
		-- prevented a sophisticated choice.
		local basic = defsByFaction[bot.fac] and (defsByFaction[bot.fac].assault or defsByFaction[bot.fac].raider)
		if basic and CanFactoryBuild(factory, basic) then defID, kind = basic, kindOf[basic] end
	end
	if defID then
		GIVE_ORDER(factory, -defID, {}, {})
		NoteBuild(bot, kind or kindOf[defID])
	end
end

--------------------------------------------------------------------------------
-- Scouting, tactical defense, waves and veteran preservation
--------------------------------------------------------------------------------

local function ScoutThink(bot, scouts, frame)
	for _, unitID in ipairs(scouts) do
		if IsIdle(unitID) then
			local target
			local visible = SelectEnemyTarget(bot, true, bot.ex or bot.bx, bot.ez or bot.bz)
			if visible and random() < 0.65 then
				target = { x = visible.x, z = visible.z }
			else
				-- A last-seen contact is a scouting clue, never an attack target. This
				-- preserves fog-of-war while letting scouts revisit important sightings.
				local clue, clueScore
				for _, contact in pairs(bot.enemyMemory or {}) do
					local age = frame - contact.frame
					if age <= INTEL_LIFETIME then
						local priority = (contact.kind == "fac" or contact.kind == "fac2" or contact.kind == "fac3") and 5
							or (contact.kind == "mex" or contact.kind == "con") and 4 or 1
						local score = priority / (1 + age / 240)
						if not clueScore or score > clueScore then clueScore, clue = score, contact end
					end
				end
				if clue then target = { x = clue.x, z = clue.z } end
			end
			if not target and #spots > 0 then
				-- Sweep a rotating sequence of known metal deposits; it reveals
				-- expansion and avoids repeatedly circling one enemy start.
				bot.scoutIndex = (bot.scoutIndex or 0) % #spots + 1
				local spot = spots[bot.scoutIndex]
				target = { x = spot.x, z = spot.z }
			elseif not target then
				local enemy = ClosestEnemyStart(bot)
				target = enemy or { x = random() * mapX, z = random() * mapZ }
			end
			local tx = Clamp(target.x + random(-160, 160), 80, mapX - 80)
			local tz = Clamp(target.z + random(-160, 160), 80, mapZ - 80)
			GIVE_ORDER(unitID, CMD_MOVE, { tx, Spring.GetGroundHeight(tx, tz), tz }, {})
		end
	end
end

local function LocalThreat(bot, x, z, radius)
	local danger, nearest = 0, nil
	local r2 = radius * radius
	for _, enemy in ipairs(bot.visibleEnemies or {}) do
		local d2 = Dist2(x, z, enemy.x, enemy.z)
		if d2 < r2 then
			local role = RoleOf(enemy.kind)
			local kind = enemy.kind
			if role or kind == "com" or kind == "def1" or kind == "def2" or kind == "def3" then
				local d = sqrt(max(1, d2))
				local structureScale = (kind == "def1" and 0.35) or ((kind == "def2" or kind == "def3") and 0.70) or 1
				danger = danger + max(35, enemy.cost * structureScale) / (1 + d / 260)
				if not nearest or d < nearest.d then nearest = { id = enemy.id, x = enemy.x, y = enemy.y, z = enemy.z, d = d } end
			end
		end
	end
	return danger, nearest
end

local function ArmyThink(bot, units, frame, armyValue)
	local army, raiders = {}, {}
	local value, n = 0, 0
	local skill = SKILL[bot.skill] or SKILL[2]
	local homeThreat = VisibleEnemyValue(bot, bot.bx, bot.bz, 1250)

	for _, unitID in ipairs(units) do
		local defID = UNIT_DEF_ID(unitID)
		local kind = kindOf[defID]
		if ARMY_KINDS[kind] and IsBuilt(unitID) then
			local hp, maxHP = UNIT_HEALTH(unitID)
			local x, _, z = UNIT_POS(unitID)
			if hp and maxHP and maxHP > 0 and x then
				local frac = hp / maxHP
				local xp = Spring.GetUnitExperience and (Spring.GetUnitExperience(unitID) or 0) or 0
				local threat = LocalThreat(bot, x, z, 590)
				local retreatFrame = bot.retreat[unitID]
				local veteran = xp >= 0.075
				local retreatThreshold = skill.retreat + (veteran and 0.12 or 0)
				if kind == "com" then retreatThreshold = 0.42 end
				if retreatFrame then
					if frac > 0.68 or frame - retreatFrame > 2100 then
						bot.retreat[unitID] = nil
						retreatFrame = nil
				end
				end
				if not retreatFrame and frac < retreatThreshold and threat > (veteran and 120 or 190) then
					bot.retreat[unitID] = frame
					GIVE_ORDER(unitID, CMD_MOVE, { bot.bx + 100, Spring.GetGroundHeight(bot.bx + 100, bot.bz), bot.bz }, {})
					retreatFrame = frame
				end
				if not retreatFrame then
					army[#army + 1] = unitID
					n = n + 1
					value = value + UnitCost(defID)
					if kind == "raider" or kind == "raider2" or kind == "raider3" then raiders[#raiders + 1] = unitID end
				end
			end
		end
	end

	-- Emergency defence: divert nearby units to intercept a visible incursion.
	if homeThreat > 0 and frame - bot.lastDefend > 210 then
		local intruder = SelectEnemyTarget(bot, false, bot.bx, bot.bz)
		if intruder and Dist2(intruder.x, intruder.z, bot.bx, bot.bz) < 1450 * 1450 then
			local sent = 0
			for _, unitID in ipairs(army) do
				local x, _, z = UNIT_POS(unitID)
				if x and Dist2(x, z, bot.bx, bot.bz) < 1750 * 1750 then
					GIVE_ORDER(unitID, CMD_ATTACK, { intruder.id }, {})
					sent = sent + 1
				end
			end
			if sent > 0 then bot.lastDefend = frame; Log(bot, "defending home against visible contact") end
		end
	end

	-- The threshold adapts to skill, game length and observed wave outcomes.
	local threshold = (1450 + min(1700, frame / 20)) * skill.wave * (bot.attackMul or 1)
	local minimumUnits = bot.skill == 3 and 5 or 7
	local interval = bot.skill == 3 and 720 or 960
	local target = SelectEnemyTarget(bot, false, bot.fx, bot.fz)
	local fallbackStart = (not target) and ClosestEnemyStart(bot) or nil
	if not target and fallbackStart then
		target = { x = fallbackStart.x, z = fallbackStart.z, y = Spring.GetGroundHeight(fallbackStart.x, fallbackStart.z), kind = "enemy base" }
	end

	if value >= threshold and n >= minimumUnits and target and frame - bot.lastAttack >= interval then
		bot.wave = bot.wave + 1
		bot.lastAttack = frame
		bot.attackTarget = target.id
		bot.waveMark = { frame = frame, killed = bot.stats.killed, lost = bot.stats.lost, value = value }
		for _, unitID in ipairs(army) do
			-- One common target is especially important to Tympan Resonance:
			-- several different Tympan weapons hitting the same target amplify damage.
			if target.id then
				GIVE_ORDER(unitID, CMD_ATTACK, { target.id }, {})
			else
				GIVE_ORDER(unitID, CMD_FIGHT, { target.x, target.y or Spring.GetGroundHeight(target.x, target.z), target.z }, {})
			end
		end
		Log(bot, "wave " .. bot.wave .. ": " .. n .. " units / " .. floor(value) .. " metal vs " .. tostring(target.kind))
		return
	end

	-- Raiders make low-risk economy raids instead of blindly following the main blob.
	local raidTarget = SelectEnemyTarget(bot, true, bot.fx, bot.fz)
	if raidTarget and frame - bot.lastScout > 420 then
		local danger = VisibleEnemyValue(bot, raidTarget.x, raidTarget.z, 560)
		if danger < max(250, value * 0.60) then
			for _, unitID in ipairs(raiders) do
				if IsIdle(unitID) then GIVE_ORDER(unitID, CMD_ATTACK, { raidTarget.id }, {}) end
			end
			bot.lastScout = frame
		end
	end

	-- Re-form idle units at a forward rally point; do not dribble single units into
	-- an enemy army. After the first wave, idle reinforcements join the current fight.
	local idle = {}
	for _, unitID in ipairs(army) do if IsIdle(unitID) then idle[#idle + 1] = unitID end end
	if #idle >= 3 and frame - bot.lastAttack > 240 then
		local liveTarget
		for _, contact in ipairs(bot.visibleEnemies or {}) do
			if contact.id == bot.attackTarget then liveTarget = contact; break end
		end
		if liveTarget then
			for _, unitID in ipairs(idle) do GIVE_ORDER(unitID, CMD_ATTACK, { liveTarget.id }, {}) end
		elseif bot.wave > 0 and target then
			for _, unitID in ipairs(idle) do
				if target.id then GIVE_ORDER(unitID, CMD_ATTACK, { target.id }, {})
				else GIVE_ORDER(unitID, CMD_FIGHT, { target.x, target.y or Spring.GetGroundHeight(target.x, target.z), target.z }, {}) end
			end
		else
			local rx, rz = (bot.bx + bot.fx) * 0.5, (bot.bz + bot.fz) * 0.5
			for _, unitID in ipairs(idle) do
				local ux, _, uz = UNIT_POS(unitID)
				if ux and Dist2(ux, uz, rx, rz) > 360 * 360 then
					GIVE_ORDER(unitID, CMD_MOVE, { rx, Spring.GetGroundHeight(rx, rz), rz }, {})
				end
			end
		end
	end
end

local function SupportThink(bot, supports, units, res, frame)
	local anchor, anchorScore
	for _, unitID in ipairs(units) do
		local defID = UNIT_DEF_ID(unitID)
		local role = RoleOf(kindOf[defID])
		if role and IsBuilt(unitID) then
			local s = statsOf[defID] or {}
			local hp, maxHP = UNIT_HEALTH(unitID)
			local health = (hp and maxHP and maxHP > 0) and hp / maxHP or 1
			local score = (s.metal or 0) + (s.dps or 0) * 2
			if health < 0.5 then score = score * 0.6 end
			if not anchorScore or score > anchorScore then anchorScore, anchor = score, unitID end
		end
	end
	for _, unitID in ipairs(supports) do
		local defID = UNIT_DEF_ID(unitID)
		local s = statsOf[defID] or {}
		local repairTarget
		if s.canRepair then
			-- Support units constantly reassess local damage, even while guarding.
			-- A repair order may therefore interrupt a passive guard order.
			repairTarget = FindRepairTarget(bot, unitID, units, frame, 900, 0.94)
		end
		if repairTarget then
			IssueRepair(bot, unitID, repairTarget, frame)
		else
			bot.repairOrders[unitID] = nil
			if IsIdle(unitID) then
				if s.canReclaim and (res.e < res.es * 0.70 or res.eNet < -2) then
					if not SendToReclaim(bot, unitID, res, frame) and anchor then
						GIVE_ORDER(unitID, CMD_GUARD, { anchor }, {})
					end
				elseif anchor then
					GIVE_ORDER(unitID, CMD_GUARD, { anchor }, {})
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Online learning from trades and resource behavior
--------------------------------------------------------------------------------

local function Learn(bot, frame)
	for _, role in ipairs(ROLE_BASES) do
		local killed, lost = bot.killedBy[role] or 0, bot.lostBy[role] or 0
		if killed + lost > 350 then
			local target = Clamp((killed + 180) / (lost + 180), 0.55, 1.85)
			bot.kindMul[role] = Clamp((bot.kindMul[role] or 1) * 0.70 + target * 0.30, 0.62, 1.55)
		end
	end
	local winFrames = frame - bot.winMark.frame
	if winFrames > 0 then
		local stallRate = (bot.stats.stallFrames - bot.winMark.stall) / winFrames
		local floatRate = (bot.stats.floatFrames - bot.winMark.float) / winFrames
		if stallRate > 0.16 then bot.solarMul = min(1.75, bot.solarMul * 1.12)
		elseif stallRate < 0.025 then bot.solarMul = max(0.88, bot.solarMul * 0.97) end
		if floatRate > 0.23 then bot.spendMul = min(1.8, bot.spendMul * 1.12)
		elseif floatRate < 0.04 then bot.spendMul = max(0.82, bot.spendMul * 0.97) end
	end
	bot.winMark = { frame = frame, stall = bot.stats.stallFrames, float = bot.stats.floatFrames }
	Log(bot, string.format("learn: attack %.2f solar %.2f spend %.2f", bot.attackMul, bot.solarMul, bot.spendMul))
end

local function ReviewWave(bot, frame)
	local mark = bot.waveMark
	if not mark or frame - mark.frame < WAVE_REVIEW then return end
	local lost = bot.stats.lost - mark.lost
	local killed = bot.stats.killed - mark.killed
	if lost > mark.value * 0.62 and killed < lost then
		bot.attackMul = min(1.85, bot.attackMul * 1.18)
		bot.stats.badWaves = bot.stats.badWaves + 1
		Log(bot, "wave review: poor trade, raising attack threshold")
	elseif killed > 0 and killed >= lost * 1.35 then
		bot.attackMul = max(0.62, bot.attackMul * 0.91)
		bot.stats.goodWaves = bot.stats.goodWaves + 1
		Log(bot, "wave review: good trade, lowering attack threshold")
	end
	bot.waveMark = nil
end

--------------------------------------------------------------------------------
-- Gadget lifecycle and callbacks
--------------------------------------------------------------------------------

function gadget:Initialize()
	IndexUnitDefs()
end

function gadget:GameStart()
	ScanMetalSpots()
	for _, teamID in ipairs(TEAM_LIST()) do
		if IsBotTeam(teamID) then
			local bot = NewBot(teamID)
			if bot then
				bots[teamID] = bot
				Log(bot, "activated; skill " .. bot.skill .. ", map spots " .. #spots)
			end
		end
	end
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	local bot = bots[unitTeam]
	if bot then OnUnitCreated(bot, kindOf[unitDefID]) end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
	for _, bot in pairs(bots) do
		bot.retreat[unitID] = nil
		bot.repairClaims[unitID] = nil
		bot.repairOrders[unitID] = nil
		-- A destroyed repairer must not leave a 60-second claim on its target.
		for target, claim in pairs(bot.repairClaims) do
			if claim.builder == unitID then bot.repairClaims[target] = nil end
		end
		for builder, target in pairs(bot.repairOrders) do
			if target == unitID then bot.repairOrders[builder] = nil end
		end
	end
	local cost = UnitCost(unitDefID)
	if cost <= 0 then return end
	local victim = bots[unitTeam]
	if victim then
		local unfinished = Spring.GetUnitIsBeingBuilt and Spring.GetUnitIsBeingBuilt(unitID)
		local progress = select(5, UNIT_HEALTH(unitID))
		if not unfinished and (progress == nil or progress >= 1) then
			victim.stats.lost = victim.stats.lost + cost
			local role = RoleOf(kindOf[unitDefID])
			if role then victim.lostBy[role] = (victim.lostBy[role] or 0) + cost end
		end
	end
	if attackerTeam and attackerTeam ~= unitTeam and bots[attackerTeam] then
		local killer = bots[attackerTeam]
		local victimBot = bots[unitTeam]
		local allied = false
		if victimBot then allied = victimBot.ally == killer.ally
		elseif Spring.AreTeamsAllied then allied = Spring.AreTeamsAllied(attackerTeam, unitTeam) end
		if not allied then
			killer.stats.killed = killer.stats.killed + cost
			local role = attackerDefID and RoleOf(kindOf[attackerDefID])
			if role then killer.killedBy[role] = (killer.killedBy[role] or 0) + cost end
		end
	end
end

function gadget:GameFrame(frame)
	if frame % TICK ~= 13 then return end
	for teamID, bot in pairs(bots) do
		local units = TEAM_UNITS(teamID) or {}
		PrunePending(bot, frame)
		PruneRepairClaims(bot, frame)
		if not bot.fac then
			for _, unitID in ipairs(units) do
				local faction = factionOf[UNIT_DEF_ID(unitID)]
				if faction then bot.fac = faction; break end
			end
			if bot.fac then GetEnemyStarts(bot); Log(bot, "faction identified: " .. tostring(bot.fac)) end
		end
		if bot.fac then
			if frame % 1800 == 13 then GetEnemyStarts(bot) end
			local res = ReadResources(teamID)
			EconomyStress(bot, res, frame)
			RefreshEnemyIntel(bot, frame)
			if frame % 300 == 13 then RefreshSpotOwners(bot, frame) end
			if frame - bot.lastLearn >= LEARN_INTERVAL then
				bot.lastLearn = frame
				Learn(bot, frame)
			end
			ReviewWave(bot, frame)

			local builders, factories, supports, scouts = {}, {}, {}, {}
			local completed = {}
			local commander
			for _, unitID in ipairs(units) do
				local defID = UNIT_DEF_ID(unitID)
				local kind = kindOf[defID]
				if IsBuilt(unitID) then
					completed[#completed + 1] = unitID
					if BUILDER_KINDS[kind] then
						builders[#builders + 1] = unitID
						if kind == "com" then commander = unitID end
					elseif FACTORY_KINDS[kind] then factories[#factories + 1] = unitID
					elseif SUPPORT_KINDS[kind] then supports[#supports + 1] = unitID
					elseif kind == "scout" then scouts[#scouts + 1] = unitID end
				end
			end
			if commander then
				local cx, _, cz = UNIT_POS(commander)
				if cx then
					bot.commanderX, bot.commanderZ = cx, cz
					local hp, maxHP = UNIT_HEALTH(commander)
					local danger = VisibleEnemyValue(bot, cx, cz, 980)
					if hp and maxHP and maxHP > 0 and hp / maxHP < 0.43 and danger > 0
						and frame - bot.lastCommanderRetreat > 240 then
						-- Do not leave a commander exposed merely because it has an active
						-- construction/guard order; retreat is an interrupt, not an idle task.
						local tx, tz = bot.bx, bot.bz
						GIVE_ORDER(commander, CMD_MOVE, { tx, Spring.GetGroundHeight(tx, tz), tz }, {})
						bot.lastCommanderRetreat = frame
						Log(bot, "commander emergency retreat")
					end
				end
			end

			local armyValue = CombatMetalValue(bot, completed)
			-- Idle builders are independently tasked. Pending reservations and the
			-- per-team economy snapshot prevent duplicate construction orders.
			for i, builder in ipairs(builders) do
				if IsIdle(builder) then BuilderThink(bot, builder, frame, res, completed, i) end
			end
			for _, factory in ipairs(factories) do FactoryThink(bot, factory, frame, res, completed, armyValue) end
			SupportThink(bot, supports, completed, res, frame)
			ScoutThink(bot, scouts, frame)
			ArmyThink(bot, completed, frame, armyValue)
		end
	end
end

function gadget:GameOver(winners)
	local won = {}
	for _, allyTeam in ipairs(winners or {}) do won[allyTeam] = true end
	for teamID, bot in pairs(bots) do
		Spring.Echo(string.format(
			"[gpt] result team=%d won=%d waves=%d good=%d bad=%d killed=%.0f lost=%.0f attackMul=%.2f",
			teamID, won[bot.ally] and 1 or 0, bot.wave, bot.stats.goodWaves, bot.stats.badWaves,
			bot.stats.killed, bot.stats.lost, bot.attackMul))
	end
end
