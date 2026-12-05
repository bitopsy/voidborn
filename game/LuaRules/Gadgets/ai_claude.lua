--[[
ai_claude.lua  -  "claude": the advanced skirmish AI for Voidborn
=================================================================

Drop-in gadget (LuaRules/Gadgets/ai_claude.lua).  It works with every faction (Choir, Maw, Tympan,
Miasma, Haptic ...) because it never hard-codes a unit: it finds units through customParams.faction +
customParams.kind exactly like VoidBot / Darwin / Learner / llmAI, reads the real numbers (hp, dps, range,
speed, cost, radar / jammer radius) from the unit and weapon defs, and asks the engine which constructor
can build what (buildOptions), so it also copes with unit sets that differ from the stock ones.

Switch it on with ONE of
    start script   LuaAI=claude;           (needs the name "claude" in the game's LuaAI.lua)
    mod option     claude_teams = 1,3      (comma separated team IDs; no LuaAI entry needed)
It never touches a team that another bot controls.  If an older copy of this bot (ai_claude_overmind.lua /
ai_overmind.lua) is still in the folder, only one of the two stays loaded: delete the old file.

WHAT IT DOES (the short version)
  * FAIR INTELLIGENCE   sees only what its ally team sees (LOS / radar).  It keeps a memory of enemy
                        units and "ghost" buildings, forgets a building only when its place is seen empty,
                        and scouts the map to keep that picture fresh.  claude_fair = 0 gives it full vision.
  * ECONOMY             closed-loop control: energy deficit, metal floating and stalls are measured every
                        second and decide what to build next.  Scores, not a fixed build order.
                        Mex expansion over safe spots, storage when metal floats, extra factories,
                        T2 / T3 upgrades by command-desc detection, reclaim of the gray matter the dead leave.
  * DEFENCE             T1 turrets at exposed extractors / labs, heavy T1 turrets at the front, buried T2
                        ambush towers (def3) on the lane the last attack came from, rebuilt where they fell.
  * SENSORS             radar for vision, JAMMERS over the labs (and later over the extractor fields) once the
                        enemy shows radar or artillery; the energy upkeep of every sensor is part of the
                        energy control loop.  Jammers and def3 need a tier 2 constructor: the bot builds one.
  * REPAIR              support units (Nurse, Weeper ...) mend wounded units behind the army and at home;
                        idle constructors repair damaged buildings and help finish big structures;
                        wounded fighters step back to be mended and rejoin when healed.
  * ARMY COMPOSITION    every unit def is compared with the enemy units it has actually seen
                        (Lanchester cost-efficiency with a range advantage term); the mix follows the
                        enemy mix and is corrected by what really worked in this match.
  * WAR                 value + strength based attacks (square-law strength ratios), staging, target chains,
                        commander hunt, retreat when the exchange turns bad, home defence recall,
                        raid squad that snipes undefended extractors, scouts that explore by information
                        age, focus fire, kiting of long range units, commander D-gun / Q-gun use.
  * SELF PROTECTION     every subsystem runs under pcall: an error is logged and the bot keeps playing.

MOD OPTIONS (all optional)
    bot_skill / claude_skill   1..3   1 = no micro, slow, cautious   2 = micro + retreat   3 = everything (default 3)
    claude_aggression          1.0    >1 attacks earlier, <1 later
    claude_eco                 1.0    economy appetite
    claude_defense             1.0    amount of static defence
    claude_tech_frame          11000  earliest frame for the tier 2 upgrade (scaled by skill)
    claude_attack_value        2200   army value (metal) before the first attack (scaled by skill / time)
    claude_attack_ratio        1.3    required strength ratio against the target
    claude_retreat_ratio       0.6    retreat when the strength ratio in the fight drops below this
    claude_fair                1      0 = omniscient
    claude_micro               1      0 = switch kiting / focus fire off
    claude_raid                1      0 = no raid squad
    claude_repair              1      0 = no repair crews / repair orders
    claude_debug               1      verbose log
--]]

function gadget:GetInfo()
	return { name = "claude", desc = "Advanced fair-vision Lua skirmish bot for Voidborn (all factions): economy, defence, jammers, repair, war",
		author = "claude", date = "2026", license = "GPL", layer = 2, enabled = true }
end
if not gadgetHandler:IsSyncedCode() then return false end
if GG.claude_ai_loaded then return false end        -- one copy only (an old ai_claude_overmind.lua must not double-control a team)
GG.claude_ai_loaded = true

local CMD_FIGHT, CMD_MOVE, CMD_GUARD, CMD_RECLAIM, CMD_ATTACK, CMD_REPAIR = CMD.FIGHT, CMD.MOVE, CMD.GUARD, CMD.RECLAIM, CMD.ATTACK, CMD.REPAIR
local CMD_UPGRADE = 34920                    -- "Upgrade T2/T3" button of gadgets/vb_factory_upgrade.lua (one id for every tier)
local CMD_GUN = { 35000, 35001 }             -- D-gun, Q-gun of gadgets/vb_manualfire.lua
local SHIFT = { "shift" }
local spGiveOrder, spGiveOrderArray = Spring.GiveOrderToUnit, Spring.GiveOrderToUnitArray
local spGetTeamUnits, spGetPos, spGetDefID = Spring.GetTeamUnits, Spring.GetUnitPosition, Spring.GetUnitDefID
local spGetHealth, spTest = Spring.GetUnitHealth, Spring.TestBuildOrder
local spGetGround, spGetNormal = Spring.GetGroundHeight, Spring.GetGroundNormal
local spInLos, spInRadar, spInAirLos, spPosInLos = Spring.IsUnitInLos, Spring.IsUnitInRadar, Spring.IsUnitInAirLos, Spring.IsPosInLos
local floor, ceil, random, sqrt, cos, sin, pi = math.floor, math.ceil, math.random, math.sqrt, math.cos, math.sin, math.pi
local min, max, abs, exp, log = math.min, math.max, math.abs, math.exp, math.log

local MO = Spring.GetModOptions() or {}
local DEBUG = (MO.claude_debug == "1")
local function Opt(name, default) local v = tonumber(MO["claude_" .. name]); if v ~= nil then return v end return default end
local G = {
	aggression = Opt("aggression", 1.0), eco = Opt("eco", 1.0), defense = Opt("defense", 1.0),
	tech_frame = Opt("tech_frame", 11000), attack_value = Opt("attack_value", 2200),
	attack_ratio = Opt("attack_ratio", 1.3), retreat_ratio = Opt("retreat_ratio", 0.6),
	fair = Opt("fair", 1), micro = Opt("micro", 1), raid = Opt("raid", 1), repair = Opt("repair", 1),
}
local function SkillOpt()
	local s = floor(tonumber(MO.claude_skill) or tonumber(MO.bot_skill) or 3)
	if s < 1 then s = 1 elseif s > 3 then s = 3 end
	return s
end
local SKILL_NEED = { [1] = 1.5, [2] = 1.0, [3] = 0.8 }      -- army value multiplier before attacking
local SKILL_TECH = { [1] = 1.5, [2] = 1.0, [3] = 0.75 }     -- tech frame multiplier

local function Log(msg) if DEBUG then Spring.Echo("[claude] " .. msg) end end
local errCount = 0
local TESTING = false      -- (the test harness flips this; rawget does not exist in the LuaRules sandbox)
local function Safe(name, fn, ...)
	if TESTING then return true, fn(...) end
	local ok, err = pcall(fn, ...)
	if not ok then
		errCount = errCount + 1
		if errCount <= 12 or DEBUG then Spring.Echo("[claude] error in " .. name .. ": " .. tostring(err)) end
	end
	return ok
end

local function Clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function Dist2(ax, az, bx, bz) local dx, dz = ax - bx, az - bz; return dx * dx + dz * dz end
local function Dist(ax, az, bx, bz) return sqrt(Dist2(ax, az, bx, bz)) end
local function BaseOf(kind) return (kind:gsub("%d+$", "")) end
local function TierOf(kind) return tonumber(kind:match("(%d+)$")) or 1 end

local mapX, mapZ = Game.mapSizeX, Game.mapSizeZ
local gaia = Spring.GetGaiaTeamID()
local maxUnits = Game.maxUnits or 32000

--------------------------------------------------------------------------------
-- unit knowledge: everything the bot knows about a unit def, computed once
--------------------------------------------------------------------------------
local canBuild = {}             -- builderDefID -> { structDefID = true }
local info = {}                 -- defID -> { kind, base, tier, fac, cost, hp, speed, range, dps, mobile, gun }
local kindOf, facOf = {}, {}
local DEFS = {}                 -- faction -> kind -> defID
local AVG = { dps = 40, hp = 1200, cost = 150 }   -- what an unidentified radar blip is assumed to be
local ARM = (Game.armorTypes and Game.armorTypes.default) or 0

local function WeaponStats(ud)
	local dps, range, gun = 0, 0, nil
	for wn, w in ipairs(ud.weapons or {}) do
		local wd = w.weaponDef and WeaponDefs[w.weaponDef]
		if wd then
			if wd.manualFire then                      -- D-gun / Q-gun: used by the commander module only
				gun = gun or {}
				gun[#gun + 1] = { num = wn, range = wd.range or 0, energy = wd.energyCost or wd.energyPerShot or 0, reload = wd.reload or 1 }
			else
				local d = (wd.damages and (wd.damages[ARM] or wd.damages[0] or wd.damages[1])) or 0
				local rl = wd.reload
				if not rl or rl <= 0 then rl = 1 end
				dps = dps + d * (wd.salvoSize or 1) * (wd.projectiles or 1) / rl
				range = max(range, wd.range or 0)
			end
		end
	end
	return dps, range, gun
end

local function BuildInfo()
	local sumD, sumH, sumC, n = 0, 0, 0, 0
	for id, ud in pairs(UnitDefs) do
		if type(id) == "number" then
			local cp = ud.customParams or {}
			local dps, range, gun = WeaponStats(ud)
			local kind = cp.kind
			info[id] = { id = id, name = ud.name, fac = cp.faction, kind = kind, base = kind and BaseOf(kind) or nil,
				tier = kind and TierOf(kind) or 1, cost = max(1, ud.metalCost or 1), ecost = ud.energyCost or 0,
				hp = max(1, ud.health or 1), speed = ud.speed or 0, range = range, dps = dps,
				mobile = (ud.speed or 0) > 0, gun = gun, los = ud.losRadius or 0,
				jam = ud.jammerRadius or ud.radarDistanceJam or 0, radar = ud.radarRadius or ud.radarDistance or 0 }
			if cp.faction and kind then
				DEFS[cp.faction] = DEFS[cp.faction] or {}
				DEFS[cp.faction][kind] = id
				kindOf[id] = kind; facOf[id] = cp.faction
				if kind == "assault" and dps > 0 then sumD, sumH, sumC, n = sumD + dps, sumH + info[id].hp, sumC + info[id].cost, n + 1 end
			end
		end
	end
	if n > 0 then AVG.dps, AVG.hp, AVG.cost = sumD / n, sumH / n, sumC / n end
	-- who can build what (only tier 2 constructors raise jammers and def3, the commander has its own list)
	for id, ud in pairs(UnitDefs) do
		if type(id) == "number" and type(ud.buildOptions) == "table" and #ud.buildOptions > 0 then
			local set = {}
			for _, o in ipairs(ud.buildOptions) do
				local oid = (type(o) == "number") and o or (UnitDefNames and UnitDefNames[o] and UnitDefNames[o].id)
				if oid then set[oid] = true end
			end
			canBuild[id] = set
		end
	end
end

local function CanBuild(builder, def)
	local set = canBuild[Spring.GetUnitDefID(builder)]
	if not set then return true end            -- unknown: just try
	return set[def] == true
end

-- kinds that are fighting units / structures / support, by base name (a trailing digit is the tier)
local COMBAT = { raider = true, assault = true, art = true, heavy = true }
local ROLES = { "raider", "assault", "art", "heavy" }
local FACKIND = { fac = true, fac2 = true, fac3 = true }
local DEFKIND = { def1 = true, def2 = true, def3 = true }
local REQUIRED = { "fac", "mex", "solar", "con", "raider", "assault" }   -- without these the bot cannot play the faction

--------------------------------------------------------------------------------
-- strength arithmetic (square law): S = sqrt( sum dps * sum hp )
--------------------------------------------------------------------------------
local function Strength(sd, sh) if sd <= 0 or sh <= 0 then return 0 end return sqrt(sd * sh) end

local function UnitsStrength(list)
	local sd, sh, val = 0, 0, 0
	for k = 1, #list do
		local u = list[k]
		local i = info[spGetDefID(u)]
		if i then
			local h, mh = spGetHealth(u)
			local frac = (h and mh and mh > 0) and (h / mh) or 1
			sd = sd + i.dps; sh = sh + i.hp * frac; val = val + i.cost
		end
	end
	return sd, sh, val
end

local function Centroid(list)
	local sx, sz, n = 0, 0, 0
	for k = 1, #list do
		local x, _, z = spGetPos(list[k])
		if x then sx, sz, n = sx + x, sz + z, n + 1 end
	end
	if n == 0 then return nil end
	return sx / n, sz / n, n
end

--------------------------------------------------------------------------------
-- INTELLIGENCE: one memory per ally team, shared by every claude on it
--------------------------------------------------------------------------------
local intels = {}      -- allyTeam -> memory

local function NewIntel(ally)
	return { ally = ally, known = {}, mob = {}, stat = {}, coms = {}, mem = {}, targets = {}, last = -1, enemyTeams = {}, hot = {} }
end

local function RefreshEnemyTeams(it, myTeam)
	local list = {}
	for _, t in ipairs(Spring.GetTeamList()) do
		if t ~= gaia and not Spring.AreTeamsAllied(t, myTeam) then
			local dead = select(3, Spring.GetTeamInfo(t, false))
			if not dead then list[#list + 1] = t end
		end
	end
	it.enemyTeams = list
end

local function Vis(u, ally)
	if spInLos and spInLos(u, ally) then return true end
	if spInAirLos and spInAirLos(u, ally) then return true end
	return false
end

-- the enemy strength near a point: mobile units inside r, plus static defences that can reach it
local function EnemyNear(it, x, z, r, f, statics)
	local sd, sh, n, val = 0, 0, 0, 0
	local r2 = r * r
	local mob = it.mob
	for k = 1, #mob do
		local rec = mob[k]
		local dx, dz = rec.x - x, rec.z - z
		if dx * dx + dz * dz <= r2 and f - rec.f < 600 then
			local i = rec.def and info[rec.def]
			if i then sd = sd + i.dps; sh = sh + i.hp * (rec.hpf or 1); val = val + i.cost
			else sd = sd + AVG.dps; sh = sh + AVG.hp; val = val + AVG.cost end
			n = n + 1
		end
	end
	if statics then
		local st = it.stat
		for k = 1, #st do
			local rec = st[k]
			local i = rec.def and info[rec.def]
			if i and i.dps > 0 and rec.built ~= false then
				local reach = i.range + r * 0.6
				if Dist2(rec.x, rec.z, x, z) <= reach * reach then
					sd = sd + i.dps; sh = sh + i.hp * (rec.hpf or 1); val = val + i.cost; n = n + 1
				end
			end
		end
	end
	return sd, sh, n, val
end

local STATIC_VALUE = { mex = 1.6, fac = 2.2, fac2 = 2.6, fac3 = 3.0, heart = 1.8, solar = 0.8, radar = 0.6, store = 0.5, def1 = 0.5, def2 = 0.6 }
local TARGET_CELL = 420

local function ScanIntel(bot, f)
	local it, ally = bot.it, bot.ally
	if it.last == f then return end
	it.last = f
	if f % 300 < 15 or #it.enemyTeams == 0 then RefreshEnemyTeams(it, bot.team) end
	local fair = (G.fair ~= 0) and spInLos ~= nil
	local known, seenNow = it.known, {}
	for _, t in ipairs(it.enemyTeams) do
		local units = spGetTeamUnits(t)
		for k = 1, #units do
			local u = units[k]
			local full = (not fair) or Vis(u, ally)
			local blip = false
			if not full and spInRadar and spInRadar(u, ally) then blip = true end
			if full or blip then
				local x, y, z = spGetPos(u)
				if x then
					local rec = known[u]
					if not rec then rec = { id = u, team = t }; known[u] = rec end
					rec.x, rec.y, rec.z, rec.f = x, y, z, f
					if full then
						rec.def = spGetDefID(u); rec.blip = false
						local h, mh, _, _, bp = spGetHealth(u)
						rec.hpf = (h and mh and mh > 0) and (h / mh) or 1
						rec.built = (bp or 1) >= 1
					elseif not rec.def then rec.blip = true end
					seenNow[u] = true
				end
			end
		end
	end
	-- forget what is no longer there; split into mobile / static lists
	local mob, stat, coms, cur = {}, {}, {}, {}
	for u, rec in pairs(known) do
		local i = rec.def and info[rec.def]
		local mobile = (i == nil) or i.mobile
		local drop = false
		if not seenNow[u] then
			if mobile then
				if f - rec.f > (rec.blip and 240 or 900) then drop = true end
			elseif fair and spPosInLos and spPosInLos(rec.x, rec.y, rec.z, ally) then
				drop = true                      -- we can see the place and the building is not there
			end
		end
		if drop then known[u] = nil
		elseif mobile then
			mob[#mob + 1] = rec
			if i and f - rec.f < 450 then cur[rec.def] = (cur[rec.def] or 0) + i.cost end
			if i and i.kind == "com" then coms[#coms + 1] = rec end
		else
			stat[#stat + 1] = rec
		end
	end
	it.mob, it.stat, it.coms = mob, stat, coms
	-- composition memory (about a minute of half life): what the enemy army is made of
	local mem = it.mem
	for d, v in pairs(mem) do
		v = v * 0.995
		if v < 1 then mem[d] = nil else mem[d] = v end
	end
	for d, v in pairs(cur) do mem[d] = (mem[d] or 0) + v * 0.005 end
	-- target buckets: enemy buildings grouped in cells, plus unseen start positions
	local cells = {}
	for k = 1, #stat do
		local rec = stat[k]
		local i = rec.def and info[rec.def]
		if i and rec.built ~= false then
			local key = floor(rec.x / TARGET_CELL) * 1000 + floor(rec.z / TARGET_CELL)
			local b = cells[key]
			if not b then b = { sx = 0, sz = 0, n = 0, val = 0, mex = 0, fac = false }; cells[key] = b end
			b.sx, b.sz, b.n = b.sx + rec.x, b.sz + rec.z, b.n + 1
			b.val = b.val + max(40, i.cost) * (STATIC_VALUE[i.kind or ""] or 0.7)
			if i.kind == "mex" then b.mex = b.mex + 1 end
			if i.kind and FACKIND[i.kind] then b.fac = true end
		end
	end
	local targets = {}
	for _, b in pairs(cells) do targets[#targets + 1] = { x = b.sx / b.n, z = b.sz / b.n, val = b.val, mex = b.mex, fac = b.fac, n = b.n } end
	for _, c in ipairs(coms) do
		if f - c.f < 1800 then targets[#targets + 1] = { x = c.x, z = c.z, val = 9000, com = true, n = 1 } end
	end
	for _, p in ipairs(bot.enemyStarts or {}) do
		local covered = false
		for _, t in ipairs(targets) do if Dist2(t.x, t.z, p.x, p.z) < 700 * 700 then covered = true break end end
		if not covered and not p.cleared then targets[#targets + 1] = { x = p.x, z = p.z, val = 3000, suspect = true, n = 0, start = p } end
	end
	it.targets = targets
end

--------------------------------------------------------------------------------
-- METAL SPOTS
--------------------------------------------------------------------------------
local spots = {}      -- { x, z, y, mine, ally, enemy, claim, seen }

local function ScanSpots()
	local cw, ch = floor(mapX / 16), floor(mapZ / 16)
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
								seen[k2] = true; stack[#stack + 1] = { nx, nz }
							end
						end
					end
				end
				local x, z = (sx / n) * 16 + 8, (sz / n) * 16 + 8
				spots[#spots + 1] = { x = x, z = z, y = spGetGround(x, z) }
			end
		end
	end
	Spring.Echo("[claude] found " .. #spots .. " metal spots")
end

-- who sits on which spot (own and allied mexes are exact; enemy mexes come from intel)
local function RefreshSpots(bot, f)
	for _, s in ipairs(spots) do
		s.mine, s.ally, s.enemy = false, false, false
		for _, u in ipairs(Spring.GetUnitsInCylinder(s.x, s.z, 56)) do
			if kindOf[spGetDefID(u)] == "mex" then
				local t = Spring.GetUnitTeam(u)
				if t == bot.team then s.mine = true
				elseif t and Spring.AreTeamsAllied(t, bot.team) then s.ally = true end
			end
		end
		if not s.mine and not s.ally then
			for _, rec in ipairs(bot.it.stat) do
				local i = rec.def and info[rec.def]
				if i and i.kind == "mex" and Dist2(rec.x, rec.z, s.x, s.z) < 70 * 70 then s.enemy = true break end
			end
		end
		if spPosInLos and spPosInLos(s.x, s.y, s.z, bot.ally) then s.seen = f end
	end
end

--------------------------------------------------------------------------------
-- BOT STATE, COUNTS, ORDERS
--------------------------------------------------------------------------------
local bots = {}
local started = false

local function NewBot(teamID, ally, sx, sz)
	local bot = { team = teamID, ally = ally, bx = sx, bz = sz, cx = sx, cz = sz, skill = SkillOpt(), off = teamID % 5,
		pend = {}, res = { m = 0, ms = 1, e = 0, es = 1, mi = 0, ei = 0, mp = 0, ep = 0, epS = 0, eiS = 0, eStall = 0, mFloat = 0, mStall = 0 },
		cen = { coms = {}, cons = {}, con2 = {}, facs = {}, line = {}, raiders = {}, sup = {}, scouts = {}, assets = {}, defs = {}, roleVal = {}, armyVal = 0 }, rtr = {},
		roleMul = { raider = 1, assault = 1, art = 1, heavy = 1 }, killedBy = { raider = 0, assault = 0, art = 0, heavy = 0 },
		lostBy = { raider = 0, assault = 0, art = 0, heavy = 0 },
		attackMul = 1.0, st = { killed = 0, lost = 0, waves = 0, good = 0, bad = 0, t2 = -1, t3 = -1, mexPeak = 0, raidKills = 0 },
		main = { state = "gather", last = -99999, bad = 0 }, raid = { state = "idle", last = -99999 }, raidSet = {}, reinf = {},
		gunReady = {}, flee = {}, visit = {}, scoutGoal = {}, aggro = 0, lastLearn = 0, claimBy = {}, builderRole = {} }
	return bot
end

local function CmdCount(u)
	local c
	if Spring.GetUnitCommandCount then c = Spring.GetUnitCommandCount(u) else c = Spring.GetUnitCommands(u, 0) end
	if type(c) == "table" then c = #c end
	return c or 0
end
local function Idle(u) return CmdCount(u) == 0 end

local function Built(u) local _, _, _, _, bp = spGetHealth(u); return (bp or 1) >= 1 end

local function Count(bot, kind)
	local d = bot.F and bot.F[kind]
	return d and Spring.GetTeamUnitDefCount(bot.team, d) or 0
end
local function Pending(bot, kind, f)
	local n = 0
	for _, p in ipairs(bot.pend) do if p.kind == kind and p.f > f - 720 then n = n + 1 end end
	return n
end
local function Total(bot, kind, f) return Count(bot, kind) + Pending(bot, kind, f) end
local function FacTotal(bot, f) return Total(bot, "fac", f) + Count(bot, "fac2") + Count(bot, "fac3") end
local function PendingNear(bot, x, z, r)
	local f = Spring.GetGameFrame()
	for _, p in ipairs(bot.pend) do
		if p.f > f - 720 and Dist2(p.x, p.z, x, z) < r * r then return true end
	end
	return false
end

local function Order(bot, builder, kind, x, y, z, f)
	local def = bot.F[kind]
	if not def then return false end
	spGiveOrder(builder, -def, { x, y, z, 0 }, {})
	bot.pend[#bot.pend + 1] = { kind = kind, def = def, x = x, z = z, f = f }
	if #bot.pend > 80 then table.remove(bot.pend, 1) end
	Log(string.format("t%.0f builds %s at %.0f,%.0f", bot.team, kind, x, z))
	return true
end

-- sample candidate positions on a ring; returns the best by scoreFn (higher is better) or the first valid one
local function FindSpot(bot, def, ox, oz, rmin, rmax, tries, scoreFn)
	local bx, by, bz, bs, valid = nil, nil, nil, nil, 0
	for _ = 1, tries or 30 do
		local a, r = random() * 2 * pi, rmin + random() * (rmax - rmin)
		local x, z = ox + cos(a) * r, oz + sin(a) * r
		if x > 80 and z > 80 and x < mapX - 80 and z < mapZ - 80 then
			local y = spGetGround(x, z)
			local _, ny = spGetNormal(x, z)
			if y > 5 and ny and ny > 0.93 and spTest(def, x, y, z, 0) >= 2 and not PendingNear(bot, x, z, 64) then
				if not scoreFn then return x, y, z end
				local s = scoreFn(x, z)
				valid = valid + 1
				if not bs or s > bs then bs, bx, by, bz = s, x, y, z end
				if valid >= 6 then break end
			end
		end
	end
	return bx, by, bz
end

--------------------------------------------------------------------------------
-- RESOURCES: the control loop's sensors
--------------------------------------------------------------------------------
local function RefreshRes(bot)
	local m, ms, mp, mi, mx = Spring.GetTeamResources(bot.team, "metal")
	local e, es, ep, ei, ex = Spring.GetTeamResources(bot.team, "energy")
	local r = bot.res
	r.m, r.ms, r.mp, r.mi, r.e, r.es, r.ep, r.ei = m or 0, max(1, ms or 1), mp or 0, mi or 0, e or 0, max(1, es or 1), ep or 0, ei or 0
	r.epS = r.epS * 0.85 + r.ep * 0.15
	r.eiS = r.eiS * 0.85 + r.ei * 0.15
	r.miS = (r.miS or r.mi) * 0.85 + r.mi * 0.15
	r.mpS = (r.mpS or r.mp) * 0.85 + r.mp * 0.15
	r.eStall = r.eStall * 0.94 + ((r.e < 0.08 * r.es and r.ep > r.ei) and 0.06 or 0)
	r.mStall = r.mStall * 0.94 + ((r.m < 0.04 * r.ms and r.mp > r.mi) and 0.06 or 0)
	r.mFloat = r.mFloat * 0.94 + ((r.m > 0.80 * r.ms) and 0.06 or 0)
end

-- 0..1: how badly the team needs more energy
local function EnergyDeficit(bot)
	local r = bot.res
	local d = 0
	if r.epS > 1 then d = d + Clamp((r.epS - r.eiS) / r.epS, -0.2, 1) * 0.55 end
	d = d + (1 - Clamp(r.e / r.es, 0, 1)) * 0.25
	return Clamp(d + r.eStall * 0.8, 0, 1)
end

--------------------------------------------------------------------------------
-- BUILDERS
--------------------------------------------------------------------------------
local function BestMexSpot(bot, builder, f, maxR)
	local def = bot.F.mex
	local ux, _, uz = spGetPos(builder)
	if not ux then return nil end
	local best, bestScore
	local R2 = maxR * maxR
	for _, s in ipairs(spots) do
		if not s.mine and not s.ally and not s.enemy and (not s.claim or s.claim < f - 900) then
			local d0 = Dist2(s.x, s.z, bot.bx, bot.bz)
			if d0 < R2 and s.y > 5 and spTest(def, s.x, s.y, s.z, 0) >= 2 then
				local sd = EnemyNear(bot.it, s.x, s.z, 700, f, true)
				local dE = bot.ex and Dist(s.x, s.z, bot.ex, bot.ez) or 3000
				local ownHalf = (f > 12000) or (dE > sqrt(d0))      -- before minute 7 only spots on our side of the map
				if sd <= 0 and ownHalf then
					local score = -Dist(s.x, s.z, ux, uz) - 0.35 * sqrt(d0) + 0.1 * min(dE, 3000)
					if not bestScore or score > bestScore then bestScore, best = score, s end
				end
			end
		end
	end
	return best
end

local function FreeSpotCount(bot, f, maxR)
	local n, R2 = 0, maxR * maxR
	for _, s in ipairs(spots) do
		if not s.mine and not s.ally and not s.enemy and Dist2(s.x, s.z, bot.bx, bot.bz) < R2 then n = n + 1 end
	end
	return n
end

-- own mexes and factories that have no defence next to them and are far from home or were attacked
local function ExposedAsset(bot, f)
	local best, bestScore
	for _, a in ipairs(bot.cen.assets) do
		if a.kind == "mex" or FACKIND[a.kind or ""] then
			local near = 0
			for _, d in ipairs(bot.cen.defs) do if Dist2(a.x, a.z, d.x, d.z) < 260 * 260 then near = near + 1 end end
			if near < (a.kind == "mex" and 1 or 2) then
				local hot = (bot.hotAt and f - (bot.hotAt[a.id] or -99999) < 2400) and 1 or 0
				local dFront = bot.fx and Dist(a.x, a.z, bot.fx, bot.fz) or 1000
				local sc = hot * 1000 + (a.kind == "mex" and 200 or 350) - dFront * 0.1
				if not bestScore or sc > bestScore then bestScore, best = sc, a end
			end
		end
	end
	return best, bestScore
end

local function GrayNear(x, z, r, limit)
	local out = {}
	if not Spring.GetFeaturesInCylinder then return out end
	for _, fid in ipairs(Spring.GetFeaturesInCylinder(x, z, r)) do
		local fd = Spring.GetFeatureDefID(fid)
		local fdef = fd and FeatureDefs[fd]
		if fdef and fdef.name == "vb_graymatter" then
			local _, _, e, _, left = Spring.GetFeatureResources(fid)
			if (e and e > 2) or (left and left > 0.05) then
				local fx, _, fz = Spring.GetFeaturePosition(fid)
				if fx then out[#out + 1] = { id = fid, d = Dist2(fx, fz, x, z) } end
			end
		end
	end
	table.sort(out, function(a, b) return a.d < b.d end)
	if limit and #out > limit then for k = #out, limit + 1, -1 do out[k] = nil end end
	return out
end

local function ReclaimGray(bot, u, x, z, r, f)
	local list = GrayNear(x, z, r, 6)
	if #list == 0 then return false end
	if EnemyNear(bot.it, x, z, 600, f, true) > 0 then return false end
	for k, g in ipairs(list) do spGiveOrder(u, CMD_RECLAIM, { g.id + maxUnits }, k > 1 and SHIFT or {}) end
	return true
end

-- the most damaged own unit / building in a circle (what the repairers go for)
local function DamagedNear(bot, x, z, r, minLoss, skip, structOnly)
	local best, bestScore, bestLoss
	for _, u in ipairs(Spring.GetUnitsInCylinder(x, z, r, bot.team)) do
		if u ~= skip then
			local i = info[spGetDefID(u)]
			if i and not (structOnly and i.mobile) then
				local h, mh, _, _, bp = spGetHealth(u)
				if h and mh and mh > 0 and (bp or 1) >= 1 then
					local loss = 1 - h / mh
					if loss >= minLoss then
						local sc = loss * (i.cost + 60) * (i.mobile and 1.3 or 1.0)
						if not bestScore or sc > bestScore then bestScore, best, bestLoss = sc, u, loss end
					end
				end
			end
		end
	end
	return best, bestLoss
end

-- an unfinished building of some size that another constructor started
local function UnfinishedNear(bot, x, z, r, skip)
	for _, u in ipairs(Spring.GetUnitsInCylinder(x, z, r, bot.team)) do
		if u ~= skip then
			local i = info[spGetDefID(u)]
			if i and not i.mobile and i.cost >= 100 then
				local _, _, _, _, bp = spGetHealth(u)
				if bp and bp < 1 then return u end
			end
		end
	end
end

-- middle of our extractors that lie away from the base (second jammer goes there)
local function MexCentre(bot)
	local sx, sz, n = 0, 0, 0
	for _, a in ipairs(bot.cen.assets) do
		if a.kind == "mex" and Dist2(a.x, a.z, bot.cx, bot.cz) > 600 * 600 then sx, sz, n = sx + a.x, sz + a.z, n + 1 end
	end
	if n == 0 then return nil end
	return sx / n, sz / n
end

-- where a new defence should stand: the lane of the last attack, an exposed asset, or the front
local function DefenseAnchor(bot, f, exposed)
	local la = bot.lastAlertPos
	if la and f - la.f < 6000 and random() < 0.6 then return la.x, la.z end
	if exposed and random() < 0.7 then return exposed.x, exposed.z end
	if bot.fx then return bot.fx, bot.fz end
	return bot.bx, bot.bz
end

local function ChooseBuild(bot, u, role, f)
	local F, res = bot.F, bot.res
	local ux, _, uz = spGetPos(u)
	if not ux then return end
	local mexN, solarN = Total(bot, "mex", f), Total(bot, "solar", f)
	local deficit = EnergyDeficit(bot)
	local cands = {}
	-- kind: the structure the candidate would build; a constructor that cannot build it never sees the candidate
	local function Add(score, fn, kind)
		if score <= 0 then return end
		if kind and not (F[kind] and CanBuild(u, F[kind])) then return end
		cands[#cands + 1] = { score, fn }
	end
	local homeR = (role == "base") and 950 or ((role == "tech") and 1400 or 1e9)
	local function Home(x, z) return Dist2(x, z, bot.bx, bot.bz) < homeR * homeR end
	-- a constructor out at an expansion only does local work: extractors, defences, repair, reclaim
	local far = (role ~= "base") and Dist2(ux, uz, bot.cx, bot.cz) > 900 * 900

	-- 1. first factory, then more factories when metal floats
	if FacTotal(bot, f) == 0 then
		Add(1500, function()
			local x, y, z = FindSpot(bot, F.fac, bot.bx + 220, bot.bz, 40, 260)
			if x then return Order(bot, u, "fac", x, y, z, f) end
		end, "fac")
	elseif not far and FacTotal(bot, f) < min(4, 1 + floor(mexN / 6)) and res.m > 500 and mexN >= 6 then
		Add(180 + 500 * res.mFloat, function()
			local sgn = random() < 0.5 and -1 or 1
			local ax, az = bot.fx and (bot.bx * 0.7 + bot.fx * 0.3) or bot.bx, bot.fz and (bot.bz * 0.7 + bot.fz * 0.3) or bot.bz
			local x, y, z = FindSpot(bot, F.fac, ax + 150, az + sgn * 220, 40, 320)
			if x then return Order(bot, u, "fac", x, y, z, f) end
		end, "fac")
	end

	-- 2. metal extractors: the first few at once, then as far as the spots are safe
	local wantMin = 3 + floor(f / 1800)
	local mexR = (role == "base") and 1100 or ((role == "tech") and 1200 or (900 + f * 0.6))
	local freeSpots = FreeSpotCount(bot, f, mexR)
	if freeSpots > 0 then
		local sc = 330 * G.eco - 260 * deficit
		if mexN < wantMin then sc = sc + 380 end
		if mexN < 3 then sc = sc + 300 end
		Add(max(sc, 70), function()
			local s = BestMexSpot(bot, u, f, mexR)
			if s then s.claim = f; return Order(bot, u, "mex", s.x, s.y, s.z, f) end
		end, "mex")
	end

	-- 3. energy: sun irises follow the measured deficit; hearts when the economy is big enough
	if solarN < 28 and not far then
		local sc = 90 + 560 * deficit
		if solarN < 3 + mexN * 2 then sc = sc + 120 * G.eco end
		if res.e > 0.92 * res.es and res.ei > res.epS * 1.3 then sc = 0 end
		Add(sc, function()
			local x, y, z = FindSpot(bot, F.solar, bot.cx, bot.cz, 60, 420, 30, function(px, pz)
				return -Dist(px, pz, bot.cx, bot.cz) - (bot.fx and 0.15 * max(0, 600 - Dist(px, pz, bot.fx, bot.fz)) or 0)
			end)
			if x and Home(x, z) then return Order(bot, u, "solar", x, y, z, f) end
		end, "solar")
	end
	local heartN = Total(bot, "heart", f)
	local hdef = F.heart and info[F.heart]
	if hdef and not far and heartN < (f > 18000 and 3 or 1) + floor(f / 30000) and f > 6000 and res.m > hdef.cost * 0.6 and mexN >= 5 then
		Add(120 + 520 * deficit, function()
			local x, y, z = FindSpot(bot, F.heart, bot.cx - 80, bot.cz, 60, 380)
			if x and Home(x, z) then return Order(bot, u, "heart", x, y, z, f) end
		end, "heart")
	end

	-- 4. radar (the eyes of the fair intelligence), storage when metal floats
	if F.radar and not far and Total(bot, "radar", f) < (f > 14000 and 2 or 1) and mexN >= 3 then
		Add(150, function()
			local ax, az = bot.fx or bot.bx + 300, bot.fz or bot.bz
			local x, y, z = FindSpot(bot, F.radar, bot.bx * 0.6 + ax * 0.4, bot.bz * 0.6 + az * 0.4, 40, 300)
			if x and Home(x, z) then return Order(bot, u, "radar", x, y, z, f) end
		end, "radar")
	end
	if F.store and not far and Total(bot, "store", f) < 1 + floor(f / 18000) and (mexN >= 6 or res.mFloat > 0.4) then
		Add(110 + 260 * res.mFloat, function()
			local x, y, z = FindSpot(bot, F.store, bot.cx, bot.cz, 60, 350)
			if x and Home(x, z) then return Order(bot, u, "store", x, y, z, f) end
		end, "store")
	end

	-- 5. jammers (tier 2 constructors only): hide the labs from enemy radar, later the extractor field.
	--    A jammer costs energy all the time, so it waits for a healthy energy balance.
	local jdef = F.jammer and info[F.jammer]
	if jdef and not far and f > 9000 and mexN >= 5 and deficit < 0.35 and res.m > jdef.cost * 1.5 then
		local jamN = Total(bot, "jammer", f)
		local cap = 1 + ((f > 24000) and 1 or 0) + ((bot.enemyRadar or bot.enemyArt) and 1 or 0)
		if jamN < cap then
			Add(140 + (bot.enemyArt and 140 or 0) + (bot.enemyRadar and 100 or 0) - 220 * deficit, function()
				local ax, az = bot.cx, bot.cz
				if jamN >= 1 then local mx, mz = MexCentre(bot); if mx then ax, az = mx, mz end end
				local x, y, z = FindSpot(bot, F.jammer, ax, az, 40, max(140, 0.3 * jdef.jam))
				if x and Dist2(x, z, bot.bx, bot.bz) < 2300 * 2300 then return Order(bot, u, "jammer", x, y, z, f) end
			end, "jammer")
		end
	end

	-- 6. defence: T1 turrets at exposed assets, heavy T1 turrets at the front, buried T2 ambush towers on the attack lane
	local d1 = Total(bot, "def1", f)
	local exposed, exScore = ExposedAsset(bot, f)
	local wantD1 = floor((2 + mexN * 0.5) * G.defense + bot.aggro * 0.5)
	if F.def1 and d1 < wantD1 and res.m > 150 and (f > 3600 or bot.aggro > 0) then
		Add(100 * G.defense + (exScore or 0) * 0.25 + bot.aggro * 60, function()
			local ox, oz = DefenseAnchor(bot, f, exposed)
			if not exposed and role ~= "base" and random() < 0.5 then ox, oz = ux, uz end
			local x, y, z = FindSpot(bot, F.def1, ox, oz, 40, 230)
			if x and Home(x, z) then return Order(bot, u, "def1", x, y, z, f) end
		end, "def1")
	end
	local d2 = Total(bot, "def2", f)
	if F.def2 and not far and d2 < min(6, floor(f / 7200 * G.defense) + bot.aggro) and res.m > 700 then
		Add(140 + bot.aggro * 80, function()
			local ox, oz = DefenseAnchor(bot, f, nil)
			local x, y, z = FindSpot(bot, F.def2, ox, oz, 60, 320)
			if x and Home(x, z) then return Order(bot, u, "def2", x, y, z, f) end
		end, "def2")
	end
	local d3def = F.def3 and info[F.def3]
	if d3def and not far and f > 10000 and res.m > d3def.cost * 1.3 then
		local d3 = Total(bot, "def3", f)
		if d3 < min(8, floor((f - 8000) / 6000 * G.defense) + bot.aggro) then
			Add(150 + bot.aggro * 90 + (exScore or 0) * 0.2, function()
				local ox, oz = DefenseAnchor(bot, f, exposed)
				local x, y, z = FindSpot(bot, F.def3, ox, oz, 60, 320)
				if x and Home(x, z) then return Order(bot, u, "def3", x, y, z, f) end
			end, "def3")
		end
	end

	-- 7. repair what the last fight left damaged, finish what another constructor started
	if G.repair ~= 0 then
		local dm, loss = DamagedNear(bot, ux, uz, 1100, 0.2, u, true)
		if dm then Add(70 + 420 * loss, function() spGiveOrder(u, CMD_REPAIR, { dm }, {}); return true end) end
		if res.m > 60 then
			local ub = UnfinishedNear(bot, ux, uz, 900, u)
			if ub then Add(125 + 150 * res.mFloat, function() spGiveOrder(u, CMD_REPAIR, { ub }, {}); return true end) end
		end
	end

	-- 8. eat the gray matter the dead leave behind when energy is short
	if deficit > 0.25 or res.e < 0.5 * res.es then
		Add(60 + 380 * deficit, function()
			return ReclaimGray(bot, u, ux, uz, 900, f) or ReclaimGray(bot, u, bot.cx, bot.cz, 1000, f)
		end)
	end

	-- 9. nothing better: help the factory (assist also speeds the T2 upgrade up)
	Add(20, function()
		for _, fac in ipairs(bot.cen.facs) do spGiveOrder(u, CMD_GUARD, { fac }, {}) return true end
	end)

	table.sort(cands, function(a, b) return a[1] > b[1] end)
	for _, c in ipairs(cands) do
		if c[2]() then return end
	end
end

local function BuilderThink(bot, f)
	local cen = bot.cen
	-- roles: the commander stays home; tier 2 constructors are the tech crew (jammers, def3) near the base;
	-- of the T1 constructors every third one assists, the others expand
	for idx, u in ipairs(cen.cons) do bot.builderRole[u] = ((idx % 3 == 0) and "assist") or "expand" end
	for _, u in ipairs(cen.con2) do bot.builderRole[u] = "tech" end
	for _, u in ipairs(cen.coms) do bot.builderRole[u] = "base" end
	local all = {}
	for _, u in ipairs(cen.coms) do all[#all + 1] = u end
	for _, u in ipairs(cen.con2) do all[#all + 1] = u end
	for _, u in ipairs(cen.cons) do all[#all + 1] = u end
	for _, u in ipairs(all) do
		if Idle(u) and Built(u) then
			local role = bot.builderRole[u]
			if role == "assist" and bot.res.mFloat < 0.2 and FacTotal(bot, f) > 0 and #cen.facs > 0 and f > 3000 and random() < 0.7 then
				spGiveOrder(u, CMD_GUARD, { cen.facs[1 + (u % #cen.facs)] }, {})
			else
				ChooseBuild(bot, u, (role == "assist") and "expand" or role, f)
			end
		end
	end
	-- constructors run from known enemy armies
	local runners = {}
	for _, u in ipairs(cen.cons) do runners[#runners + 1] = u end
	for _, u in ipairs(cen.con2) do runners[#runners + 1] = u end
	for _, u in ipairs(runners) do
		local x, _, z = spGetPos(u)
		if x and (bot.flee[u] or 0) < f then
			local sd = EnemyNear(bot.it, x, z, 520, f, true)
			if sd > 0 then
				bot.flee[u] = f + 240
				spGiveOrder(u, CMD_MOVE, { bot.bx, spGetGround(bot.bx, bot.bz), bot.bz }, {})
			end
		end
	end
end
--------------------------------------------------------------------------------
-- PRODUCTION: what to build, judged against the enemy army the bot has really seen
--------------------------------------------------------------------------------
local PRIOR = { raider = 0.26, assault = 0.38, art = 0.20, heavy = 0.16 }
local MAXSHARE = { raider = 0.45, assault = 0.65, art = 0.35, heavy = 0.40 }
local mcache = {}

-- ln of the cost efficiency of unit a against unit b (> 0: a is the better buy); range gives the longer unit an edge
local function Matchup(a, b)
	local key = a * 8192 + b
	local v = mcache[key]
	if v then return v end
	local A, B = info[a], info[b]
	local kite = Clamp((A.range + 1) / (B.range + 1), 0.5, 2.0)
	local da, db = A.dps * kite ^ 0.5, B.dps / kite ^ 0.5
	local ea = sqrt(max(1e-3, da * A.hp)) / A.cost
	local eb = sqrt(max(1e-3, db * B.hp)) / B.cost
	v = log(ea / eb)
	mcache[key] = v
	return v
end

local function EnemyComposition(bot)
	local list, tot = {}, 0
	for d, v in pairs(bot.it.mem) do
		local i = info[d]
		if i and i.mobile and i.dps > 0 then list[#list + 1] = { d, v }; tot = tot + v end
	end
	return list, tot
end

local function PickUnit(bot, facKind, f)
	local F, res, cen = bot.F, bot.res, bot.cen
	local maxTier = TierOf(facKind)
	local comp, ctot = EnemyComposition(bot)
	local list, total = {}, 0
	local frontline = (cen.roleVal.assault or 0) + (cen.roleVal.heavy or 0)
	local armyVal = max(1, cen.armyVal)
	for _, role in ipairs(ROLES) do
		for t = 1, maxTier do
			local kind = role .. (t == 1 and "" or tostring(t))
			local def = F[kind]
			local i = def and info[def]
			if i then
				local w = PRIOR[role] * (bot.roleMul[role] or 1) * ((t == maxTier) and 1.0 or 0.4)
				if ctot > 0 then
					local s = 0
					for _, c in ipairs(comp) do s = s + c[2] * Matchup(def, c[1]) end
					w = w * exp(Clamp(s / ctot, -1.5, 1.5) * 1.3)
				end
				local share = (cen.roleVal[role] or 0) / armyVal
				w = w / (1 + 3 * max(0, share - MAXSHARE[role]))
				if role == "heavy" then
					local have = Count(bot, kind)
					if f < 5000 or have >= 2 + floor(f / 8000) then w = 0 end
				elseif role == "art" and frontline < 3 * AVG.cost and f < 12000 then
					w = w * 0.3
				elseif role == "raider" and f < 5400 and bot.rush then
					w = w * 1.7
				end
				if res.m < i.cost * 0.4 and res.mFloat < 0.3 then w = w * 0.25 end
				if w > 0 then list[#list + 1] = { def, w }; total = total + w end
			end
		end
	end
	if total <= 0 then return nil end
	local pick, run = random() * total, 0
	for _, o in ipairs(list) do
		run = run + o[2]
		if run >= pick then return o[1] end
	end
	return list[#list][1]
end

-- tier up: the upgrade button of vb_factory_upgrade exists exactly while an upgrade is possible
local function MaybeUpgrade(bot, fac, f)
	local fk = kindOf[spGetDefID(fac)]
	if not fk or not FACKIND[fk] then return false end
	if GG.VB_FactoryBusy and GG.VB_FactoryBusy(fac) then return true end
	if not Spring.FindUnitCmdDesc(fac, CMD_UPGRADE) then return false end
	if bot.upgradeTried and f - bot.upgradeTried < 900 then return false end
	local nextTier = TierOf(fk) + 1
	local frame = G.tech_frame * (SKILL_TECH[bot.skill] or 1) * (nextTier == 2 and 1 or 2.2)
	if f < frame then return false end
	local cen, res = bot.cen, bot.res
	if Total(bot, "mex", f) < (nextTier == 2 and 5 or 8) or #cen.cons < (nextTier == 2 and 2 or 3) then return false end
	if bot.alert and f - bot.alert.f < 600 and #cen.facs < 2 then return false end    -- not while the only lab is needed
	if nextTier == 2 and Count(bot, "fac2") + Count(bot, "fac3") >= 1 and res.mFloat < 0.3 then return false end   -- a second T2 lab only from surplus
	if #cen.facs >= 2 then                                                             -- never freeze every lab at once
		local busy = 0
		for _, o in ipairs(cen.facs) do if GG.VB_FactoryBusy and GG.VB_FactoryBusy(o) then busy = busy + 1 end end
		if busy >= #cen.facs - 1 then return false end
	end
	local needM, needE = min(nextTier == 2 and 1500 or 3000, res.ms * 0.8), min(nextTier == 2 and 2000 or 4000, res.es * 0.8)
	if res.m < needM or res.e < needE then return false end
	bot.upgradeTried = f
	spGiveOrder(fac, CMD_UPGRADE, {}, {})
	Log(string.format("t%.0f upgrades a factory to tier %.0f (frame %.0f)", bot.team, nextTier, f))
	return (GG.VB_FactoryBusy and GG.VB_FactoryBusy(fac)) or false
end

local function FactoryQueue(fac)
	local q = Spring.GetFactoryCommandCount and Spring.GetFactoryCommandCount(fac)
	if q == nil and Spring.GetFactoryCommands then q = Spring.GetFactoryCommands(fac, 0) end
	if type(q) == "table" then q = #q end
	return q or 0
end

local function FactoryThink(bot, fac, f)
	if GG.VB_FactoryBusy and GG.VB_FactoryBusy(fac) then return end
	if MaybeUpgrade(bot, fac, f) then return end
	local F, res, cen = bot.F, bot.res, bot.cen
	local depth = 2 + ((res.mFloat > 0.5) and 1 or 0) + ((res.mFloat > 0.8) and 1 or 0)
	if FactoryQueue(fac) >= depth then return end
	-- constructors: enough for the free spots, the clock and a few assistants
	local free = FreeSpotCount(bot, f, 1000 + f * 0.6)
	local wantCons = Clamp(2 + floor(f / 5400) + floor(free / 5), 2, 8)
	if F.con and Count(bot, "con") + Pending(bot, "con", f) < wantCons and res.m > 90 then
		spGiveOrder(fac, -F.con, {}, {}); bot.pend[#bot.pend + 1] = { kind = "con", x = 0, z = 0, f = f }
		return
	end
	local fk = kindOf[spGetDefID(fac)]
	local tier = TierOf(fk)
	-- tier 2 constructors: the only ones that can raise jammers and the buried tier 3 towers
	if F.con2 and tier >= 2 then
		local mexN = Count(bot, "mex")
		local want2 = ((f > 8000) and 1 or 0) + ((mexN >= 10 and f > 18000) and 1 or 0) + ((f > 36000) and 1 or 0)
		if Count(bot, "con2") + Pending(bot, "con2", f) < want2 and res.m > 160 then
			spGiveOrder(fac, -F.con2, {}, {}); bot.pend[#bot.pend + 1] = { kind = "con2", x = 0, z = 0, f = f }
			return
		end
	end
	-- scouts: the fair intelligence needs eyes
	local scoutN = Count(bot, "scout")
	if F.scout and scoutN < (f < 7200 and 1 or 2) and f > 300 and res.m > 40 then
		spGiveOrder(fac, -F.scout, {}, {}); bot.pend[#bot.pend + 1] = { kind = "scout", x = 0, z = 0, f = f }
		return
	end
	-- repair crews: support units mend the army and gnaw the gray matter; one more per ~4000 metal of army
	if G.repair ~= 0 then
		local supKind = (tier >= 2 and F.support2) and "support2" or "support"
		local supDef = F[supKind]
		local have = #cen.sup + Pending(bot, "support", f) + Pending(bot, "support2", f)
		local want = Clamp(1 + floor(cen.armyVal / 4000), 1, 6)
		if supDef and have < want and f > 3000 and res.m > 150 then
			spGiveOrder(fac, -supDef, {}, {}); bot.pend[#bot.pend + 1] = { kind = supKind, x = 0, z = 0, f = f }
			return
		end
	end
	local def = PickUnit(bot, fk, f) or F.raider
	if def then spGiveOrder(fac, -def, {}, {}) end
end

--------------------------------------------------------------------------------
-- CENSUS: sort every own unit into its job once per second
--------------------------------------------------------------------------------
local function Census(bot, f)
	local cen = { coms = {}, cons = {}, con2 = {}, facs = {}, line = {}, raiders = {}, sup = {}, scouts = {}, assets = {}, defs = {}, roleVal = {}, armyVal = 0 }
	local units = spGetTeamUnits(bot.team)
	local sx, sz, sn = 0, 0, 0
	for k = 1, #units do
		local u = units[k]
		local d = spGetDefID(u)
		local i = info[d]
		local kind = kindOf[d]
		if i and kind and Built(u) then
			local x, _, z = spGetPos(u)
			if x then
				local base = i.base
				if kind == "com" then cen.coms[#cen.coms + 1] = u; sx, sz, sn = sx + x, sz + z, sn + 1
				elseif kind == "con" then cen.cons[#cen.cons + 1] = u
				elseif kind == "con2" then cen.con2[#cen.con2 + 1] = u
				elseif FACKIND[kind] then cen.facs[#cen.facs + 1] = u; sx, sz, sn = sx + x, sz + z, sn + 1
				elseif COMBAT[base] then
					if not (bot.rtr[u] and bot.rtr[u] > f) then
						if base == "raider" then cen.raiders[#cen.raiders + 1] = u else cen.line[#cen.line + 1] = u end
					end
					cen.roleVal[base] = (cen.roleVal[base] or 0) + i.cost
					cen.armyVal = cen.armyVal + i.cost
				elseif base == "support" then cen.sup[#cen.sup + 1] = u
				elseif base == "scout" then cen.scouts[#cen.scouts + 1] = u end
				if kind == "mex" or kind == "com" or FACKIND[kind] or kind == "solar" or kind == "heart" then
					cen.assets[#cen.assets + 1] = { id = u, kind = kind, x = x, z = z }
				elseif DEFKIND[kind] then
					cen.defs[#cen.defs + 1] = { id = u, kind = kind, x = x, z = z }
				end
			end
		end
	end
	if sn > 0 then bot.cx, bot.cz = sx / sn, sz / sn end
	bot.com = cen.coms[1]
	bot.cen = cen
	local mexN = Count(bot, "mex")
	if mexN > bot.st.mexPeak then bot.st.mexPeak = mexN end
	if bot.st.t2 < 0 and Count(bot, "fac2") > 0 then bot.st.t2 = f end
	if bot.st.t3 < 0 and Count(bot, "fac3") > 0 then bot.st.t3 = f end
	-- what the enemy shows us decides the jammer: radar buildings and a lot of artillery
	local radar = false
	for _, rec in ipairs(bot.it.stat) do
		local i = rec.def and info[rec.def]
		if i and i.kind == "radar" then radar = true break end
	end
	local arts, tot = 0, 0
	for d, v in pairs(bot.it.mem) do
		tot = tot + v
		local i = info[d]
		if i and i.base == "art" then arts = arts + v end
	end
	bot.enemyRadar = radar
	bot.enemyArt = tot > 0 and arts / tot > 0.15
end

--------------------------------------------------------------------------------
-- ALERTS: is something of ours under attack?
--------------------------------------------------------------------------------
local function DetectAlert(bot, f)
	local it = bot.it
	local best, bestS = nil, 0
	for _, a in ipairs(bot.cen.assets) do
		local sd, sh, n = EnemyNear(it, a.x, a.z, 650, f, false)
		if n > 0 then
			local s = Strength(sd, sh)
			if a.kind == "com" or FACKIND[a.kind] then s = s * 1.5 end
			if s > bestS then bestS, best = s, a end
		end
	end
	if best then
		local fresh = (not bot.alert) or f - bot.alert.f > 900
		bot.lastAlertPos = { x = best.x, z = best.z, f = f }
		bot.alert = { x = best.x, z = best.z, f = f, str = bestS, crit = (best.kind == "com" or FACKIND[best.kind] or Dist2(best.x, best.z, bot.cx, bot.cz) < 700 * 700) }
		if fresh then bot.aggro = min(4, bot.aggro + 1); Log(string.format("t%.0f alert at %.0f,%.0f (aggro %.0f)", bot.team, best.x, best.z, bot.aggro)) end
	elseif bot.alert and f - bot.alert.f > 600 then
		bot.alert = nil
	end
	if not bot.alert and bot.aggro > 0 and f - (bot.lastAggroDecay or 0) > 5400 then
		bot.aggro = bot.aggro - 1; bot.lastAggroDecay = f
	end
end

--------------------------------------------------------------------------------
-- WAR
--------------------------------------------------------------------------------
local function MoveTo(list, x, z)
	if #list > 0 then spGiveOrderArray(list, CMD_MOVE, { x, spGetGround(x, z), z }, {}) end
end
local function FightTo(list, x, z)
	if #list > 0 then spGiveOrderArray(list, CMD_FIGHT, { x, spGetGround(x, z), z }, {}) end
end

local function PickTarget(bot, sd, sh, val, f)
	local it = bot.it
	local myS = Strength(sd, sh)
	local best, bestScore, bestFeas, bestEs
	for _, t in ipairs(it.targets) do
		local esd, esh = EnemyNear(it, t.x, t.z, 450, f, true)
		local es = Strength(esd, esh)
		local feas = true
		if not t.suspect then
			feas = myS >= G.attack_ratio * es
			if not feas and myS >= es and val >= 2.5 * G.attack_value then feas = true end
		end
		if t.com and es > 0 and myS < 1.1 * es then feas = false end
		local dist = Dist(t.x, t.z, bot.cx, bot.cz)
		local sc = t.val * (feas and 1 or 0.02) / (1 + dist / 2200) / (1 + es / (myS + 1))
		if t.suspect then sc = sc * 0.6 end
		if not bestScore or sc > bestScore then bestScore, best, bestFeas, bestEs = sc, t, feas, es end
	end
	return best, bestFeas, bestEs
end

local function TargetAlive(bot, t, cx, cz, f)
	if not t then return false end
	local it = bot.it
	if t.com then
		for _, c in ipairs(it.coms) do if f - c.f < 600 and Dist2(c.x, c.z, t.x, t.z) < 900 * 900 then return true end end
		return false
	end
	if t.suspect then
		if cx and Dist2(cx, cz, t.x, t.z) < 450 * 450 then
			local has = false
			for _, rec in ipairs(it.stat) do if Dist2(rec.x, rec.z, t.x, t.z) < 700 * 700 then has = true break end end
			if not has then if t.start then t.start.cleared = true end return false end
		end
		return true
	end
	for _, rec in ipairs(it.stat) do
		if rec.def and Dist2(rec.x, rec.z, t.x, t.z) < 380 * 380 then return true end
	end
	local _, _, n = EnemyNear(it, t.x, t.z, 450, f, false)
	return n > 0
end

local function EndWave(bot, m, f)
	if not m.mark then return end
	local dl, dk = bot.st.lost - m.mark.lost, bot.st.killed - m.mark.killed
	if dl > 0.7 * (m.startVal or 1) and dk < dl then
		bot.attackMul = min(2.0, bot.attackMul * 1.25); bot.st.bad = bot.st.bad + 1
	elseif dk > 0 and dk >= 1.5 * dl then
		bot.attackMul = max(0.6, bot.attackMul * 0.90); bot.st.good = bot.st.good + 1
	end
	Log(string.format("t%.0f wave over: lost %.0f killed %.0f -> attackMul %.2f", bot.team, dl, dk, bot.attackMul))
	m.mark = nil
end

local function GatherIdle(units, rx, rz)
	for _, u in ipairs(units) do
		if Idle(u) then
			local x, _, z = spGetPos(u)
			if x and Dist2(x, z, rx, rz) > 400 * 400 then
				spGiveOrder(u, CMD_MOVE, { rx + random(-120, 120), spGetGround(rx, rz), rz + random(-120, 120) }, {})
			end
		end
	end
end

local function MainArmy(bot, units, f)
	local m, it = bot.main, bot.it
	local rx, rz = bot.fx, bot.fz
	if #units == 0 then
		if m.state ~= "gather" then EndWave(bot, m, f) end
		m.state = "gather"; return
	end
	local cx, cz = Centroid(units)
	if not cx then return end
	m.cx, m.cz = cx, cz
	local sd, sh, val = UnitsStrength(units)
	local myS = Strength(sd, sh)
	local need = G.attack_value * (SKILL_NEED[bot.skill] or 1) * (1 + f / 36000) * bot.attackMul / G.aggression
	local alert = bot.alert

	-- 1. home defence: a hit on the commander / a factory / the base pulls the army back;
	--    a hit on an outlying asset sends it only while it is at home and clearly stronger
	if alert and f - alert.f < 300 and m.state ~= "defend" and m.state ~= "retreat" then
		local esd, esh = EnemyNear(it, alert.x, alert.z, 650, f, false)
		local es = Strength(esd, esh)
		local go
		if alert.crit then go = (myS * 1.3 > es) or m.state == "gather"
		elseif m.state == "gather" then go = myS > 1.2 * es end
		if go then
			if m.state == "assault" or m.state == "stage" then EndWave(bot, m, f) end
			m.state, m.since = "defend", f
			FightTo(units, alert.x, alert.z)
			return
		end
	end

	if m.state == "defend" then
		if alert and f - alert.f < 300 then
			for _, u in ipairs(units) do if Idle(u) then FightTo({ u }, alert.x, alert.z) end end
		elseif f - m.since > 300 then
			m.state = "gather"; m.last = f
		end
		return
	end

	if m.state == "gather" then
		GatherIdle(units, rx, rz)
		if val >= need and f - m.last > 1200 and not (alert and f - alert.f < 300) then
			local t, feas = PickTarget(bot, sd, sh, val, f)
			if t and feas then
				m.tgt, m.since, m.startVal, m.bad = t, f, val, 0
				m.mark = { lost = bot.st.lost, killed = bot.st.killed }
				bot.st.waves = bot.st.waves + 1
				local dx, dz = cx - t.x, cz - t.z
				local len = max(1, sqrt(dx * dx + dz * dz))
				local sdist = min(750, len * 0.8)
				m.stageX, m.stageZ = t.x + dx / len * sdist, t.z + dz / len * sdist
				m.state = "stage"
				MoveTo(units, m.stageX, m.stageZ)
				Log(string.format("t%.0f wave %.0f: %.0f units (value %.0f) stage -> target %.0f,%.0f%s", bot.team, bot.st.waves, #units, val, t.x, t.z, t.com and " [COMMANDER]" or ""))
			end
		end
		return
	end

	if m.state == "stage" then
		local near = 0
		for _, u in ipairs(units) do
			local x, _, z = spGetPos(u)
			if x and Dist2(x, z, m.stageX, m.stageZ) < 450 * 450 then near = near + 1 end
		end
		if near >= 0.7 * #units or f - m.since > 1500 then
			m.state, m.since = "assault", f
			FightTo(units, m.tgt.x, m.tgt.z)
		end
		return
	end

	if m.state == "assault" then
		local esd, esh, en = EnemyNear(it, cx, cz, 700, f, true)
		if en > 0 then
			if myS / (Strength(esd, esh) + 1) < G.retreat_ratio then m.bad = m.bad + 1 else m.bad = max(0, m.bad - 1) end
		else
			m.bad = max(0, m.bad - 1)
		end
		if m.bad >= 2 or val < 0.35 * (m.startVal or 1) then
			m.state, m.since = "retreat", f
			MoveTo(units, rx, rz)
			Log(string.format("t%.0f retreats (bad %.0f, value %.0f of %.0f)", bot.team, m.bad, val, m.startVal or 0))
			return
		end
		if not TargetAlive(bot, m.tgt, cx, cz, f) then
			local t, feas = PickTarget(bot, sd, sh, val, f)
			if t and feas and f - m.since < 9000 then
				m.tgt, m.since = t, f
				FightTo(units, t.x, t.z)
			else
				EndWave(bot, m, f)
				m.state, m.since = "retreat", f
				MoveTo(units, rx, rz)
			end
			return
		end
		for _, u in ipairs(units) do if Idle(u) then FightTo({ u }, m.tgt.x, m.tgt.z) end end
		-- reinforcements: groups of idle units that gathered at home join the wave
		local idle = {}
		for _, u in ipairs(bot.reinfIdle or {}) do idle[#idle + 1] = u end
		if #idle >= 4 then FightTo(idle, m.tgt.x, m.tgt.z) end
		return
	end

	if m.state == "retreat" then
		local back = Dist2(cx, cz, rx, rz) < 500 * 500
		if back or f - m.since > 900 then
			EndWave(bot, m, f)
			m.state, m.last = "gather", f
		end
	end
end

-- the raid squad: fast units that snipe lightly defended enemy extractors and run from armies
local function RaidSquad(bot, units, f)
	local r, it = bot.raid, bot.it
	local rx, rz = bot.fx, bot.fz
	if #units == 0 then r.state = "idle"; return end
	local cx, cz = Centroid(units)
	if not cx then return end
	local sd, sh, val = UnitsStrength(units)
	local myS = Strength(sd, sh)
	local esd, esh, en = EnemyNear(it, cx, cz, 600, f, true)
	if r.state == "raid" then
		if en > 0 and myS < 0.9 * Strength(esd, esh) then
			r.state, r.since, r.last = "home", f, f
			MoveTo(units, rx, rz)
			return
		end
		local alive = false
		for _, rec in ipairs(it.stat) do
			if rec.def and Dist2(rec.x, rec.z, r.tx, r.tz) < 120 * 120 then alive = true break end
		end
		if not alive or f - r.since > 1800 then r.state, r.last = "idle", f
		else for _, u in ipairs(units) do if Idle(u) then FightTo({ u }, r.tx, r.tz) end end end
		r.cx, r.cz = cx, cz
		return
	end
	GatherIdle(units, rx, rz)
	if f - r.last < 600 or #units < 4 then return end
	local best, bestScore
	for _, rec in ipairs(it.stat) do
		local i = rec.def and info[rec.def]
		if i and i.kind == "mex" then
			local ed, eh = EnemyNear(it, rec.x, rec.z, 400, f, true)
			local es = Strength(ed, eh)
			if es < 0.5 * myS then
				local sc = -Dist(rec.x, rec.z, cx, cz) - es * 2
				if not bestScore or sc > bestScore then bestScore, best = sc, rec end
			end
		end
	end
	if best then
		r.state, r.since, r.tx, r.tz = "raid", f, best.x, best.z
		FightTo(units, best.x, best.z)
		Log(string.format("t%.0f raid on %.0f,%.0f with %.0f units", bot.team, best.x, best.z, #units))
	else
		r.last = f
	end
end

-- support units: mend wounded units and buildings (behind the army while it fights, at the rally point and the
-- base otherwise), eat gray matter when energy is short, and keep out of enemy armies when the army is home
local function SupportThink(bot, f)
	local res, m, cen = bot.res, bot.main, bot.cen
	local active = m.cx and (m.state == "assault" or m.state == "stage")
	for _, u in ipairs(cen.sup) do
		local ux, _, uz = spGetPos(u)
		if ux and not active and (bot.flee[u] or 0) < f and EnemyNear(bot.it, ux, uz, 450, f, true) > 0 then
			bot.flee[u] = f + 240
			spGiveOrder(u, CMD_MOVE, { bot.bx, spGetGround(bot.bx, bot.bz), bot.bz }, {})
		elseif ux and Idle(u) then
			local done = false
			if G.repair ~= 0 then
				local zones = {}
				if active then zones[#zones + 1] = { m.cx, m.cz, 750 } end
				zones[#zones + 1] = { ux, uz, 700 }
				zones[#zones + 1] = { bot.fx, bot.fz, 900 }
				zones[#zones + 1] = { bot.cx, bot.cz, 1000 }
				for _, z in ipairs(zones) do
					local t = DamagedNear(bot, z[1], z[2], z[3], 0.12, u)
					if t then spGiveOrder(u, CMD_REPAIR, { t }, {}); done = true break end
				end
			end
			if not done and res.e < 0.95 * res.es then
				if active then done = ReclaimGray(bot, u, m.cx, m.cz, 900, f) end
				if not done then done = ReclaimGray(bot, u, ux, uz, 800, f) end
				if not done then done = ReclaimGray(bot, u, bot.cx, bot.cz, 1200, f) end
			end
			if not done then
				-- wait where the wounded will be: a little behind the army, or at the rally point
				local gx, gz = bot.fx, bot.fz
				if active then
					local dx, dz = bot.bx - m.cx, bot.bz - m.cz
					local len = max(1, sqrt(dx * dx + dz * dz))
					gx, gz = m.cx + dx / len * 300, m.cz + dz / len * 300
				end
				if Dist2(ux, uz, gx, gz) > 350 * 350 then
					spGiveOrder(u, CMD_MOVE, { gx, spGetGround(gx, gz), gz }, {})
				end
			end
		end
	end
end

local function ArmyTick(bot, f)
	local cen = bot.cen
	DetectAlert(bot, f)
	-- raid squad membership (a stable subset of the raiders)
	local alive = {}
	for _, u in ipairs(cen.raiders) do alive[u] = true end
	for u in pairs(bot.raidSet) do if not alive[u] then bot.raidSet[u] = nil end end
	local raidN = 0
	for _ in pairs(bot.raidSet) do raidN = raidN + 1 end
	local raidWant = (G.raid ~= 0 and bot.skill >= 2 and f > 2400) and min(8, floor(#cen.raiders * 0.5)) or 0
	for _, u in ipairs(cen.raiders) do
		if raidN >= raidWant then break end
		if not bot.raidSet[u] then bot.raidSet[u] = true; raidN = raidN + 1 end
	end
	local main, raid = {}, {}
	for _, u in ipairs(cen.line) do main[#main + 1] = u end
	for _, u in ipairs(cen.raiders) do
		if bot.raidSet[u] then raid[#raid + 1] = u else main[#main + 1] = u end
	end
	-- units that idle at the rally point are the home guard / reinforcements
	bot.reinfIdle = {}
	if bot.main.state == "assault" then
		for _, u in ipairs(main) do
			if Idle(u) then
				local x, _, z = spGetPos(u)
				if x and Dist2(x, z, bot.fx, bot.fz) < 450 * 450 then bot.reinfIdle[#bot.reinfIdle + 1] = u end
			end
		end
	end
	bot.mainUnits, bot.raidUnits = main, raid
	MainArmy(bot, main, f)
	RaidSquad(bot, raid, f)
	SupportThink(bot, f)
end

--------------------------------------------------------------------------------
-- SCOUTS: explore by information age
--------------------------------------------------------------------------------
local cells = nil
local function BuildCells()
	cells = {}
	local step = 640
	for x = step / 2, mapX, step do
		for z = step / 2, mapZ, step do cells[#cells + 1] = { x = x, z = z, seen = -99999, claim = -99999 } end
	end
end

local function ScoutTick(bot, f)
	if not cells then BuildCells() end
	if spPosInLos then
		for _, c in ipairs(cells) do
			local y = spGetGround(c.x, c.z)
			if spPosInLos(c.x, y, c.z, bot.ally) then c.seen = f end
		end
	end
	for _, u in ipairs(bot.cen.scouts) do
		if Idle(u) then
			local ux, _, uz = spGetPos(u)
			if ux then
				local best, bestScore
				for _, c in ipairs(cells) do
					if f - c.claim > 900 then
						local sc = (f - c.seen) - 0.4 * Dist(ux, uz, c.x, c.z)
						for _, p in ipairs(bot.enemyStarts or {}) do
							if not p.cleared and Dist2(c.x, c.z, p.x, p.z) < 500 * 500 then sc = sc + 1500 end
						end
						local sd = EnemyNear(bot.it, c.x, c.z, 500, f, true)
						if sd > 0 then sc = sc - 3000 end
						if not bestScore or sc > bestScore then bestScore, best = sc, c end
					end
				end
				if best then
					best.claim = f
					spGiveOrder(u, CMD_MOVE, { best.x, spGetGround(best.x, best.z) + 40, best.z }, {})
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- MICRO: kiting, focus fire, wounded units step back (skill 2 and 3)
--------------------------------------------------------------------------------
local function MicroTick(bot, f)
	local it = bot.it
	if #it.mob == 0 then return end
	local m = bot.main
	local fight = (m.state == "assault") or (bot.raid.state == "raid") or (m.state == "defend")
	if not fight then return end
	local list = {}
	for _, u in ipairs(bot.mainUnits or {}) do list[#list + 1] = u end
	for _, u in ipairs(bot.raidUnits or {}) do list[#list + 1] = u end
	if #list == 0 then return end
	local budget = 36
	-- focus target: the enemy that dies fastest per threat (high dps, low hp) near the army
	local focus
	if bot.skill >= 3 and m.cx then
		local bs
		for _, rec in ipairs(it.mob) do
			local i = rec.def and info[rec.def]
			if i and i.dps > 0 and f - rec.f < 40 and Dist2(rec.x, rec.z, m.cx, m.cz) < 750 * 750 then
				local sc = (i.dps + 1) / (i.hp * (rec.hpf or 1))
				if not bs or sc > bs then bs, focus = sc, rec end
			end
		end
	end
	local gx, gz = (m.tgt and m.tgt.x) or bot.fx, (m.tgt and m.tgt.z) or bot.fz
	bot.microIdx = (bot.microIdx or 0)
	local n = #list
	for step = 1, min(n, 60) do
		if budget <= 0 then break end
		local u = list[((bot.microIdx + step) % n) + 1]
		local i = info[spGetDefID(u)]
		local x, y, z = spGetPos(u)
		if i and x and i.dps > 0 then
			-- nearest fresh enemy
			local ne, nd2
			for _, rec in ipairs(it.mob) do
				if f - rec.f < 40 then
					local d2 = Dist2(rec.x, rec.z, x, z)
					if not nd2 or d2 < nd2 then nd2, ne = d2, rec end
				end
			end
			if ne and nd2 < (i.range + 300) ^ 2 then
				local nd = sqrt(nd2)
				local ei = ne.def and info[ne.def]
				local h, mh = spGetHealth(u)
				local frac = (h and mh and mh > 0) and h / mh or 1
				local mend = G.repair ~= 0 and #bot.cen.sup > 0
				if frac < (mend and 0.32 or 0.22) and nd < i.range + 200 then
					bot.rtr[u] = f + (mend and 3600 or 1800)
					spGiveOrder(u, CMD_MOVE, { bot.fx + random(-100, 100), spGetGround(bot.fx, bot.fz), bot.fz + random(-100, 100) }, {})
					budget = budget - 1
				elseif ei and ei.range > 0 and i.range >= ei.range * 1.15 and i.speed >= ei.speed * 0.85 and nd < 0.62 * i.range then
					local vx, vz = x - ne.x, z - ne.z
					local len = max(1, sqrt(vx * vx + vz * vz))
					local tx, tz = x + vx / len * 160, z + vz / len * 160
					tx, tz = Clamp(tx, 80, mapX - 80), Clamp(tz, 80, mapZ - 80)
					spGiveOrder(u, CMD_MOVE, { tx, spGetGround(tx, tz), tz }, {})
					spGiveOrder(u, CMD_FIGHT, { gx, spGetGround(gx, gz), gz }, SHIFT)
					budget = budget - 2
				elseif focus and Dist2(focus.x, focus.z, x, z) <= (i.range + 40) ^ 2 then
					spGiveOrder(u, CMD_ATTACK, { focus.id }, {})
					spGiveOrder(u, CMD_FIGHT, { gx, spGetGround(gx, gz), gz }, SHIFT)
					budget = budget - 2
				end
			end
		end
	end
	bot.microIdx = (bot.microIdx + 60) % max(1, n)
	-- wounded units that rested long enough rejoin
	for u, t in pairs(bot.rtr) do
		if t > f then
			local h, mh = spGetHealth(u)
			if h and mh and mh > 0 and h / mh > ((G.repair ~= 0 and #bot.cen.sup > 0) and 0.8 or 0.6) then bot.rtr[u] = nil end
		end
	end
end

--------------------------------------------------------------------------------
-- COMMANDER: D-gun and Q-gun on clusters that come close
--------------------------------------------------------------------------------
local function CommanderTick(bot, f)
	local com = bot.com
	if not com then return end
	local i = info[spGetDefID(com)]
	if not i or not i.gun then return end
	local x, y, z = spGetPos(com)
	if not x then return end
	for slot, g in ipairs(i.gun) do
		local cmd = CMD_GUN[slot]
		if cmd and f >= (bot.gunReady[slot] or 0) and Spring.FindUnitCmdDesc(com, cmd) and bot.res.e >= g.energy * 1.2 + 100 then
			local best, bestVal = nil, 0
			for _, rec in ipairs(bot.it.mob) do
				if rec.def and f - rec.f < 40 and Dist2(rec.x, rec.z, x, z) < (g.range - 30) ^ 2 then
					local val = 0
					for _, o in ipairs(bot.it.mob) do
						if o.def and f - o.f < 40 and Dist2(o.x, o.z, rec.x, rec.z) < 170 * 170 then val = val + info[o.def].cost end
					end
					if val > bestVal then bestVal, best = val, rec end
				end
			end
			local need = (slot == 1) and 260 or 520
			if best and bestVal >= need then
				spGiveOrder(com, cmd, { best.x, best.y, best.z }, {})
				bot.gunReady[slot] = f + ceil(g.reload * 30) + 20
				Log(string.format("t%.0f commander fires gun %.0f at value %.0f", bot.team, slot, bestVal))
			end
		end
	end
end

--------------------------------------------------------------------------------
-- LEARNING: one minute of experience at a time
--------------------------------------------------------------------------------
local function Learn(bot, f)
	for _, role in ipairs(ROLES) do
		local k, l = bot.killedBy[role], bot.lostBy[role]
		if k + l > 400 then
			local target = Clamp((k + 150) / (l + 150), 0.5, 2.0)
			bot.roleMul[role] = bot.roleMul[role] * 0.7 + target * 0.3
		end
	end
	Log(string.format("t%.0f learn: mul r%.2f a%.2f s%.2f h%.2f attack %.2f aggro %.0f", bot.team,
		bot.roleMul.raider, bot.roleMul.assault, bot.roleMul.art, bot.roleMul.heavy, bot.attackMul, bot.aggro))
end

--------------------------------------------------------------------------------
-- SET-UP
--------------------------------------------------------------------------------
local function IsClaude(teamID)
	local ai = Spring.GetTeamLuaAI(teamID)
	if ai and ai ~= "" and ai:lower() == "claude" then return true end      -- LuaAI=claude;
	if MO.claude_teams then
		for id in tostring(MO.claude_teams):gmatch("%d+") do
			if tonumber(id) == teamID then return true end
		end
	end
	return false
end

function gadget:Initialize()
	BuildInfo()
end

local function InitBots()
	if started then return end
	started = true
	ScanSpots()
	for _, teamID in ipairs(Spring.GetTeamList()) do
		if teamID ~= gaia and IsClaude(teamID) then
			local _, _, _, _, _, ally = Spring.GetTeamInfo(teamID, false)
			local sx, _, sz = Spring.GetTeamStartPosition(teamID)
			local fac0, ux, uz
			for _, u in ipairs(spGetTeamUnits(teamID)) do
				local fa = facOf[spGetDefID(u)]
				if fa then
					fac0 = fa
					local x, _, z = spGetPos(u)
					ux, uz = ux or x, uz or z
				end
			end
			if not sx or sx <= 0 then sx, sz = ux, uz end
			local F = fac0 and DEFS[fac0]
			local missing = {}
			for _, k in ipairs(REQUIRED) do if not (F and F[k]) then missing[#missing + 1] = k end end
			if #missing > 0 or not sx then
				Spring.Echo("[claude] team " .. teamID .. " (" .. tostring(fac0) .. ") is missing unit kinds: " .. table.concat(missing, ",") .. " - bot disabled for this team")
			else
				local bot = NewBot(teamID, ally, sx, sz)
				bot.fac, bot.F = fac0, F
				intels[ally] = intels[ally] or NewIntel(ally)
				bot.it = intels[ally]
				-- where the enemies start: first guess for the front, the scouts and the first target
				bot.enemyStarts = {}
				local bestd
				for _, t in ipairs(Spring.GetTeamList()) do
					if t ~= gaia and not Spring.AreTeamsAllied(t, teamID) then
						local ex, _, ez = Spring.GetTeamStartPosition(t)
						if ex and ex > 0 then
							bot.enemyStarts[#bot.enemyStarts + 1] = { x = ex, z = ez }
							local d = Dist2(ex, ez, sx, sz)
							if not bestd or d < bestd then bestd, bot.ex, bot.ez = d, ex, ez end
						end
					end
				end
				local tx, tz = bot.ex or mapX / 2, bot.ez or mapZ / 2
				local dx, dz = tx - sx, tz - sz
				local len = max(1, sqrt(dx * dx + dz * dz))
				bot.fx, bot.fz = sx + dx / len * 350, sz + dz / len * 350
				bot.rush = bestd ~= nil and sqrt(bestd) < 2600 and G.aggression >= 1
				bots[teamID] = bot
				Spring.Echo(string.format("[claude] controlling team %.0f (%s, skill %.0f, %s%s)", teamID, tostring(fac0), bot.skill,
					G.fair ~= 0 and "fair vision" or "full vision", bot.rush and ", early pressure" or ""))
			end
		end
	end
end

function gadget:GameStart() InitBots() end

--------------------------------------------------------------------------------
-- CALL-INS
--------------------------------------------------------------------------------
function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	local bot = bots[unitTeam]
	if not bot then return end
	local i = info[unitDefID]
	if not i then return end
	if not i.mobile then
		local x, _, z = spGetPos(unitID)
		if x then
			for k, p in ipairs(bot.pend) do
				if p.def == unitDefID and Dist2(p.x, p.z, x, z) < 80 * 80 then table.remove(bot.pend, k) break end
			end
		end
	else
		for k, p in ipairs(bot.pend) do
			if p.def == nil and p.kind == i.kind then table.remove(bot.pend, k) break end
		end
	end
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
	for _, it in pairs(intels) do it.known[unitID] = nil end
	local victim = bots[unitTeam]
	if victim then
		victim.raidSet[unitID] = nil; victim.rtr[unitID] = nil; victim.flee[unitID] = nil
	end
	local i = info[unitDefID]
	if not i or i.cost <= 0 then return end
	if Spring.GetUnitIsBeingBuilt(unitID) then return end        -- an unfinished building is not a real loss
	if victim then
		victim.st.lost = victim.st.lost + i.cost
		if i.base and victim.lostBy[i.base] then victim.lostBy[i.base] = victim.lostBy[i.base] + i.cost end
	end
	if attackerTeam and attackerTeam ~= unitTeam then
		local killer = bots[attackerTeam]
		if killer and not Spring.AreTeamsAllied(attackerTeam, unitTeam) then
			killer.st.killed = killer.st.killed + i.cost
			local ai = attackerDefID and info[attackerDefID]
			if ai and ai.base and killer.killedBy[ai.base] then killer.killedBy[ai.base] = killer.killedBy[ai.base] + i.cost end
		end
	end
end

function gadget:UnitDamaged(unitID, unitDefID, unitTeam, damage, paralyzer, weaponDefID, projectileID, attackerID, attackerDefID, attackerTeam)
	local bot = bots[unitTeam]
	if not bot or not attackerTeam or attackerTeam == unitTeam then return end
	if Spring.AreTeamsAllied(attackerTeam, unitTeam) then return end
	local f = Spring.GetGameFrame()
	bot.hotAt = bot.hotAt or {}
	bot.hotAt[unitID] = f
	local i = info[unitDefID]
	if i and not i.mobile and (not bot.alert or f - bot.alert.f > 90) then
		local x, _, z = spGetPos(unitID)
		if x then
			bot.lastAlertPos = { x = x, z = z, f = f }
			bot.alert = { x = x, z = z, f = f, str = 1, crit = (i.kind == "com" or FACKIND[i.kind or ""] or Dist2(x, z, bot.cx, bot.cz) < 700 * 700) and true or false }
		end
	end
end

--------------------------------------------------------------------------------
-- MAIN LOOP: every subsystem has its own slot in the second, so no frame does everything
--------------------------------------------------------------------------------
local function EcoTick(bot, f)
	RefreshRes(bot)
	if (f + bot.off) % 60 == 7 then RefreshSpots(bot, f) end
	BuilderThink(bot, f)
	for _, fac in ipairs(bot.cen.facs) do FactoryThink(bot, fac, f) end
	if f - bot.lastLearn >= 1800 then bot.lastLearn = f; Learn(bot, f) end
end

function gadget:GameFrame(f)
	if not started then InitBots() end
	for _, bot in pairs(bots) do
		local fo = f + bot.off
		if fo % 15 == 0 then Safe("intel", ScanIntel, bot, f) end
		if fo % 30 == 5 then Safe("census", Census, bot, f) end
		if fo % 30 == 7 then Safe("economy", EcoTick, bot, f) end
		if fo % 30 == 13 then Safe("commander", CommanderTick, bot, f) end
		if fo % 30 == 19 then Safe("army", ArmyTick, bot, f) end
		if fo % 30 == 24 then Safe("scouts", ScoutTick, bot, f) end
		if bot.skill >= 2 and G.micro ~= 0 and fo % 10 == 3 then Safe("micro", MicroTick, bot, f) end
	end
end

function gadget:GameOver(winners)
	local win = {}
	for _, a in ipairs(winners or {}) do win[a] = true end
	for teamID, bot in pairs(bots) do
		local st = bot.st
		Spring.Echo(string.format("[claude] team %.0f %s: killed %.0f lost %.0f waves %.0f (good %.0f bad %.0f) mex peak %.0f t2 %.0f t3 %.0f attackMul %.2f",
			teamID, win[bot.ally] and "WON" or "did not win", st.killed, st.lost, st.waves, st.good, st.bad, st.mexPeak, st.t2, st.t3, bot.attackMul))
	end
end
