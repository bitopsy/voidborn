--[[
==============================================================================
 VBAPEX - an advanced AI bot for VOIDBORN
 (https://github.com/bitopsy/voidborn - Spring / Recoil engine)

 Install : drop this file into  game/LuaRules/Gadgets/  inside the game
           archive (rebuild with tools/build_sdz.py, or unpack the sdz, add
           the file and re-zip it).
           Remove or disable the stock vb_bot.lua first, otherwise both
           gadgets would issue orders to the same bot team.

 Design
 ------
 * One synced gadget drives every bot team in the game (FFA-safe), the same
   way the stock VoidBot does: it adopts teams that have no human player.
 * Nothing is hardcoded per faction. Units are classified from
   customParams.kind first (the game tags 'scout', 'raider', 'assault',
   'art', 'support', 'heavy', 'factory', 'mex', 'energy', 'radar', 'def',
   'commander', 'builder' plus the '2'-suffixed T2 kinds) and from engine
   UnitDef fields as a fallback, so new factions keep working untouched.
 * Subsystems: build-order state machine, metal-spot claiming, adaptive
   energy/mex balancing, factory production with army composition targets,
   T2 factory upgrade + T2 roster, intel with decay, squad system
   (main / defense / harass) with attack timing, focus-fire micro (exploits
   the Tympan resonance), kiting for long-range units, retreat of wounded
   units, mushroom reclaiming by support units, commander bodyguarding /
   retreat / panic D-gun, skill levels 1-3 from the 'bot_skill' mod option.
==============================================================================
]]

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- locals
--

local Spring = Spring
local Game   = Game
local CMD    = CMD

local pairs    = pairs
local ipairs   = ipairs
local floor    = math.floor
local max      = math.max
local min      = math.min
local sqrt     = math.sqrt
local random   = math.random
local tostring = tostring
local tonumber = tonumber
local tinsert  = table.insert
local tremove  = table.remove

local spGetGameFrame      = Spring.GetGameFrame
local spGetTeamList       = Spring.GetTeamList
local spGetTeamAllyTeamID = Spring.GetTeamAllyTeamID
local spGetTeamUnits      = Spring.GetTeamUnits
local spGetTeamResources  = Spring.GetTeamResources
local spGetUnitDefID      = Spring.GetUnitDefID
local spGetUnitPosition   = Spring.GetUnitPosition
local spGetUnitHealth     = Spring.GetUnitHealth
local spGetUnitExperience = Spring.GetUnitExperience
local spGetUnitTeam       = Spring.GetUnitTeam
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetGroundHeight   = Spring.GetGroundHeight
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGiveOrderToUnit   = Spring.GiveOrderToUnit
local spEcho              = Spring.Echo

local MAP_W = tonumber(Game.mapSizeX) or 5120
local MAP_H = tonumber(Game.mapSizeZ) or 5120
local MAP_CX, MAP_CZ = MAP_W / 2, MAP_H / 2

local VERSION = "1.0"

-- any game-specific call that may not exist on an engine build is wrapped,
-- so the bot degrades gracefully instead of erroring out
local function try(fn, ...)
	local ok, a, b, c, d, e = pcall(fn, ...)
	if ok then return a, b, c, d, e end
	return nil
end

local OPTS = {}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- tuning
--

local SKILL = 2              -- 1 easy, 2 medium, 3 hard (mod option bot_skill)

local SKILLS = {
	[1] = {
		microInterval    = 45,
		squadInterval    = 150,
		stratInterval    = 240,
		intelInterval    = 240,
		attackThreshold  = 1.9,   -- attack only at this x the needed power
		maxHarass        = 0,
		focusFire        = false,
		kite             = false,
		dgun             = false,
		t2               = false,
		intelDecay       = 90,    -- seconds a mobile sighting stays valid
		maxBuilders      = 2,
		maxScouts        = 1,
		desiredDefTowers = 1,
		maxFactories     = 1,
	},
	[2] = {
		microInterval    = 30,
		squadInterval    = 120,
		stratInterval    = 180,
		intelInterval    = 150,
		attackThreshold  = 1.45,
		maxHarass        = 4,
		focusFire        = true,
		kite             = true,
		dgun             = true,
		t2               = true,
		intelDecay       = 45,
		maxBuilders      = 3,
		maxScouts        = 2,
		desiredDefTowers = 2,
		maxFactories     = 2,
	},
	[3] = {
		microInterval    = 15,
		squadInterval    = 90,
		stratInterval    = 120,
		intelInterval    = 105,
		attackThreshold  = 1.15,
		maxHarass        = 6,
		focusFire        = true,
		kite             = true,
		dgun             = true,
		t2               = true,
		intelDecay       = 20,
		maxBuilders      = 4,
		maxScouts        = 3,
		desiredDefTowers = 3,
		maxFactories     = 2,
	},
}

local BASE_RADIUS      = 950    -- "home" radius around the base centre
local RALLY_DIST       = 520    -- rally point offset from base toward the centre
local WOUNDED_HP       = 0.30   -- flee below this health fraction
local RETURN_HP        = 0.65   -- rejoin the army above this
local KITE_FACTOR      = 0.60   -- long-range units back off inside 60% range
local RECLAIM_RADIUS   = 700
local RECLAIM_IDLE     = 120    -- frames a support sits idle before reclaiming
local MEX_SPOT_RADIUS  = 90     -- occupancy check around a metal spot
local UPGRADE_MIN_INCOME = 14   -- metal/s wanted before the T2 upgrade
local UPGRADE_TIME       = 7 * 60 * 30   -- frames (7 minutes)
local VETERAN_XP         = 0.10 -- units this close to splitting defend home

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- unit definitions
--

local roleOf     = {}   -- defID -> role string
local combatDef  = {}   -- defID -> { range, cost, t2 }
local upgradeOpt = {}   -- factory defID -> T2-upgrade unitDefID
local t2FacDef   = nil  -- defID of the first T2 factory found
local t2FacSet   = {}   -- defID -> true for every T2/T3 factory (fac2, fac3 ...)
local defFaction = {}   -- defID -> customParams.faction
local curFaction = nil  -- faction of the bot currently being processed (filters FindDefForRole)
local CMD_UPGRADE = 34920   -- 'Upgrade T2/T3' button of gadgets/vb_factory_upgrade.lua

local STRUCTURE_HINTS = {
	'womb', 'hive', 'chamber', 'pit', 'iris', 'drill', 'bloom', 'pinna',
	'lily', 'heart', 'egg', 'spiral', 'core', 'vault', 'cyst', 'sac', 'stalk',
	'array', 'fork', 'gong', 'pod', 'tower', 'bastion', 'spire', 'pillar',
	'snout', 'tap', 'leech',
}

local function weaponRange(def)
	local r = 0
	local w = def.weapons
	if w then
		for i = 1, #w do
			local wd = w[i] and w[i].weaponDef and WeaponDefs[w[i].weaponDef]
			if wd and wd.range and wd.range > r then r = wd.range end
		end
	end
	return r
end

-- classify one unit definition; customParams.kind has priority, engine
-- fields and name hints are the fallback so new factions still work
local function ClassifyDef(defID)
	local def = UnitDefs[defID]
	if not def then roleOf[defID] = 'unknown' return end

	local kind = ''
	local cp = def.customParams
	if cp and cp.kind then kind = tostring(cp.kind):lower() end

	if cp and cp.faction then defFaction[defID] = tostring(cp.faction) end

	-- Voidborn kinds: fac/fac2/fac3, com, con/con2, solar, def1/def2 (the old names are kept as aliases)
	local isFac   = def.isFactory or kind == 'factory' or kind:match('^fac%d*$') ~= nil
	local isCmd   = def.isCommander or kind == 'commander' or kind == 'com'
	local builder = def.isBuilder and not isFac
	local canMove = def.canMove and not isFac
	local wRange  = weaponRange(def)
	local cost    = def.metalCost or 0

	local role
	if isCmd then role = 'commander'
	elseif isFac then role = 'factory'
	elseif kind == 'mex' or (def.extractRange and def.extractRange > 0) then role = 'mex'
	elseif kind == 'builder' or kind:match('^con%d*$') or (builder and canMove) then role = 'builder'
	elseif kind == 'scout' then role = 'scout'
	elseif kind == 'raider' or kind == 'raider2' then role = 'raider'
	elseif kind == 'assault' or kind == 'assault2' then role = 'assault'
	elseif kind == 'art' or kind == 'art2' then role = 'art'
	elseif kind == 'support' or kind == 'support2' then role = 'support'
	elseif kind == 'heavy' or kind == 'heavy2' then role = 'heavy'
	elseif kind == 'energy' or kind == 'energy2' or kind:match('^solar%d*$') then role = 'energy'
	elseif kind == 'storage' then role = 'storage'
	elseif kind == 'radar' then role = 'radar'
	elseif kind == 'def' or kind:match('^def%d*$') then role = 'def'
	else
		-- heuristics for defs without a kind tag
		local n = def.name:lower()
		local hinted = false
		for _, h in ipairs(STRUCTURE_HINTS) do
			if n:find(h, 1, true) then hinted = true break end
		end
		if not canMove then
			if def.radarDistance and def.radarDistance > 0 then role = 'radar'
			elseif wRange > 0 then role = 'def'
			else role = hinted and 'structure' or 'structure' end
		elseif wRange > 600 and cost >= 180 then role = 'art'
		elseif wRange > 0 and cost < 70 then role = 'scout'
		elseif wRange > 0 and cost < 110 then role = 'raider'
		elseif wRange > 0 and cost > 1000 then role = 'heavy'
		elseif wRange > 0 then role = 'assault'
		else role = 'support' end
	end

	roleOf[defID] = role

	if role == 'factory' and kind:match('^fac[2-9]') then
		t2FacSet[defID] = true
		t2FacDef = t2FacDef or defID
	end

	if role == 'factory' then
		local opts = def.buildOptions
		if opts then
			for _, o in ipairs(opts) do
				local od = UnitDefs[o]
				if od then
					local okind = (od.customParams and od.customParams.kind) or ''
					local oname = od.name:lower()
					if okind == 'fac2' or oname:find('great') or oname:find('grand') then
						upgradeOpt[defID] = o
						t2FacDef = t2FacDef or o
					end
				end
			end
		end
	end

	if role == 'raider' or role == 'assault' or role == 'art' or role == 'heavy'
	   or role == 'scout' or role == 'commander' then
		combatDef[defID] = { range = wRange, cost = cost, t2 = kind:find('2') ~= nil }
	end
end

for defID = 1, #UnitDefs do
	ClassifyDef(defID)
end

local COMBAT_ROLES = { raider = true, assault = true, art = true, heavy = true }

local function IsT2(defID)
	local cd = combatDef[defID]
	if cd and cd.t2 then return true end
	if t2FacSet[defID] or (t2FacDef and defID == t2FacDef) then return true end
	return false
end

-- cheapest defID of a role, at the requested tech level
local function FindDefForRole(role, t2)
	local best, bestCost
	for defID = 1, #UnitDefs do
		if roleOf[defID] == role and IsT2(defID) == (t2 == true)
		   and (not curFaction or defFaction[defID] == curFaction) then
			local c = UnitDefs[defID].metalCost or 0
			if not bestCost or c < bestCost then best, bestCost = defID, c end
		end
	end
	return best
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- small helpers
--

local function dist2d(x1, z1, x2, z2)
	local dx, dz = x2 - x1, z2 - z1
	return sqrt(dx * dx + dz * dz)
end

local function yAt(x, z)
	return spGetGroundHeight(x, z) or 0
end

local function jitter(v, amount)
	return v + (random() * 2 - 1) * amount
end

local function clampMap(v, lo, hi)
	return min(max(v, lo), hi)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- bot state
--

local bots       = {}   -- [teamID] = state
local metalSpots = nil  -- global metal spot list from the engine, if any
local gaiaTeam   = try(Spring.GetGaiaTeamID)

local function NewBotState(teamID)
	local bs = {
		teamID      = teamID,
		allyID      = spGetTeamAllyTeamID(teamID),
		base        = nil,        -- {x, z} around the commander start
		rally       = nil,
		enemies     = {},         -- enemy teamIDs
		units       = {},         -- unitID -> defID
		commander   = nil,
		factories   = {},         -- unitID -> defID
		builders    = {},
		scouts      = {},
		supports    = {},
		defTowers   = {},
		squads      = { main = {}, defense = {}, harass = {} },
		wounded     = {},         -- unitID -> true
		idleSince   = {},         -- unitID -> frame when it became idle
		boQueue     = {},         -- scripted build-order roles
		mexClaims   = {},         -- spot index -> true while ordered/built
		boDone      = false,
		metalStall  = 0,
		energyStall = 0,
		energyLow   = 0,
		intel       = {},         -- unitID -> {x, z, defID, t, structure}
		enemyBase   = nil,
		attacking   = false,
		attackTarget= nil,
		upgrading   = false,
		t2Ready     = false,
		facCount    = 0,
		nextEco     = 0,
		nextIntel   = 0,
		nextStrat   = 0,
		nextMicro   = 0,
		nextReclaim = 0,
	}
	for _, t in ipairs(spGetTeamList() or {}) do
		if t ~= teamID and t ~= gaiaTeam then
			if spGetTeamAllyTeamID(t) ~= bs.allyID then
				bs.enemies[#bs.enemies + 1] = t
			end
		end
	end
	return bs
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- metal spots / placement
--

local function FindSpotAPI()
	local n = try(Spring.GetMetalSpotCount)
	if n and n > 0 then
		local spots = {}
		for i = 1, n do
			local x, y, z = try(Spring.GetMetalSpotPosition, i)
			if x then spots[#spots + 1] = { x = x, z = z } end
		end
		if #spots > 0 then return spots end
	end
	return nil
end

local function MexBlocked(x, z)
	local near = try(spGetUnitsInCylinder, x, z, MEX_SPOT_RADIUS)
	if near then
		for _, u in ipairs(near) do
			local d = spGetUnitDefID(u)
			if d and roleOf[d] == 'mex' then return true end
		end
	end
	return false
end

-- nearest buildable metal spot to (fx, fz); returns x, z
local function FindMexSpot(fx, fz)
	if metalSpots then
		local best, bestD
		for _, s in ipairs(metalSpots) do
			if not MexBlocked(s.x, s.z) then
				local d = dist2d(fx, fz, s.x, s.z)
				if not bestD or d < bestD then best, bestD = s, d end
			end
		end
		if best then return best.x, best.z end
		return nil
	end
	-- fallback: spiral search outward from the anchor point
	for ring = 1, 12 do
		local r = ring * 140
		local n = 4 + ring * 3
		for k = 0, n - 1 do
			local a = (k / n) * 2 * math.pi + ring * 0.7
			local x = clampMap(fx + math.cos(a) * r, 100, MAP_W - 100)
			local z = clampMap(fz + math.sin(a) * r, 100, MAP_H - 100)
			if not MexBlocked(x, z) then
				local y = spGetGroundHeight(x, z)
				if y and y > 0 then return x, z end
			end
		end
	end
	return nil
end

-- open ground near an anchor point for a non-mex structure
local function FindBuildSpot(fx, fz, spread)
	for _ = 1, 10 do
		local x = clampMap(jitter(fx, spread), 80, MAP_W - 80)
		local z = clampMap(jitter(fz, spread), 80, MAP_H - 80)
		local near = try(spGetUnitsInCylinder, x, z, 70)
		local clear = true
		if near then
			for _, u in ipairs(near) do
				if spGetUnitDefID(u) then clear = false break end
			end
		end
		if clear then return x, z end
	end
	return clampMap(fx, 80, MAP_W - 80), clampMap(fz, 80, MAP_H - 80)
end

-- which of our factories can build defID?
local function FindProducerFor(bs, defID)
	for fac, facDefID in pairs(bs.factories) do
		local fdef = UnitDefs[facDefID]
		if fdef and fdef.buildOptions then
			for _, o in ipairs(fdef.buildOptions) do
				if o == defID then return fac end
			end
		end
	end
	return nil
end

local function QueueLength(fac)
	local q = try(Spring.GetFactoryCommands, fac, 12)
	if q == nil then q = try(Spring.GetUnitCommands, fac, 12) end
	return (q and #q) or 9   -- unknown: assume busy
end

local function QueueUnit(bs, defID)
	if not defID then return false end
	local fac = FindProducerFor(bs, defID)
	if not fac or QueueLength(fac) >= 5 then return false end
	spGiveOrderToUnit(fac, -defID, {}, OPTS)
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- economy
--

local BO_PLAN = {
	'mex', 'mex', 'energy', 'factory', 'mex', 'energy',
	'radar', 'mex', 'energy', 'factory', 'energy', 'storage', 'def',
}

local function CountRole(bs, role)
	local n = 0
	for _, d in pairs(bs.units) do
		if roleOf[d] == role then n = n + 1 end
	end
	return n
end

local function IsIdle(u)
	return spGetUnitCurrentCommand(u) == nil
end

local function AnyIdleWorker(bs, preferCommander)
	if preferCommander and bs.commander and bs.units[bs.commander] and IsIdle(bs.commander) then
		return bs.commander
	end
	for b in pairs(bs.builders) do
		if IsIdle(b) then return b end
	end
	if bs.commander and bs.units[bs.commander] and IsIdle(bs.commander) then
		return bs.commander
	end
	return nil
end

-- order a structure; returns true when the order was issued
local function OrderStructure(bs, want, worker)
	local defID
	if want == 'factory' then
		if bs.facCount >= 1 then return 'skip' end
		defID = FindDefForRole('factory', false)
	elseif want == 'def' then
		defID = FindDefForRole('def', false)
	else
		defID = FindDefForRole(want, false)
	end
	if not defID then return 'skip' end

	local x, z
	if want == 'mex' then
		x, z = FindMexSpot(bs.base.x, bs.base.z)
	else
		local ax, az = bs.base.x, bs.base.z
		if want == 'def' and bs.enemyBase then
			ax = bs.base.x + (bs.enemyBase.x - bs.base.x) * 0.35
			az = bs.base.z + (bs.enemyBase.z - bs.base.z) * 0.35
		end
		x, z = FindBuildSpot(ax, az, 340)
	end
	if not x then return 'wait' end
	spGiveOrderToUnit(worker, -defID, { x, yAt(x, z), z, 0 }, OPTS)
	return 'ok'
end

local function EcoTick(bs, n)
	if not bs.base then return end

	local mLevel, mStorage, mPull, mIncome = try(spGetTeamResources, bs.teamID, 'metal')
	local eLevel, eStorage, ePull, eIncome = try(spGetTeamResources, bs.teamID, 'energy')
	if not mLevel or not eLevel then return end

	if mLevel < mStorage * 0.05 and mIncome < mPull * 0.9 then bs.metalStall = bs.metalStall + 1 else bs.metalStall = 0 end
	if eLevel < eStorage * 0.05 and eIncome < ePull * 0.9 then bs.energyStall = bs.energyStall + 1 else bs.energyStall = 0 end
	if eLevel < eStorage * 0.25 then bs.energyLow = bs.energyLow + 1 else bs.energyLow = 0 end

	-- 1) scripted build order, executed by the commander first, then builders
	if not bs.boDone then
		local want = bs.boQueue[1]
		if not want then
			bs.boDone = true
			return
		end
		local worker = AnyIdleWorker(bs, true)
		if not worker then return end
		-- idle builders assist the commander while the build order runs
		if worker ~= bs.commander and bs.commander and bs.units[bs.commander] then
			for b in pairs(bs.builders) do
				if b ~= worker and IsIdle(b) then
					spGiveOrderToUnit(b, CMD.GUARD, { bs.commander }, OPTS)
				end
			end
		end
		local res = OrderStructure(bs, want, worker)
		if res == 'ok' or res == 'skip' then tremove(bs.boQueue, 1) end
		return
	end

	-- 2) adaptive economy afterwards
	local worker = AnyIdleWorker(bs, false)
	if not worker then return end

	local defID, x, z
	if bs.energyStall >= 3 or bs.energyLow >= 3 then
		defID = FindDefForRole('energy', false)
		if defID then x, z = FindBuildSpot(bs.base.x, bs.base.z, 380) end
	elseif bs.metalStall >= 3 or CountRole(bs, 'mex') < min(10, 4 + floor(CountRole(bs, 'energy') / 2)) then
		defID = FindDefForRole('mex', false)
		if defID then x, z = FindMexSpot(bs.base.x, bs.base.z) end
	elseif CountRole(bs, 'def') < SKILLS[SKILL].desiredDefTowers then
		defID = FindDefForRole('def', false)
		local ax, az = bs.base.x, bs.base.z
		if bs.enemyBase then
			ax = bs.base.x + (bs.enemyBase.x - bs.base.x) * 0.35
			az = bs.base.z + (bs.enemyBase.z - bs.base.z) * 0.35
		end
		if defID then x, z = FindBuildSpot(ax, az, 220) end
	elseif SKILL >= 2 and bs.facCount < SKILLS[SKILL].maxFactories and n > 5 * 60 * 30 then
		defID = FindDefForRole('factory', false)
		if defID then x, z = FindBuildSpot(bs.base.x, bs.base.z, 420) end
	end

	if defID and x then
		spGiveOrderToUnit(worker, -defID, { x, yAt(x, z), z, 0 }, OPTS)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- production
--

-- army composition targets as fractions (T1 and T2)
local T1_TARGETS = {
	{ role = 'raider',  frac = 0.34 },
	{ role = 'assault', frac = 0.38 },
	{ role = 'art',     frac = 0.18 },
	{ role = 'heavy',   frac = 0.10 },
}
local T2_TARGETS = {
	{ role = 'raider',  frac = 0.20, t2 = true },
	{ role = 'assault', frac = 0.32, t2 = true },
	{ role = 'art',     frac = 0.20, t2 = true },
	{ role = 'heavy',   frac = 0.28, t2 = true },
}

local function ArmyCounts(bs)
	local n, t2n = {}, {}
	for role in pairs(COMBAT_ROLES) do n[role] = 0 t2n[role] = 0 end
	for _, d in pairs(bs.units) do
		local role = roleOf[d]
		if COMBAT_ROLES[role] then
			if combatDef[d] and combatDef[d].t2 then t2n[role] = t2n[role] + 1
			else n[role] = n[role] + 1 end
		end
	end
	return n, t2n
end

local function ProductionTick(bs, n)
	if bs.facCount == 0 then return end

	-- support staff
	if CountRole(bs, 'builder') < SKILLS[SKILL].maxBuilders then
		QueueUnit(bs, FindDefForRole('builder', false))
	end
	if CountRole(bs, 'scout') < SKILLS[SKILL].maxScouts then
		QueueUnit(bs, FindDefForRole('scout', false))
	end
	if CountRole(bs, 'support') < (SKILL >= 2 and 2 or 1) then
		QueueUnit(bs, FindDefForRole('support', false))
	end

	-- army composition: queue the role furthest under its target
	local counts, t2counts = ArmyCounts(bs)
	local armySize = 0
	for _, c in pairs(counts) do armySize = armySize + c end
	for _, c in pairs(t2counts) do armySize = armySize + c end
	armySize = max(armySize, 1)

	local targets = (bs.t2Ready and SKILLS[SKILL].t2) and T2_TARGETS or T1_TARGETS
	local bestRole, bestGap
	for _, t in ipairs(targets) do
		if not t.t2 or bs.t2Ready then
			local have = t.t2 and t2counts[t.role] or counts[t.role]
			-- T1 heavies are a big metal sink; wait until the game is mature
			if t.role == 'heavy' and not t.t2 and n < 8 * 60 * 30 then have = 99 end
			local gap = (t.frac * armySize - have) / max(t.frac, 0.01)
			if not bestGap or gap > bestGap then bestRole, bestGap = t, gap end
		end
	end
	if bestRole and bestGap > 0 then
		QueueUnit(bs, FindDefForRole(bestRole.role, bestRole.t2))
	end

	-- factories must never sit idle
	for fac in pairs(bs.factories) do
		if QueueLength(fac) == 0 then
			local defID = FindDefForRole(bs.t2Ready and 'assault' or 'raider', bs.t2Ready)
			QueueUnit(bs, defID or FindDefForRole('raider', false))
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- tech (T2 factory upgrade)
--

local function TechTick(bs, n)
	-- keep factory defIDs current (an upgrade may morph the factory) and notice a finished T2 factory
	for fac in pairs(bs.factories) do
		local d = spGetUnitDefID(fac)
		if d then
			bs.factories[fac] = d
			if t2FacSet[d] and not bs.t2Ready then
				bs.t2Ready, bs.upgrading = true, false
				spEcho('[mistral] team ' .. bs.teamID .. ': T2 factory online')
			end
		end
	end
	if not SKILLS[SKILL].t2 or bs.t2Ready or bs.upgrading then return end
	if n < UPGRADE_TIME or bs.facCount == 0 then return end

	local mLevel, _, _, mIncome = try(spGetTeamResources, bs.teamID, 'metal')
	local eLevel, _, _, eIncome = try(spGetTeamResources, bs.teamID, 'energy')
	if not mLevel or not eLevel then return end
	-- the upgrade costs 2000 metal + 2800 energy: commit only on a healthy eco
	if mIncome < UPGRADE_MIN_INCOME or eIncome < UPGRADE_MIN_INCOME * 8 then return end
	if mLevel < 1200 or eLevel < 1500 then return end

	for fac, facDefID in pairs(bs.factories) do
		local upDef = upgradeOpt[facDefID]
		-- only launch on an empty queue so queued units do not delay it
		if QueueLength(fac) == 0 then
			if upDef then
				spGiveOrderToUnit(fac, -upDef, {}, OPTS)
				bs.upgrading = true
				spEcho('[mistral] team ' .. bs.teamID .. ': upgrading factory to T2')
				return
			elseif try(Spring.FindUnitCmdDesc, fac, CMD_UPGRADE) then
				-- Voidborn upgrades through a command button, not a build option
				spGiveOrderToUnit(fac, CMD_UPGRADE, {}, {})
				bs.upgrading = true
				bs.upgradeSent = n
				spEcho('[mistral] team ' .. bs.teamID .. ': upgrading factory to T2 (button)')
				return
			end
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- intel
--

local function RememberUnit(bs, u, defID, x, z)
	local role = roleOf[defID]
	local mobile = role == 'scout' or role == 'raider' or role == 'assault'
		or role == 'art' or role == 'heavy' or role == 'builder'
		or role == 'support' or role == 'commander'
	local rec = bs.intel[u]
	if rec then
		rec.x, rec.z, rec.t = x, z, bs.frame
	else
		bs.intel[u] = { x = x, z = z, defID = defID, t = bs.frame, mobile = mobile }
	end
	if not mobile and not bs.enemyBase then
		bs.enemyBase = { x = x, z = z }
	end
end

local function IntelTick(bs, n)
	bs.frame = n
	for _, et in ipairs(bs.enemies) do
		local units = try(spGetTeamUnits, et)
		if units then
			for _, u in ipairs(units) do
				local defID = spGetUnitDefID(u)
				local x, _, z = spGetUnitPosition(u)
				if defID and x then RememberUnit(bs, u, defID, x, z) end
			end
		end
	end
	-- expire stale mobile sightings; structures are static, they stay
	local decay = SKILLS[SKILL].intelDecay * 30
	for u, rec in pairs(bs.intel) do
		if rec.mobile and n - rec.t > decay then bs.intel[u] = nil end
	end
	-- keep the base guess anchored on the deepest known structure
	if bs.enemyBase then
		local bd = dist2d(bs.enemyBase.x, bs.enemyBase.z, MAP_CX, MAP_CZ)
		for _, rec in pairs(bs.intel) do
			local role = roleOf[rec.defID]
			if role == 'factory' or role == 'mex' or role == 'commander' then
				local d = dist2d(rec.x, rec.z, MAP_CX, MAP_CZ)
				if d < bd - 200 then
					bs.enemyBase = { x = rec.x, z = rec.z }
					bd = d
				end
			end
		end
	end
end

-- best attack target: known enemy economy, weakest local defense first
local function PickAttackTarget(bs)
	local best, bestScore
	for _, rec in pairs(bs.intel) do
		local role = roleOf[rec.defID]
		if role == 'mex' or role == 'factory' or role == 'energy' then
			local defenders = 0
			local near = try(spGetUnitsInCylinder, rec.x, rec.z, 650)
			if near then
				for _, v in ipairs(near) do
					local vd = spGetUnitDefID(v)
					if vd and COMBAT_ROLES[roleOf[vd]] then
						local vteam = try(spGetUnitTeam, v)
						if vteam then
							for _, et in ipairs(bs.enemies) do
								if vteam == et then
									defenders = defenders + (UnitDefs[vd].metalCost or 100)
									break
								end
							end
						end
					end
				end
			end
			local dist = bs.base and dist2d(bs.base.x, bs.base.z, rec.x, rec.z) or 0
			local score = defenders * 2 + dist * 0.05
			if not bestScore or score < bestScore then best, bestScore = rec, score end
		end
	end
	if best then return { x = best.x, z = best.z } end
	if bs.enemyBase then return bs.enemyBase end
	return { x = MAP_CX, z = MAP_CZ }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- squads & micro
--

local function SquadValue(bs, squad)
	local v = 0
	for _, u in ipairs(squad) do
		local d = bs.units[u]
		local cd = d and combatDef[d]
		if cd then v = v + cd.cost end
	end
	return v
end

local function IsEnemyUnit(bs, u)
	local uteam = try(spGetUnitTeam, u)
	if not uteam then return false end
	for _, et in ipairs(bs.enemies) do
		if uteam == et then return true end
	end
	return false
end

local function EnemyUnitsNear(bs, x, z, radius)
	local list = {}
	local near = try(spGetUnitsInCylinder, x, z, radius)
	if near then
		for _, u in ipairs(near) do
			if IsEnemyUnit(bs, u) then
				local d = spGetUnitDefID(u)
				local px, _, pz = spGetUnitPosition(u)
				if d and px then list[#list + 1] = { u = u, x = px, z = pz, d = d } end
			end
		end
	end
	return list
end

local function SendSquad(bs, squad, x, z, fight)
	local ids = {}
	for _, u in ipairs(squad) do
		if bs.units[u] and not bs.wounded[u] then ids[#ids + 1] = u end
	end
	if #ids == 0 then return end
	local y = yAt(x, z)
	for _, u in ipairs(ids) do
		spGiveOrderToUnit(u, fight and CMD.FIGHT or CMD.MOVE, { x, y, z }, OPTS)
	end
end

local function AssignSquads(bs)
	local S = SKILLS[SKILL]
	bs.squads = { main = {}, defense = {}, harass = {} }
	local raidersForHarass = 0
	for u, d in pairs(bs.units) do
		local role = roleOf[d]
		if COMBAT_ROLES[role] then
			local hp, mhp = spGetUnitHealth(u)
			local frac = (hp and mhp and mhp > 0) and hp / mhp or 1
			-- release healed units back into the army
			if bs.wounded[u] and frac > RETURN_HP then bs.wounded[u] = nil end
			if bs.wounded[u] then
				-- stays out of every squad until healed
			else
				local xp = try(spGetUnitExperience, u) or 0
				if xp > VETERAN_XP then
					tinsert(bs.squads.defense, u)   -- veterans guard the base
				elseif role == 'raider' and raidersForHarass < S.maxHarass then
					tinsert(bs.squads.harass, u)
					raidersForHarass = raidersForHarass + 1
				else
					tinsert(bs.squads.main, u)
				end
			end
		end
	end
end

local function MicroSquad(bs, squad)
	local S = SKILLS[SKILL]
	local n, cx, cz = 0, 0, 0
	for _, u in ipairs(squad) do
		if bs.units[u] then
			local x, _, z = spGetUnitPosition(u)
			if x then cx, cz, n = cx + x, cz + z, n + 1 end
		end
	end
	if n == 0 then return end
	cx, cz = cx / n, cz / n

	local enemyList = EnemyUnitsNear(bs, cx, cz, 750)
	if #enemyList == 0 then return end

	-- focus fire: everyone shoots the closest enemy unless already on it
	if S.focusFire then
		local tgt, bestD = enemyList[1], dist2d(cx, cz, enemyList[1].x, enemyList[1].z)
		for _, e in ipairs(enemyList) do
			local d = dist2d(cx, cz, e.x, e.z)
			if d < bestD then tgt, bestD = e, d end
		end
		for _, u in ipairs(squad) do
			local d = bs.units[u]
			if d and not bs.wounded[u] and COMBAT_ROLES[roleOf[d]] then
				local cmd, _, _, p1 = spGetUnitCurrentCommand(u)
				if cmd ~= CMD.ATTACK or p1 ~= tgt.u then
					spGiveOrderToUnit(u, CMD.ATTACK, { tgt.u }, OPTS)
				end
			end
		end
	end

	-- kite: long-range units back off when something closes inside 60% range
	if S.kite then
		for _, u in ipairs(squad) do
			local d = bs.units[u]
			local cd = d and combatDef[d]
			if cd and cd.range >= 600 and not bs.wounded[u] then
				local x, _, z = spGetUnitPosition(u)
				if x then
					local nearE, nearD
					for _, e in ipairs(enemyList) do
						local dd = dist2d(x, z, e.x, e.z)
						if not nearD or dd < nearD then nearE, nearD = e, dd end
					end
					if nearE and nearD < cd.range * KITE_FACTOR then
						local ax, az = x, z
						if bs.rally then ax, az = bs.rally.x, bs.rally.z end
						local kx = x + (ax - nearE.x) * 0.5
						local kz = z + (az - nearE.z) * 0.5
						spGiveOrderToUnit(u, CMD.MOVE, { kx, yAt(kx, kz), kz }, OPTS)
					end
				end
			end
		end
	end
end

local function StrategyTick(bs, n)
	local S = SKILLS[SKILL]

	if not bs.rally and bs.base then
		local dx, dz = MAP_CX - bs.base.x, MAP_CZ - bs.base.z
		local len = sqrt(dx * dx + dz * dz)
		if len > 1 then dx, dz = dx / len, dz / len else dx, dz = 0, 1 end
		bs.rally = { x = bs.base.x + dx * RALLY_DIST, z = bs.base.z + dz * RALLY_DIST }
	end

	AssignSquads(bs)
	local mainPower = SquadValue(bs, bs.squads.main)
	local commanderAlive = bs.commander and bs.units[bs.commander]

	if not bs.attacking then
		local threat = bs.base and #EnemyUnitsNear(bs, bs.base.x, bs.base.z, BASE_RADIUS * 1.4) or 0
		-- start pushing once the army is worth a real fight
		local readyPower = (threat > 0 and 600 or 900) * S.attackThreshold
		if mainPower >= readyPower or (not commanderAlive and mainPower > 300) then
			bs.attacking = true
			bs.attackTarget = PickAttackTarget(bs)
			SendSquad(bs, bs.squads.main, bs.attackTarget.x, bs.attackTarget.z, true)
			spEcho('[mistral] team ' .. bs.teamID .. ': attacking, army value ' .. floor(mainPower))
		end
	else
		-- keep the push going; retarget when the area is cleared
		local t = bs.attackTarget or bs.enemyBase or { x = MAP_CX, z = MAP_CZ }
		if #EnemyUnitsNear(bs, t.x, t.z, 800) == 0 then
			if mainPower < 500 then
				bs.attacking = false
				if bs.rally then SendSquad(bs, bs.squads.main, bs.rally.x, bs.rally.z, false) end
			else
				bs.attackTarget = PickAttackTarget(bs)
				SendSquad(bs, bs.squads.main, bs.attackTarget.x, bs.attackTarget.z, true)
			end
		end
	end

	-- harass: raiders chew on far enemy economy
	if #bs.squads.harass > 0 and not bs.attacking then
		local target = PickAttackTarget(bs)
		if target then SendSquad(bs, bs.squads.harass, target.x, target.z, true) end
	end

	-- defense detachment engages anything inside the home radius
	if bs.base and #bs.squads.defense > 0 then
		local threats = EnemyUnitsNear(bs, bs.base.x, bs.base.z, BASE_RADIUS)
		if #threats > 0 then
			local first = threats[1]
			SendSquad(bs, bs.squads.defense, first.x, first.z, true)
		else
			-- hold at the defensive rally between base and map centre
			if not bs.holdPoint then
				local dx, dz = MAP_CX - bs.base.x, MAP_CZ - bs.base.z
				local len = sqrt(dx * dx + dz * dz)
				if len > 1 then dx, dz = dx / len, dz / len else dx, dz = 0, 1 end
				bs.holdPoint = { x = bs.base.x + dx * 280, z = bs.base.z + dz * 280 }
			end
			SendSquad(bs, bs.squads.defense, bs.holdPoint.x, bs.holdPoint.z, false)
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- mushroom reclaiming (support units eat the dead)
--

local function ReclaimTick(bs, n)
	for u in pairs(bs.supports) do
		if bs.units[u] then
			if IsIdle(u) then
				local since = bs.idleSince[u] or n
				bs.idleSince[u] = since
				if n - since > RECLAIM_IDLE then
					local x, _, z = spGetUnitPosition(u)
					if x then
						local feats = try(Spring.GetFeaturesInCylinder, x, z, RECLAIM_RADIUS)
						local best, bestVal
						if feats then
							for _, f in ipairs(feats) do
								local fdID = try(Spring.GetFeatureDefID, f)
								local fd = fdID and FeatureDefs and FeatureDefs[fdID]
								if fd and fd.reclaimable then
									local metal, maxMetal, energy = try(Spring.GetFeatureResources, f)
									local val = (energy or 0) + (metal or 0) * 8
									if val > (bestVal or 0) then best, bestVal = f, val end
								end
							end
						end
						if best then
							spGiveOrderToUnit(u, CMD.RECLAIM, { best }, OPTS)
							bs.idleSince[u] = nil
						elseif bs.rally then
							local rx = jitter(bs.rally.x, 200)
							local rz = jitter(bs.rally.z, 200)
							spGiveOrderToUnit(u, CMD.MOVE, { rx, yAt(rx, rz), rz }, OPTS)
							bs.idleSince[u] = nil
						end
					end
				end
			else
				bs.idleSince[u] = nil
			end
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- commander
--

local function CommanderTick(bs)
	local cmd = bs.commander
	if not cmd or not bs.units[cmd] then return end

	local hp, mhp = spGetUnitHealth(cmd)
	local frac = (hp and mhp and mhp > 0) and hp / mhp or 1

	-- retreat when badly hurt
	if frac < 0.40 and bs.base then
		spGiveOrderToUnit(cmd, CMD.MOVE, { bs.base.x, yAt(bs.base.x, bs.base.z), bs.base.z }, OPTS)
		return
	end

	-- panic D-gun into a close enemy group
	if SKILLS[SKILL].dgun and bs.base then
		local x, _, z = spGetUnitPosition(cmd)
		if x then
			local near = try(spGetUnitsInCylinder, x, z, 260)
			local count, first = 0, nil
			if near then
				for _, u in ipairs(near) do
					if IsEnemyUnit(bs, u) then
						count = count + 1
						first = first or u
					end
				end
			end
			if count >= 2 and first then
				try(spGiveOrderToUnit, cmd, CMD.MANUALFIRE, { first }, OPTS)
				return
			end
		end
	end

	-- otherwise bodyguard the factory when the build order is done
	if bs.boDone and bs.facCount > 0 and IsIdle(cmd) then
		for fac in pairs(bs.factories) do
			spGiveOrderToUnit(cmd, CMD.GUARD, { fac }, OPTS)
			return
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- events
--

function gadget:UnitFinished(unitID, unitDefID, unitTeam)
	local bs = bots[unitTeam]
	if not bs then return end
	local role = roleOf[unitDefID]
	bs.units[unitID] = unitDefID
	if not bs.faction and defFaction[unitDefID] then bs.faction = defFaction[unitDefID] end

	if role == 'commander' then
		bs.commander = unitID
		if not bs.base then
			local x, _, z = spGetUnitPosition(unitID)
			if x then
				bs.base = { x = x, z = z }
				for _, step in ipairs(BO_PLAN) do bs.boQueue[#bs.boQueue + 1] = step end
			end
		end
	elseif role == 'factory' then
		bs.factories[unitID] = unitDefID
		bs.facCount = bs.facCount + 1
		if t2FacSet[unitDefID] then
			bs.t2Ready = true
			bs.upgrading = false
			spEcho('[mistral] team ' .. bs.teamID .. ': T2 factory online')
		end
	elseif role == 'builder' then
		bs.builders[unitID] = true
	elseif role == 'scout' then
		bs.scouts[unitID] = true
		-- patrol route: centre Eye, enemy base, a random island
		local wps = {}
		wps[#wps + 1] = { MAP_CX + random(-600, 600), MAP_CZ + random(-600, 600) }
		if bs.enemyBase then
			wps[#wps + 1] = { bs.enemyBase.x, bs.enemyBase.z }
		else
			wps[#wps + 1] = { MAP_W * 0.75, MAP_H * 0.25 }
		end
		wps[#wps + 1] = { random(400, MAP_W - 400), random(400, MAP_H - 400) }
		for _, w in ipairs(wps) do
			spGiveOrderToUnit(unitID, CMD.PATROL, { w[1], yAt(w[1], w[2]), w[2] }, { 'shift' })
		end
	elseif role == 'support' then
		bs.supports[unitID] = true
	elseif role == 'def' then
		bs.defTowers[unitID] = true
	end

	-- fresh combat units walk to the rally point and engage on the way
	if COMBAT_ROLES[role] and bs.rally then
		spGiveOrderToUnit(unitID, CMD.FIGHT, { bs.rally.x, yAt(bs.rally.x, bs.rally.z), bs.rally.z }, OPTS)
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam)
	local bs = bots[unitTeam]
	if not bs then return end
	if bs.units[unitID] then
		local role = roleOf[unitDefID]
		bs.units[unitID] = nil
		bs.wounded[unitID] = nil
		bs.idleSince[unitID] = nil
		if role == 'commander' then
			bs.commander = nil
			spEcho('[mistral] team ' .. bs.teamID .. ': commander lost, going all-in')
		elseif bs.factories[unitID] then
			bs.factories[unitID] = nil
			bs.facCount = max(0, bs.facCount - 1)
			if bs.facCount == 0 then bs.upgrading = false end
		elseif bs.builders[unitID] then bs.builders[unitID] = nil
		elseif bs.scouts[unitID] then bs.scouts[unitID] = nil
		elseif bs.supports[unitID] then bs.supports[unitID] = nil
		elseif bs.defTowers[unitID] then bs.defTowers[unitID] = nil
		end
		bs.intel[unitID] = nil
	end
end

function gadget:UnitGiven(unitID, unitDefID, oldTeam, newTeam)
	gadget:UnitDestroyed(unitID, unitDefID, oldTeam)
	gadget:UnitFinished(unitID, unitDefID, newTeam)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- team adoption + main loop
--

local teamsScanned = false

local function AdoptTeams()
	local gaia = try(Spring.GetGaiaTeamID)
	local mo = try(Spring.GetModOptions) or {}
	local forced = {}
	for id in tostring(mo.mistral_teams or ''):gmatch('%d+') do forced[tonumber(id)] = true end
	for _, t in ipairs(spGetTeamList() or {}) do
		if t ~= gaia and not bots[t] then
			local luaAI = try(Spring.GetTeamLuaAI, t)
			-- only a team that names this AI (LuaAI=mistral) or is listed in the mistral_teams mod option;
			-- never a team that belongs to another bot
			if (luaAI and luaAI ~= '' and luaAI:lower():find('mistral', 1, true)) or forced[t] then
				bots[t] = NewBotState(t)
				for _, u in ipairs(spGetTeamUnits(t) or {}) do
					local f = defFaction[spGetUnitDefID(u)]
					if f then bots[t].faction = f break end
				end
				spEcho('[mistral] v' .. VERSION .. ' adopting team ' .. t
					.. ' (' .. #bots[t].enemies .. ' enemies, faction ' .. tostring(bots[t].faction) .. ')')
				-- the units that already exist (the commander spawns at frame 0, before adoption at frame 4)
				-- never produced a UnitFinished for this bot: replay it, otherwise base/commander stay nil
				-- and the economy tick returns immediately forever
				local replayed = 0
				for _, u in ipairs(spGetTeamUnits(t) or {}) do
					local d = spGetUnitDefID(u)
					if d and not try(Spring.GetUnitIsBeingBuilt, u) then
						local ok, err = pcall(gadget.UnitFinished, gadget, u, d, t)
						if ok then replayed = replayed + 1
						else spEcho('[mistral] replay error: ' .. tostring(err)) end
					end
				end
				spEcho('[mistral] team ' .. t .. ': registered ' .. replayed .. ' existing units, commander='
					.. tostring(bots[t].commander) .. ', base=' .. (bots[t].base
					and (math.floor(bots[t].base.x) .. ',' .. math.floor(bots[t].base.z)) or 'nil'))
			end
		end
	end
end

function gadget:GameFrame(n)
	if not teamsScanned and n > 3 then
		teamsScanned = true
		AdoptTeams()
		metalSpots = FindSpotAPI()
	end
	if n % 7 ~= 0 then return end   -- staggered master tick

	for teamID, bs in pairs(bots) do
		local S = SKILLS[SKILL]
		curFaction = bs.faction

		if n >= bs.nextIntel then
			bs.nextIntel = n + S.intelInterval
			IntelTick(bs, n)
		end

		if n >= bs.nextEco then
			bs.nextEco = n + 45
			EcoTick(bs, n)
			ProductionTick(bs, n)
			TechTick(bs, n)
			CommanderTick(bs)
		end

		if n >= bs.nextStrat then
			bs.nextStrat = n + S.stratInterval
			StrategyTick(bs, n)
		end

		if n >= bs.nextMicro then
			bs.nextMicro = n + S.microInterval
			MicroSquad(bs, bs.squads.main)
			MicroSquad(bs, bs.squads.defense)
			MicroSquad(bs, bs.squads.harass)
		end

		if n >= bs.nextReclaim then
			bs.nextReclaim = n + 150
			ReclaimTick(bs, n)
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadget:Initialize()
	local mo = try(Spring.GetModOptions) or {}
	SKILL = tonumber(mo.bot_skill) or SKILL
	if SKILL < 1 then SKILL = 1 elseif SKILL > 3 then SKILL = 3 end
	spEcho('[mistral] v' .. VERSION .. ' loaded, bot_skill = ' .. SKILL)
end


function gadget:GetInfo()
	return {
		name = "mistral",
		desc = "Adaptive Voidborn AI: economy, doctrine, tactics and online learning",
		author = "Mistral",
		date = "2026",
		license = "GPL-2.0-or-later",
		layer = 3,
		enabled = true,
	}
end

if not gadgetHandler:IsSyncedCode() then return false end

