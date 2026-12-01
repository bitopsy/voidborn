--[[
  Overmind - an advanced adaptive Lua skirmish AI for Voidborn.

  Overmind replaces the "build N, wave M" loop of VoidBot / Darwin with a
  layered director design. Every 30 frames each layer re-evaluates the match
  and acts on what it sees:

    INTEL      keeps a decayed threat grid plus a last-seen cache of every
               enemy structure and unit, and a live census of enemy roles
               (raider / assault / artillery / heavy / support). Intel comes
               from real LOS + radar when ov_fair_intel = 1, and from full
               map knowledge otherwise (the same access the shipped bots use).
    ECONOMY    values every metal spot by its actual yield (2.0 M/s at spot
               value 5.1, x3 cap - the same curve vb_mex.lua applies), claims
               spots, rebuilds lost mexes, watches energy waste and metal
               stalls, scales storage and the expansion radius with income,
               repairs damaged structures, assists things under construction.
    PRODUCTION per-factory queue length driven by income, tier 2 AND tier 3
               factory upgrades gated by income and army value (the cost is
               read from the unitdef's upgrade_metal / upgrade_energy, not
               hardcoded), phase-based unit mix, counter-composition against
               the enemy census, and in-match weight adaptation from per-role
               kill / loss efficiency.
    ARMY       squads by role: scouts sweep, raiders harass the weakest
               expansion, the main force pushes the best-value target weighted
               by its local defence strength, artillery trails behind, support
               units guard. Focus fire on one target (stacks Tympan's
               resonance bonus). Wounded units fall home. Each wave outcome
               shifts the next attack threshold, so Overmind attacks harder
               after a good trade and more patiently after a bad one.
    COMMANDER  doubles as the first builder (like VoidBot's commander), builds
               the whole opening, fires the D-gun into groups of four or more
               enemies, cloaks home when outgunned and later trails behind the
               pushes close enough for the D-gun to reach the front.

  Activation (exactly like VoidBot / Darwin / Learner / llmAI):
    * start script:  LuaAI=Overmind;    (needs an "Overmind" entry in LuaAI.lua), or
    * mod option:    ov_teams = 1,3     (comma separated team IDs, no LuaAI entry needed)

  Mod options:
    bot_skill = 1..3        easy / normal / hard (same option the other bots read)
    ov_teams  = "1,3"       control these team IDs (alternative activation)
    ov_debug  = 1           verbose log
    ov_fair_intel = 1       intel from LOS/radar only (Spring.GetVisibleEnemyUnits)
    ov_attack_value = n     override for the first-wave army value
    ov_t2_frame     = n     override for the earliest tier 2 upgrade frame

  Install: drop this file into LuaRules/Gadgets/ next to ai_voidbot.lua.
--]]

function gadget:GetInfo()
	return { name = "glm", desc = "Advanced adaptive Lua skirmish AI for Voidborn",
		author = "Z.ai", date = "2026", license = "GPL", layer = 3, enabled = true }
end
if not gadgetHandler:IsSyncedCode() then return false end

--------------------------------------------------------------------------------
-- 0. options, aliases, helpers
--------------------------------------------------------------------------------

local FPS = 30
local MO = Spring.GetModOptions() or {}
local DEBUG = (MO.vb_debug == "1") or (MO.ov_debug == "1")
local FAIR = (MO.ov_fair_intel == "1")
local SKILL = tonumber(MO.bot_skill) or 2
if SKILL < 1 then SKILL = 1 elseif SKILL > 3 then SKILL = 3 end

local CMD_UPGRADE = 34920                    -- factory T1->T2 and T2->T3 (vb_factory_upgrade.lua)
local CMD_CLOAK   = 35002                    -- cloak toggle (vb_cloak.lua)
local CMD_DGUN    = CMD.MANUALFIRE or 20     -- commander D-gun (manual fire)

-- skill profile: 1 easy .. 3 hard. Everything else derives from this table.
local PROFILE = {
	[1] = { attack_value = 3400, attack_interval = 1500, t2_frame = 15600, t3_frame = 30000,
		expand = 700, expand_grow = 0.30, mex_base = 3, mex_grow = 0.0006, con_cap = 4,
		raid_size = 2, raid_interval = 1500, retreat_hp = 0.15, adapt = 0.5, def_mul = 0.6,
		scout_rate = 0.6, aggro = 0.8 },
	[2] = { attack_value = 2600, attack_interval = 1200, t2_frame = 12000, t3_frame = 24000,
		expand = 850, expand_grow = 0.42, mex_base = 4, mex_grow = 0.0007, con_cap = 6,
		raid_size = 3, raid_interval = 1200, retreat_hp = 0.25, adapt = 0.8, def_mul = 1.0,
		scout_rate = 0.5, aggro = 1.0 },
	[3] = { attack_value = 2100, attack_interval = 900, t2_frame = 8400, t3_frame = 18000,
		expand = 1000, expand_grow = 0.55, mex_base = 5, mex_grow = 0.0009, con_cap = 8,
		raid_size = 4, raid_interval = 900, retreat_hp = 0.33, adapt = 1.0, def_mul = 1.3,
		scout_rate = 0.4, aggro = 1.25 },
}
local function MakeProfile()
	local pr = {}
	for k, v in pairs(PROFILE[SKILL]) do pr[k] = v end
	if MO.ov_attack_value then pr.attack_value = tonumber(MO.ov_attack_value) or pr.attack_value end
	if MO.ov_t2_frame then pr.t2_frame = tonumber(MO.ov_t2_frame) or pr.t2_frame end
	return pr
end
local PR = MakeProfile()

local floor, ceil, random, sqrt, cos, sin, pi, min, max, abs =
	math.floor, math.ceil, math.random, math.sqrt, math.cos, math.sin, math.pi, math.min, math.max, math.abs

local mapX, mapZ = Game.mapSizeX, Game.mapSizeZ
local spGiveOrder, spTest, spGetTeamUnits =
	Spring.GiveOrderToUnit, Spring.TestBuildOrder, Spring.GetTeamUnits
local spGetUnitPos, spGetUnitDefID, spGetGameFrame =
	Spring.GetUnitPosition, Spring.GetUnitDefID, Spring.GetGameFrame
local spValidUnitID = Spring.ValidUnitID
local spVisibleEnemies = (FAIR and Spring.GetVisibleEnemyUnits) or nil

local ARMOR = (Game.armorTypes and Game.armorTypes.default) or 0
local THREAT_CELL = 320                              -- threat grid cell size (elmos)
local GRID_W = max(1, ceil(mapX / THREAT_CELL))
local GRID_H = max(1, ceil(mapZ / THREAT_CELL))

local function Dist2(ax, az, bx, bz) return (ax - bx) ^ 2 + (az - bz) ^ 2 end
local function Clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi else return v end end
local function Lerp(a, b, t) return a + (b - a) * t end
local function Rand(a, b) return a + random() * (b - a) end
local function Alive(u)
	if not u then return false end
	if spValidUnitID and not spValidUnitID(u) then return false end
	return spGetUnitPos(u) ~= nil
end

local function CmdCount(u)
	local c
	if Spring.GetUnitCommandCount then c = Spring.GetUnitCommandCount(u) else c = Spring.GetUnitCommands(u, 0) end
	if type(c) == "table" then c = #c end
	return c or 0
end
local function Idle(u) return CmdCount(u) == 0 end

-- true when a unit (or building) is finished; nil-safe replacement for select(5, GetUnitHealth(u))
local function Done(u)
	local hp, _, _, _, prog = Spring.GetUnitHealth(u)
	if not hp then return false end
	return (prog or 0) >= 1
end

local function Debug(bot, msg)
	if DEBUG then Spring.Echo("[ GLM Overmind] t" .. bot.team .. " " .. msg) end
end

-- tiny JSON writer (numbers, booleans, strings, nested tables) for the stats line
local function JNum(v)
	if v ~= v or v == math.huge or v == -math.huge then return "0" end
	return string.format("%.6g", v)
end
local function ToJSON(v)
	local t = type(v)
	if t == "number" then return JNum(v)
	elseif t == "boolean" then return v and "true" or "false"
	elseif t == "string" then return '"' .. v:gsub('[%c"\\]', " ") .. '"'
	elseif t == "table" then
		local keys = {}
		for k in pairs(v) do keys[#keys + 1] = tostring(k) end
		table.sort(keys)
		local parts = {}
		for _, k in ipairs(keys) do
			local val = v[k]
			if type(val) ~= "function" and type(val) ~= "userdata" then
				parts[#parts + 1] = '"' .. k .. '":' .. ToJSON(val)
			end
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return "null"
end

--------------------------------------------------------------------------------
-- 1. unit definitions: faction -> kind -> defID, plus combat statistics
--------------------------------------------------------------------------------

local defs = {}          -- faction -> { kind -> defID }
local kindOf, facOf = {}, {}   -- defID -> kind, defID -> faction
local tierOf, roleOf = {}, {}  -- defID -> tier ("", "2", "3"), defID -> base role
local D = {}             -- defID -> stats { metal, energy, build, dps, range, speed, hp, strength, value, kind, tier, role }

local isArmyRole    = { raider = true, assault = true, art = true, heavy = true }
local isSupportRole = { support = true }
local isScoutRole   = { scout = true }

-- what each enemy role is vulnerable to: drives counter-composition
local COUNTERS = { raider = "assault", assault = "art", art = "raider", heavy = "art", support = "raider" }

-- base-phase production weights (before adaptation and counters)
local BASE_WEIGHTS = {
	{ raider = 1.0, assault = 1.0, art = 0.55, heavy = 0.30, support = 0.25 },   -- opening
	{ raider = 0.8, assault = 1.1, art = 0.70, heavy = 0.45, support = 0.30 },   -- mid game
	{ raider = 0.7, assault = 1.0, art = 0.85, heavy = 0.75, support = 0.35 },   -- late game
}

local function ParseKind(kind)
	local tier = kind:match("([23])$")
	if tier == "2" or tier == "3" then return kind:sub(1, #kind - 1), tier end
	return kind, ""
end

local function DefStats(ud)
	local dps, range = 0, 0
	for _, w in ipairs(ud.weapons or {}) do
		local wd = w.weaponDef and WeaponDefs[w.weaponDef]
		if wd then
			local dmg = (wd.damages and (wd.damages[ARMOR] or wd.damages[0] or wd.damages[1])) or 0
			dps = dps + dmg * (wd.salvoSize or 1) * (wd.projectiles or 1) / max(1, wd.reloadTime or 30) * FPS
			range = max(range, wd.range or 0)
		end
	end
	local hp = ud.health or 100
	return {
		metal = ud.metalCost or 0, energy = ud.energyCost or 0, build = ud.buildTime or 1,
		dps = dps, range = range, speed = ud.speed or 0, hp = hp,
		strength = (dps + range * 0.015) * sqrt(hp / 100),
		value = max(1, ud.metalCost or 0),
	}
end

function gadget:Initialize()
	for id, ud in pairs(UnitDefs) do
		local cp = ud.customParams
		if cp and cp.faction and cp.kind then
			local kind, tier = ParseKind(cp.kind)
			defs[cp.faction] = defs[cp.faction] or {}
			defs[cp.faction][cp.kind] = id
			kindOf[id], facOf[id], tierOf[id], roleOf[id] = cp.kind, cp.faction, tier, kind
			local st = DefStats(ud)
			st.kind, st.tier, st.role, st.fac = cp.kind, tier, kind, cp.faction
			D[id] = st
		end
	end
end

--------------------------------------------------------------------------------
-- 2. bots
--------------------------------------------------------------------------------

local bots = {}
local gaiaTeam

local CORE_KINDS = { "fac", "mex", "solar", "con", "raider", "assault" }

local function IsOvermindTeam(teamID)
	local ai = Spring.GetTeamLuaAI(teamID)
	if ai and ai ~= "" and ai:find("glm") then return true end
	if MO.ov_teams then
		for id in tostring(MO.ov_teams):gmatch("%d+") do
			if tonumber(id) == teamID then return true end
		end
	end
	return false
end

local function NewBot(teamID, allyTeam, sx, sz)
	return {
		team = teamID, ally = allyTeam, bx = sx, bz = sz,
		fac = nil, heartID = nil,
		builds = {},             -- ring of {kind = k, frame = f}: everything queued by builders or factories
		facIDs = {},             -- factory unitIDs
		sites = {},              -- builderID -> unitID it is building (for assist)
		wave = { n = 0, last = 0, eval = 0, thr = PR.attack_value, start = 0, kill = 0, loss = 0, kRole = {}, lRole = {} },
		weights = { raider = 1.0, assault = 1.0, art = 1.0, heavy = 1.0, support = 1.0 },
		intel = { units = {}, hearts = {}, facs = {}, mex = {}, grid = {}, census = {} },
		stall = { wasteE = 0, wasteM = 0, mStall = 0, eStall = 0 },
		retreat = {},            -- unitID -> frame until which the unit stays home
		focus = nil, focusF = 0,
		raidT = 0, scoutT = 0,
		com = { dgun = 0, cloak = 0 },
		upgradeTried = {},
		stats = { built = 0, kills = 0, losses = 0, orders = 0, waves = 0, waveKill = 0, waveLoss = 0 },
	}
end

-- forward declarations for the cross-part layers (defined below)
local ScanSpots, IntelThink, ProductionThink, ArmyThink, CommanderThink
local OnUnitFinished, OnUnitCreated, OnUnitDestroyed

function gadget:GameStart()
	gaiaTeam = Spring.GetGaiaTeamID()
	ScanSpots()
	for _, teamID in ipairs(Spring.GetTeamList()) do
		if IsOvermindTeam(teamID) then
			local _, _, _, _, _, allyTeam = Spring.GetTeamInfo(teamID, false)
			local sx, _, sz = Spring.GetTeamStartPosition(teamID)
			-- faction comes from the start unit (the commander), like the other bots do
			local fac0 = nil
			for _, u in ipairs(Spring.GetTeamUnits(teamID)) do fac0 = facOf[Spring.GetUnitDefID(u)] or fac0 end
			if not fac0 or not defs[fac0] then
				Spring.Echo("[GLM Overmind] team " .. teamID .. " has no usable faction (no unit with customParams.faction); disabled")
			else
				local missing = {}
				for _, k in ipairs(CORE_KINDS) do
					if not defs[fac0][k] then missing[#missing + 1] = k end
				end
				if #missing > 0 then
					Spring.Echo("[GLM Overmind] team " .. teamID .. " (" .. tostring(fac0) .. ") is missing core kinds: "
						.. table.concat(missing, ",") .. " - check units/*.lua for parse errors in infolog; bot disabled for this team")
				else
					local bot = NewBot(teamID, allyTeam, sx or mapX / 2, sz or mapZ / 2)
					bot.fac = fac0
					bots[teamID] = bot
					Spring.Echo(string.format("[GLM Overmind] controlling team %d (faction %s, skill %d)", teamID, tostring(fac0), SKILL))
				end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- 3. metal spots: value by actual yield, claims, rebuilds
--------------------------------------------------------------------------------

local spots = {}          -- { x, z, v, claimed, claimFrame, occupied, mexID, rebuild }
local spotOfMex = {}      -- mexID -> spot index

-- yield follows vb_mex.lua: BASE 2.0 M/s at the standard spot value 5.1, x3 cap
local function SpotValue(cx, cz)
	local best = 0
	for dx = -1, 1 do
		for dz = -1, 1 do
			local v = Spring.GetMetalAmount(cx + dx, cz + dz) or 0
			if v > best then best = v end
		end
	end
	return 2.0 * min(best / 5.1, 3.0)
end

function ScanSpots()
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
							if nx >= 0 and nz >= 0 and nx < cw and nz < ch and not seen[k2]
								and Spring.GetMetalAmount(nx, nz) > 0 then
								seen[k2] = true
								stack[#stack + 1] = { nx, nz }
							end
						end
					end
				end
				spots[#spots + 1] = {
					x = (sx / n) * 16 + 8, z = (sz / n) * 16 + 8,
					v = SpotValue(sx, sz), claimed = false, claimFrame = 0,
					occupied = false, mexID = nil, rebuild = 0,
				}
			end
		end
	end
	Spring.Echo("[GLM Overmind] found " .. #spots .. " metal spots")
end

--------------------------------------------------------------------------------
-- 4. shared counters
--------------------------------------------------------------------------------

local function Count(bot, kind)
	local F = defs[bot.fac]
	local d = F and F[kind]
	return (d and Spring.GetTeamUnitDefCount(bot.team, d)) or 0
end

local function Queued(bot, kind)
	local n, f = 0, spGetGameFrame()
	for _, b in pairs(bot.builds) do
		if b.kind == kind and b.frame > f - 900 then n = n + 1 end
	end
	return n
end

local function Total(bot, kind) return Count(bot, kind) + Queued(bot, kind) end
local function FacTotal(bot) return Total(bot, "fac") + Total(bot, "fac2") + Total(bot, "fac3") end

local function Order(bot, builder, kind, x, y, z)
	local def = defs[bot.fac][kind]
	if not def then return false end
	spGiveOrder(builder, -def, { x, y, z, 0 }, {})
	bot.builds[#bot.builds + 1] = { kind = kind, frame = spGetGameFrame() }
	if #bot.builds > 60 then table.remove(bot.builds, 1) end
	bot.stats.orders = bot.stats.orders + 1
	Debug(bot, "build " .. kind .. " at " .. floor(x) .. "," .. floor(z))
	return true
end

--------------------------------------------------------------------------------
-- 5. placement
--------------------------------------------------------------------------------

-- a random buildable spot on a ring around (ox, oz)
local function FindSpot(def, ox, oz, rmin, rmax, tries)
	for _ = 1, tries or 40 do
		local a, r = random() * 2 * pi, rmin + random() * (rmax - rmin)
		local x, z = ox + cos(a) * r, oz + sin(a) * r
		if x > 80 and z > 80 and x < mapX - 80 and z < mapZ - 80 then
			local y = Spring.GetGroundHeight(x, z)
			local _, ny = Spring.GetGroundNormal(x, z)
			if y > 5 and ny and ny > 0.93 and spTest(def, x, y, z, 0) >= 2 then return x, y, z end
		end
	end
end

-- the best unclaimed metal spot inside maxR of the bot base, weighted by
-- yield / (distance to base) and by how contested the area is
local function FreeSpot(bot, builder, maxR, f)
	local mexDef = defs[bot.fac].mex
	local bestd, best = 1e12, nil
	local ux, _, uz = spGetUnitPos(builder)
	if not ux then return nil end
	for i, s in ipairs(spots) do
		local d0 = Dist2(s.x, s.z, bot.bx, bot.bz)
		if d0 < maxR * maxR then
			local fresh = (not s.occupied)
				and ((not s.claimed) or f - (s.claimFrame or 0) > 1500 or (s.rebuild or 0) > (s.claimFrame or 0))
			if fresh then
				local y = Spring.GetGroundHeight(s.x, s.z)
				if y > 5 and spTest(mexDef, s.x, y, s.z, 0) >= 2 then
					-- score: prefer high yield, near builder, near base; avoid threats
					local threat = 0
					for k, cell in pairs(bot.intel.grid) do
						local cxx = (k % GRID_W) * THREAT_CELL
						local czz = floor(k / GRID_W) * THREAT_CELL
						if Dist2(cxx, czz, s.x, s.z) < 480 ^ 2 then threat = threat + cell.v end
					end
					local d = Dist2(s.x, s.z, ux, uz) + d0 * 0.3 - s.v * 20000 + threat * 500
					if d < bestd then bestd, best = d, s end
				end
			end
		end
	end
	if best then best.claimed, best.claimFrame, best.rebuild = true, f, 0 end
	return best
end

-- our mex furthest from the base: the frontier, where defences belong
local function FrontierSpot(bot)
	local fur, dmax = nil, 0
	for i, s in ipairs(spots) do
		if s.occupied and s.mexID and Alive(s.mexID) then
			local d = Dist2(s.x, s.z, bot.bx, bot.bz)
			if d > dmax then dmax, fur = d, s end
		end
	end
	return fur, sqrt(dmax)
end

--------------------------------------------------------------------------------
-- 6. economy: builders, structures, repairs, assists
--------------------------------------------------------------------------------

local function ResourceSnapshot(teamID)
	local m, ms, mpull, mi = Spring.GetTeamResources(teamID, "metal")
	local e, es, epull, ei = Spring.GetTeamResources(teamID, "energy")
	return { m = m or 0, ms = ms or 1, e = e or 0, es = es or 1, mi = mi or 0, ei = ei or 0 }
end

-- decide the next build task for an idle builder, in priority order.
-- isCom: the commander builds too, but never ends up on permanent guard duty.
function BuilderThink(bot, u, f, res, isCom)
	local F = defs[bot.fac]
	local mexN, solarN = Total(bot, "mex"), Total(bot, "solar")
	local expand = PR.expand + f * PR.expand_grow

	-- 1. first factory before anything else
	if FacTotal(bot) == 0 then
		local x, y, z = FindSpot(F.fac, bot.bx + 220, bot.bz, 40, 260)
		if x then Order(bot, u, "fac", x, y, z) end
		return
	end

	-- 2. mexes: keep expanding; also rebuild lost ones and react to metal stalls
	local wantMex = PR.mex_base + floor(f * PR.mex_grow) + bot.stall.mStall
	if mexN < wantMex or (res.mi < 6 and res.m < 60) or (mexN < solarN * 0.6 + 2) then
		local s = FreeSpot(bot, u, expand, f)
		if s then Order(bot, u, "mex", s.x, Spring.GetGroundHeight(s.x, s.z), s.z) end
		return
	end

	-- 3. energy: match solar count to mex count, plus waste-driven overflow
	local wantSolar = 3 + mexN * 2 + bot.stall.eStall
	if solarN < min(wantSolar, 18) or (bot.stall.wasteE > 400 and solarN < 20) then
		local x, y, z = FindSpot(F.solar, bot.bx, bot.bz, 60, 420)
		if x then Order(bot, u, "solar", x, y, z) end
		return
	end

	-- 4. radar (eyes feed the intel layer), storage (stop overflow), heart
	if F.radar and Total(bot, "radar") < 1 and mexN >= 3 then
		local x, y, z = FindSpot(F.radar, bot.bx + 300, bot.bz, 40, 300)
		if x then Order(bot, u, "radar", x, y, z) end
		return
	end
	if F.store and Total(bot, "store") < 2 and bot.stall.wasteM > 300 and res.mi > 10 then
		local x, y, z = FindSpot(F.store, bot.bx, bot.bz, 60, 350)
		if x then Order(bot, u, "store", x, y, z) end
		return
	end
	if F.heart and Total(bot, "heart") < (f > 18000 and 3 or 1) and res.m > 500 and f > 7000 then
		local x, y, z = FindSpot(F.heart, bot.bx - 80, bot.bz, 60, 380)
		if x then Order(bot, u, "heart", x, y, z) end
		return
	end

	-- 5. defences: def1 at the frontier (where the enemy will come), def2 at the base, late game
	if F.def1 and Count(bot, "def1") < (2 + mexN * 0.5) * PR.def_mul and res.m > 150 and f > 3600 then
		local fr = FrontierSpot(bot)
		local ox, oz = (fr and fr.x or bot.bx), (fr and fr.z or bot.bz)
		local x, y, z = FindSpot(F.def1, ox, oz, 60, 220)
		if x then Order(bot, u, "def1", x, y, z) end
		return
	end
	if F.def2 and Total(bot, "def2") < min(4, floor(f / 7200) * PR.def_mul) and res.m > 700 then
		local x, y, z = FindSpot(F.def2, bot.bx + 300, bot.bz, 60, 420)
		if x then Order(bot, u, "def2", x, y, z) end
		return
	end

	-- 6. second factory once the mexes can feed it
	if FacTotal(bot) < 2 and mexN >= 6 and res.m > 600 then
		local x, y, z = FindSpot(F.fac, bot.bx + 260, bot.bz + (random() < 0.5 and -1 or 1) * 200, 40, 300)
		if x then Order(bot, u, "fac", x, y, z) end
		return
	end

	-- 7. repair the most damaged structure
	local worst, worstFrac = nil, 0.85
	for _, o in ipairs(spGetTeamUnits(bot.team)) do
		local defID = spGetUnitDefID(o)
		local k = kindOf[defID]
		if k and not (isArmyRole[roleOf[defID] or k] or isSupportRole[roleOf[defID] or k] or isScoutRole[roleOf[defID] or k])
			and k ~= "com" then
			local hp, mhp = Spring.GetUnitHealth(o)
			if hp and mhp and mhp > 0 and hp < mhp and hp / mhp < worstFrac then
				worstFrac, worst = hp / mhp, o
			end
		end
	end
	if worst then
		spGiveOrder(u, CMD.REPAIR, { worst }, {})
		return
	end

	-- 8. assist another builder that has work, else guard the factory
	for builderID, siteID in pairs(bot.sites) do
		if builderID ~= u and Alive(siteID) and not Done(siteID) then
			spGiveOrder(u, CMD.GUARD, { builderID }, {})
			return
		end
	end
	if not isCom then
		for _, o in ipairs(bot.facIDs) do
			if Alive(o) then spGiveOrder(u, CMD.GUARD, { o }, {}) return end
		end
	end
end

--------------------------------------------------------------------------------
-- 7. factories: queue management, unit mix, tier upgrades
--------------------------------------------------------------------------------

-- cost gates for the tier upgrade, read from the unitdef (upgrade_metal / upgrade_energy)
local function UpgradeInfo(defID)
	local cp = UnitDefs[defID] and UnitDefs[defID].customParams
	if not cp or not cp.upgrade_to then return nil end
	return {
		metal = tonumber(cp.upgrade_metal) or 1000,
		energy = tonumber(cp.upgrade_energy) or 1000,
		seconds = tonumber(cp.upgrade_seconds) or 45,
	}
end

local function MaybeUpgrade(bot, fac, f, res)
	local defID = spGetUnitDefID(fac)
	local tier = tierOf[defID]
	local F = defs[bot.fac]
	if (tier == "" and not F.fac2) or (tier == "2" and not F.fac3) then return false end
	if tier == "3" then return false end
	if GG.VB_FactoryBusy and GG.VB_FactoryBusy(fac) then return true end      -- already upgrading
	local key = tier == "" and "t2" or "t3"
	if bot.upgradeTried[key] and f - bot.upgradeTried[key] < 900 then return false end
	if key == "t2" then
		if f < PR.t2_frame or Total(bot, "mex") < 5 or Count(bot, "con") < 2 then return false end
	else
		if f < PR.t3_frame or Total(bot, "mex") < 9 or Count(bot, "con") < 4 then return false end
	end
	-- only upgrade when the stored resources can carry the drain without stalling production
	local info = UpgradeInfo(defID)
	if not info then return false end
	local needM, needE = min(info.metal * 0.8, res.ms * 0.8), min(info.energy * 0.8, res.es * 0.8)
	if res.m < needM or res.e < needE then return false end
	if key == "t3" and bot.wave.thr < PR.attack_value * 1.2 then return false end   -- keep pressure first
	bot.upgradeTried[key] = f
	spGiveOrder(fac, CMD_UPGRADE, {}, {})
	Spring.Echo(string.format("[GLM Overmind] team %d starts the tier %s factory upgrade (frame %d)", bot.team, key == "t2" and 2 or 3, f))
	return true
end

local function Phase(bot, f)
	if f < 7200 then return 1 elseif f < 18000 then return 2 else return 3 end
end

-- pick a unit kind from adapted weights + enemy counters + soft caps
local function PickKind(bot, f, res)
	local phase = BASE_WEIGHTS[Phase(bot, f)]
	local w = {}
	for _, role in ipairs({ "raider", "assault", "art", "heavy", "support" }) do
		w[role] = (phase[role] or 0.3) * (bot.weights[role] or 1)
	end
	-- counter-composition: whatever role the enemy leans on, lean on its counter
	for role, cnt in pairs(bot.intel.census) do
		if role ~= "total" then
			local share = cnt / max(1, bot.intel.census.total or 1)
			local counter = COUNTERS[role]
			if counter and share > 0.3 then
				w[counter] = (w[counter] or 1) * (1 + (share - 0.3) * 1.5)
			end
		end
	end
	-- soft caps
	if Total(bot, "support") >= 2 then w.support = 0 end
	if Total(bot, "heavy") >= 3 and Phase(bot, f) == 1 then w.heavy = 0 end
	-- scouts early on
	if f < 2400 and random() < PR.scout_rate then return "scout" end
	-- weighted pick
	local sum = 0
	for _, role in ipairs({ "raider", "assault", "art", "heavy", "support" }) do sum = sum + w[role] end
	if sum <= 0 then return "assault" end
	local roll = random() * sum
	for _, role in ipairs({ "raider", "assault", "art", "heavy", "support" }) do
		roll = roll - w[role]
		if roll <= 0 then
			local t3 = role .. "3"
			if Phase(bot, f) >= 3 and defs[bot.fac][t3] and random() < 0.5 then return t3 end
			local t2 = role .. "2"
			if Phase(bot, f) >= 2 and defs[bot.fac][t2] and random() < 0.6 then return t2 end
			return role
		end
	end
	return "assault"
end

function ProductionThink(bot, fac, f, res)
	if GG.VB_FactoryBusy and GG.VB_FactoryBusy(fac) then return end       -- being upgraded
	if MaybeUpgrade(bot, fac, f, res) then return end
	local q = Spring.GetFactoryCommandCount(fac) or 0
	if type(q) == "table" then q = #q end
	-- queue length scales with income: poor teams build one at a time, rich teams four
	local qTarget = Clamp(1 + floor(res.mi / 12), 1, 4)
	if q >= qTarget then return end
	local F = defs[bot.fac]
	-- constructors first: builders drive the whole economy
	local wantCons = min(2 + floor(f / 5400), PR.con_cap)
	if Count(bot, "con") + Queued(bot, "con") < wantCons and res.m > 90 then
		if F.con then
			spGiveOrder(fac, -F.con, {}, {})
			bot.builds[#bot.builds + 1] = { kind = "con", frame = f }
			if #bot.builds > 60 then table.remove(bot.builds, 1) end
		end
		return
	end
	-- otherwise a combat unit, paid only when the metal is there so the line does not stall
	local kind = PickKind(bot, f, res)
	local def = F[kind]
	if def and res.m >= (D[def].metal or 0) * 0.6 then
		spGiveOrder(fac, -def, {}, {})
		bot.builds[#bot.builds + 1] = { kind = kind, frame = f }
		if #bot.builds > 60 then table.remove(bot.builds, 1) end
	end
end

--------------------------------------------------------------------------------
-- 8. intel: threat grid, last-seen caches, enemy census
--------------------------------------------------------------------------------

local function GridKey(x, z)
	return floor(Clamp(x, 0, mapX - 1) / THREAT_CELL) + floor(Clamp(z, 0, mapZ - 1) / THREAT_CELL) * GRID_W
end

function IntelThink(bot, f)
	local I = bot.intel
	-- decay the threat grid
	for k, cell in pairs(I.grid) do
		cell.v = cell.v * 0.92
		if cell.v < 0.5 then I.grid[k] = nil end
	end
	-- census of the roles the enemy fields right now
	local census = {}
	-- enemy unit list: full knowledge (like the shipped bots) unless ov_fair_intel is on
	local list = nil
	if spVisibleEnemies then list = spVisibleEnemies(bot.team) end
	if list then
		for _, u in ipairs(list) do
			local team = Spring.GetUnitTeam(u)
			if team and (not gaiaTeam or team ~= gaiaTeam) and not Spring.AreTeamsAllied(bot.team, team) then
				local defID = spGetUnitDefID(u)
				local x, _, z = spGetUnitPos(u)
				if defID and x then
					local role = roleOf[defID] or kindOf[defID] or "other"
					census[role] = (census[role] or 0) + 1
					census.total = (census.total or 0) + 1
					local hp, mhp = Spring.GetUnitHealth(u)
					I.units[u] = { x = x, z = z, f = f, def = defID, team = team,
						hp = hp or D[defID].hp, mhp = mhp or D[defID].hp }
					if isArmyRole[role] then
						local cell = I.grid[GridKey(x, z)] or { v = 0 }
						cell.v = cell.v + D[defID].strength * ((hp or 100) / (mhp or 100))
						I.grid[GridKey(x, z)] = cell
					end
				end
			end
		end
	else
		for _, t in ipairs(Spring.GetTeamList()) do
			local _, _, dead, _, _, ally = Spring.GetTeamInfo(t, false)
			if not dead and ally ~= bot.ally and (not gaiaTeam or t ~= gaiaTeam) then
				for _, u in ipairs(spGetTeamUnits(t)) do
					local defID = spGetUnitDefID(u)
					local x, _, z = spGetUnitPos(u)
					if defID and x then
						local role = roleOf[defID] or kindOf[defID] or "other"
						census[role] = (census[role] or 0) + 1
						census.total = (census.total or 0) + 1
						local hp, mhp = Spring.GetUnitHealth(u)
						I.units[u] = { x = x, z = z, f = f, def = defID, team = t,
							hp = hp or D[defID].hp, mhp = mhp or D[defID].hp }
						if isArmyRole[role] then
							local cell = I.grid[GridKey(x, z)] or { v = 0 }
							cell.v = cell.v + D[defID].strength * ((hp or 100) / (mhp or 100))
							I.grid[GridKey(x, z)] = cell
						end
					end
				end
			end
		end
	end
	I.census = census
	-- structure caches: hearts, factories, mexes (targets), prune dead entries
	local hearts, facs, mex = {}, {}, {}
	for u, rec in pairs(I.units) do
		local role = roleOf[rec.def] or ""
		local dead = Spring.GetUnitIsDead and Spring.GetUnitIsDead(u)
		if dead or not Alive(u) then
			I.units[u] = nil
		elseif role == "heart" then hearts[#hearts + 1] = rec
		elseif role == "fac" then facs[#facs + 1] = rec
		elseif role == "mex" then mex[#mex + 1] = rec end
	end
	I.hearts, I.facs, I.mex = hearts, facs, mex
end

-- sum of enemy strength within r of (x, z), structures counted with a bonus
local function DefenseAt(bot, x, z, r)
	local r2, s = r * r, 0
	for u, rec in pairs(bot.intel.units) do
		if Dist2(rec.x, rec.z, x, z) < r2 then
			local role = roleOf[rec.def] or ""
			local frac = rec.hp / max(1, rec.mhp)
			if isArmyRole[role] then
				s = s + D[rec.def].strength * frac
			elseif role == "def1" then s = s + D[rec.def].strength * 1.4
			elseif role == "def2" then s = s + D[rec.def].strength * 2.0
			elseif isSupportRole[role] then s = s + D[rec.def].strength * 0.5 end
		end
	end
	-- static threat from the grid (recent sightings) even if the unit moved
	for k, cell in pairs(bot.intel.grid) do
		local cxx = (k % GRID_W) * THREAT_CELL + THREAT_CELL / 2
		local czz = floor(k / GRID_W) * THREAT_CELL + THREAT_CELL / 2
		if Dist2(cxx, czz, x, z) < r2 then s = s + cell.v * 0.25 end
	end
	return s
end

-- the best push target: hearts > factories > mexes, discounted by local defence and distance
local function PickAttackTarget(bot)
	local I = bot.intel
	local best, bestScore = nil, -1e12
	local function Consider(rec, base)
		local d = sqrt(Dist2(rec.x, rec.z, bot.bx, bot.bz))
		local def = DefenseAt(bot, rec.x, rec.z, 520)
		local score = base - def * PR.def_mul * 2.2 - d * 0.35
		if score > bestScore then bestScore, best = score, rec end
	end
	for _, rec in ipairs(I.hearts) do Consider(rec, 1400) end
	for _, rec in ipairs(I.facs) do Consider(rec, 950 + (tierOf[rec.def] == "2" and 200 or 0)) end
	for _, rec in ipairs(I.mex) do Consider(rec, 320) end
	if not best then
		-- nothing known: push toward the strongest recent enemy sighting
		for u, rec in pairs(I.units) do
			if isArmyRole[roleOf[rec.def] or ""] then
				if not best or Dist2(rec.x, rec.z, bot.bx, bot.bz) < Dist2(best.x, best.z, bot.bx, bot.bz) then best = rec end
			end
		end
	end
	return best
end

-- the weakest exposed mex cluster for raiding
local function PickRaidTarget(bot, x, z)
	local best, bestScore = nil, -1e12
	for _, rec in ipairs(bot.intel.mex) do
		local d = sqrt(Dist2(rec.x, rec.z, x, z))
		if d < 3000 then
			local def = DefenseAt(bot, rec.x, rec.z, 380)
			local score = 600 - def * PR.def_mul * 3 - d * 0.4
			if score > bestScore then bestScore, best = score, rec end
		end
	end
	return best
end

-- single-target focus fire pick: highest value * weakness inside r of a point
local function PickFocus(bot, x, z, r)
	local best, bestScore, r2 = nil, -1e12, r * r
	for u, rec in pairs(bot.intel.units) do
		if Dist2(rec.x, rec.z, x, z) < r2 and isArmyRole[roleOf[rec.def] or ""] then
			local role = roleOf[rec.def]
			local w = role == "heavy" and 2.0 or (role == "support" and 1.6 or 1.0)
			local score = w * D[rec.def].strength * (2 - rec.hp / max(1, rec.mhp))
			if score > bestScore then bestScore, best = score, u end
		end
	end
	return best
end

--------------------------------------------------------------------------------
-- 9. adaptation: wave outcome shifts the threshold, role efficiency shifts the mix
--------------------------------------------------------------------------------

local function WaveResult(bot, f)
	local w = bot.wave
	local ratio = w.kill / max(60, w.loss)
	-- a good trade -> attack sooner next time; a bad trade -> need a bigger army
	w.thr = Clamp(w.thr * (1 + (1 - ratio) * 0.22 * PR.adapt), 1200, 14000)
	-- per-role efficiency nudges the production weights
	for role, lossV in pairs(w.lRole) do
		local killV = w.kRole[role] or 0
		if lossV > 60 then
			local eff = Clamp(0.7 + 0.3 * killV / lossV, 0.75, 1.35)
			bot.weights[role] = Clamp((bot.weights[role] or 1) * eff, 0.45, 2.4)
			Debug(bot, "role " .. role .. " eff " .. string.format("%.2f", killV / lossV) .. " -> weight " .. string.format("%.2f", bot.weights[role]))
		end
	end
	bot.stats.waveKill = bot.stats.waveKill + w.kill
	bot.stats.waveLoss = bot.stats.waveLoss + w.loss
	w.kill, w.loss, w.kRole, w.lRole = 0, 0, {}, {}
	Debug(bot, "wave " .. w.n .. " done, ratio " .. string.format("%.2f", ratio) .. " next thr " .. floor(w.thr))
end

--------------------------------------------------------------------------------
-- 10. army: squads, scouts, raids, pushes, focus fire, retreats
--------------------------------------------------------------------------------

function ArmyThink(bot, f)
	local raiders, main, artillery, support, scouts = {}, {}, {}, {}, {}
	local mainValue = 0
	for _, u in ipairs(spGetTeamUnits(bot.team)) do
		local defID = spGetUnitDefID(u)
		local role = roleOf[defID]
		if role then
			if role == "raider" then raiders[#raiders + 1] = u
			elseif role == "assault" or role == "heavy" then main[#main + 1] = u; mainValue = mainValue + D[defID].value
			elseif role == "art" then artillery[#artillery + 1] = u
			elseif isSupportRole[role] then support[#support + 1] = u
			elseif isScoutRole[role] then scouts[#scouts + 1] = u end
		end
	end

	-- wounded units go home and stay there a while
	for _, grp in ipairs({ raiders, main, artillery, support }) do
		for _, u in ipairs(grp) do
			if f > (bot.retreat[u] or 0) then
				local hp, mhp = Spring.GetUnitHealth(u)
				if hp and mhp and mhp > 0 and hp / mhp < PR.retreat_hp then
					spGiveOrder(u, CMD.MOVE, { bot.bx + Rand(-150, 150), 0, bot.bz + Rand(-150, 150) }, {})
					bot.retreat[u] = f + 900
				end
			end
		end
	end

	-- scouts: sweep toward known enemy structures, else map quadrants
	if #scouts > 0 and f > bot.scoutT then
		bot.scoutT = f + 450
		for i, u in ipairs(scouts) do
			if Idle(u) then
				local tgt
				local n = #bot.intel.facs + #bot.intel.hearts
				if n > 0 then
					local rec = (bot.intel.facs[(i + floor(f / 450)) % n + 1]) or bot.intel.facs[1] or bot.intel.hearts[1]
					tgt = rec and { rec.x, rec.z }
				end
				if not tgt then
					local qx = (i % 2 == 0) and mapX - 300 or 300
					local qz = ((i + floor(f / 3600)) % 2 == 0) and mapZ - 300 or 300
					tgt = { qx, qz }
				end
				spGiveOrder(u, CMD.MOVE, { tgt[1], 0, tgt[2] }, {})
			end
		end
	end

	-- raiders: small groups harass the weakest expansion, pull back when outgunned
	if #raiders > 0 and f - bot.raidT > PR.raid_interval then
		bot.raidT = f
		local target = PickRaidTarget(bot, bot.bx, bot.bz)
		if target then
			-- send the raid party (grows with time), keep the rest defending home
			local raidSize = PR.raid_size + floor(f / 7200)
			local sendN = min(#raiders, max(raidSize, floor(#raiders * 0.6)))
			local grp = {}
			for i = 1, sendN do grp[#grp + 1] = raiders[i] end
			local strength = 0
			for _, u in ipairs(grp) do strength = strength + D[spGetUnitDefID(u)].strength end
			local defense = DefenseAt(bot, target.x, target.z, 380)
			if strength > defense * 0.8 then
				for _, u in ipairs(grp) do
					spGiveOrder(u, CMD.FIGHT, { target.x, 0, target.z }, {})
				end
				Debug(bot, "raid: " .. #grp .. " raiders -> mex at " .. floor(target.x) .. "," .. floor(target.z)
					.. " (strength " .. floor(strength) .. " vs " .. floor(defense) .. ")")
			end
		end
	end
	-- raiders that finished their raid and are idle: follow the main force or come home
	for _, u in ipairs(raiders) do
		if Idle(u) and f > (bot.retreat[u] or 0) then
			local ux, _, uz = spGetUnitPos(u)
			if ux and Dist2(ux, uz, bot.bx, bot.bz) > 700 ^ 2 then
				spGiveOrder(u, CMD.MOVE, { bot.bx + Rand(-200, 200), 0, bot.bz + Rand(-200, 200) }, {})
			end
		end
	end

	-- support units guard the biggest main unit, or the factory
	if #support > 0 then
		local guard = main[1]
		if not guard then
			for _, o in ipairs(bot.facIDs) do if Alive(o) then guard = o break end end
		end
		if guard then
			for _, u in ipairs(support) do
				if Idle(u) then spGiveOrder(u, CMD.GUARD, { guard }, {}) end
			end
		end
	end

	-- the main force: launch a wave when it is strong enough for the adaptive threshold
	local w = bot.wave
	-- evaluate outcomes on a fixed timer so continuous pushing still adapts
	if f - w.eval > 1800 and (w.kill + w.loss > 0) then
		w.eval = f
		WaveResult(bot, f)
	end
	local interval = f - w.last > PR.attack_interval
	if #main > 0 and interval and mainValue >= w.thr then
		local target = PickAttackTarget(bot)
		if target then
			w.n = w.n + 1; w.last = f; w.start = f; w.kill, w.loss = 0, 0
			bot.stats.waves = bot.stats.waves + 1
			-- artillery trails behind: it holds the range advantage
			for _, u in ipairs(main) do spGiveOrder(u, CMD.FIGHT, { target.x, 0, target.z }, {}) end
			for _, u in ipairs(artillery) do
				local ux, _, uz = spGetUnitPos(u)
				if ux then
					spGiveOrder(u, CMD.FIGHT, { Lerp(ux, target.x, 0.6), 0, Lerp(uz, target.z, 0.6) }, {})
				else
					spGiveOrder(u, CMD.FIGHT, { target.x, 0, target.z }, {})
				end
			end
			Spring.Echo(string.format("[ GLM Overmind] team %d wave %d: %d units push (value %d, threshold %d)",
				bot.team, w.n, #main + #artillery, mainValue, floor(w.thr)))
		end
	elseif #main > 0 and f - w.last > 300 and bot.wave.n > 0 then
		-- between waves: regroup idle main units toward the frontier
		local target = PickAttackTarget(bot)
		local rx, rz = bot.bx, bot.bz
		if target then rx, rz = Lerp(bot.bx, target.x, 0.4), Lerp(bot.bz, target.z, 0.4) end
		for _, u in ipairs(main) do
			if Idle(u) and f > (bot.retreat[u] or 0) then
				local ux, _, uz = spGetUnitPos(u)
				if ux and Dist2(ux, uz, rx, rz) > 600 ^ 2 then
					spGiveOrder(u, CMD.MOVE, { rx + Rand(-200, 200), 0, rz + Rand(-200, 200) }, {})
				end
			end
		end
	end

	-- focus fire: every 150 frames, units near the front all attack one target
	if f - bot.focusF > 150 then
		bot.focusF = f
		local centroid = nil
		if #main > 0 then
			local sx, sz, n = 0, 0, 0
			for _, u in ipairs(main) do
				local ux, _, uz = spGetUnitPos(u)
				if ux then sx, sz, n = sx + ux, sz + uz, n + 1 end
			end
			if n > 2 then centroid = { sx / n, sz / n } end
		end
		if centroid or bot.wave.n > 0 then
			local x, z = centroid and centroid[1] or bot.bx, centroid and centroid[2] or bot.bz
			local focus = PickFocus(bot, x, z, 900)
			if focus and focus ~= bot.focus then
				bot.focus = focus
				Debug(bot, "focus fire -> " .. focus)
			end
		end
	end
	if bot.focus and Alive(bot.focus) and bot.wave.n > 0 then
		for _, u in ipairs(main) do
			if Idle(u) then spGiveOrder(u, CMD.ATTACK, { bot.focus }, {}) end
		end
	else
		bot.focus = nil
	end
end

--------------------------------------------------------------------------------
-- 11. commander: guard, D-gun, cloak
--------------------------------------------------------------------------------

function CommanderThink(bot, u, f, res)
	-- returns true when the commander acted, so the dispatcher skips BuilderThink
	local hp, mhp = Spring.GetUnitHealth(u)
	if not hp or not mhp or mhp <= 0 then return false end
	-- later: trail behind the pushes, close enough for the D-gun to reach the front;
	-- only once real constructors keep the economy going
	if f >= 7200 and bot.wave.n > 0 and Idle(u) and Count(bot, "con") >= 2 then
		local target = PickAttackTarget(bot)
		if target then
			local rx, rz = Lerp(bot.bx, target.x, 0.35), Lerp(bot.bz, target.z, 0.35)
			local ux, _, uz = spGetUnitPos(u)
			if ux and Dist2(ux, uz, rx, rz) > 500 ^ 2 then
				spGiveOrder(u, CMD.MOVE, { rx, 0, rz }, {})
				return true
			end
		end
	end
	-- D-gun into dense enemy groups: stun wave + 20%/s destabilisation damage
	if f - bot.com.dgun > 240 and hp / mhp > 0.4 and res.e > 500 then
		local ux, _, uz = spGetUnitPos(u)
		if ux then
			local sx, sz, n = 0, 0, 0
			for _, rec in pairs(bot.intel.units) do
				if rec and Dist2(rec.x, rec.z, ux, uz) < 240 ^ 2 then sx, sz, n = sx + rec.x, sz + rec.z, n + 1 end
			end
			if n >= 4 then
				pcall(spGiveOrder, u, CMD_DGUN, { sx / n, Spring.GetGroundHeight(sx / n, sz / n) or 0, sz / n }, {})
				bot.com.dgun = f
				Debug(bot, "D-gun into " .. n .. " enemies")
				return true
			end
		end
	end
	-- cloak when outgunned and the reserve can carry the 250 E/s drain
	if f - bot.com.cloak > 600 then
		local ux, _, uz = spGetUnitPos(u)
		if ux and hp / mhp < 0.55 and res.e > 1500 then
			local threat = DefenseAt(bot, ux, uz, 400)
			if threat > D[spGetUnitDefID(u)].strength * 1.2 then
				pcall(spGiveOrder, u, CMD_CLOAK, {}, {})
				bot.com.cloak = f
				spGiveOrder(u, CMD.MOVE, { bot.bx, 0, bot.bz }, {})
				Debug(bot, "commander cloaks home (threat " .. floor(threat) .. ")")
				return true
			end
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- 12. bookkeeping callins: mex spots, sites, kill/loss accounting
--------------------------------------------------------------------------------

function OnUnitFinished(unitID, unitDefID, unitTeam)
	local bot = bots[unitTeam]
	if not bot then return end
	local k = kindOf[unitDefID]
	if k == "mex" then
		local x, _, z = spGetUnitPos(unitID)
		if x then
			local bestI, bestd = nil, 1e12
			for i, s in ipairs(spots) do
				local d = Dist2(s.x, s.z, x, z)
				if d < bestd then bestd, bestI = d, i end
			end
			if bestI and bestd < 80 ^ 2 then
				spots[bestI].occupied = true
				spots[bestI].mexID = unitID
				spots[bestI].claimed = false
				spotOfMex[unitID] = bestI
			end
		end
	elseif k == "fac" or k == "fac2" or k == "fac3" then
		bot.facIDs[#bot.facIDs + 1] = unitID
	elseif k == "heart" then
		if not (bot.heartID and Alive(bot.heartID)) then bot.heartID = unitID end
	end
	bot.sites[unitID] = nil
	bot.stats.built = bot.stats.built + 1
end

function OnUnitCreated(unitID, unitDefID, unitTeam, builderID)
	local bot = bots[unitTeam]
	if not bot or not builderID then return end
	-- something is being built: remember who is building it so other builders can assist
	bot.sites[builderID] = unitID
end

function OnUnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
	local bot = bots[unitTeam]
	if bot then
		-- release the mex spot so the economy layer rebuilds it
		local si = spotOfMex[unitID]
		if si then
			spots[si].occupied = false
			spots[si].mexID = nil
			spots[si].rebuild = spGetGameFrame()
			spotOfMex[unitID] = nil
		end
		bot.sites[unitID] = nil
		-- loss accounting by value and by role
		local role = roleOf[unitDefID] or kindOf[unitDefID]
		local val = D[unitDefID] and D[unitDefID].value or 1
		bot.wave.loss = bot.wave.loss + val
		bot.stats.losses = bot.stats.losses + val
		if role and isArmyRole[role] then bot.wave.lRole[role] = (bot.wave.lRole[role] or 0) + val end
	end
	-- kill accounting: credit the role of the attacker
	local killer = bots[attackerTeam]
	if killer and attackerTeam ~= unitTeam then
		local val = D[unitDefID] and D[unitDefID].value or 1
		killer.wave.kill = killer.wave.kill + val
		killer.stats.kills = killer.stats.kills + val
		local krole = attackerDefID and roleOf[attackerDefID]
		if krole and isArmyRole[krole] then killer.wave.kRole[krole] = (killer.wave.kRole[krole] or 0) + val end
	end
end

--------------------------------------------------------------------------------
-- 13. economy wrapper: stalls and waste feed back into the build priorities
--------------------------------------------------------------------------------

local function StallWatch(bot, res)
	-- energy wasted: storage full while income keeps flowing
	if res.e > res.es * 0.98 and res.ei > 8 then
		bot.stall.wasteE = bot.stall.wasteE + res.ei * 0.5
	else
		bot.stall.wasteE = bot.stall.wasteE * 0.9
	end
	-- metal wasted: full storage, no factories to spend on
	if res.m > res.ms * 0.98 and res.mi > 8 and #bot.facIDs == 0 then
		bot.stall.wasteM = bot.stall.wasteM + res.mi * 0.5
	else
		bot.stall.wasteM = bot.stall.wasteM * 0.9
	end
	-- metal stall: almost nothing in store and almost nothing coming in
	if res.m < 20 and res.mi < 5 then bot.stall.mStall = min(bot.stall.mStall + 0.02, 3)
	else bot.stall.mStall = max(0, bot.stall.mStall - 0.01) end
	-- energy stall: brownout (pull above income)
	local _, _, epull, ei = Spring.GetTeamResources(bot.team, "energy")
	if epull and ei and ei > 0 and epull > ei * 1.25 then bot.stall.eStall = min(bot.stall.eStall + 0.02, 3)
	else bot.stall.eStall = max(0, bot.stall.eStall - 0.01) end
end

--------------------------------------------------------------------------------
-- 14. main dispatcher
--------------------------------------------------------------------------------

function gadget:GameFrame(f)
	if f % 30 ~= 7 then return end
	for teamID, bot in pairs(bots) do
		local res = ResourceSnapshot(teamID)
		StallWatch(bot, res)

		if f % 60 == 37 then IntelThink(bot, f) end

		for _, u in ipairs(spGetTeamUnits(teamID)) do
			local defID = spGetUnitDefID(u)
			local k = kindOf[defID]
			if k and Done(u) then
				if k == "com" then
					if not CommanderThink(bot, u, f, res) and Idle(u) then
						BuilderThink(bot, u, f, res, true)
					end
				elseif k == "con" and Idle(u) then
					BuilderThink(bot, u, f, res)
				elseif k == "fac" or k == "fac2" or k == "fac3" then
					ProductionThink(bot, u, f, res)
				end
			end
		end

		if f % 60 == 7 then ArmyThink(bot, f) end
	end
end

--------------------------------------------------------------------------------
-- 15. stats: one JSON line per bot team at game over, for external analysis
--------------------------------------------------------------------------------

function gadget:GameOver()
	for teamID, bot in pairs(bots) do
		local w = bot.wave
		local stats = {
			team = teamID, faction = bot.fac, skill = SKILL, frame = spGetGameFrame(),
			waves = bot.stats.waves,
			wave_thr_last = floor(w.thr),
			weights = { raider = JNum(bot.weights.raider), assault = JNum(bot.weights.assault),
				art = JNum(bot.weights.art), heavy = JNum(bot.weights.heavy), support = JNum(bot.weights.support) },
			kills = floor(bot.stats.kills), losses = floor(bot.stats.losses),
			kd = JNum(bot.stats.kills / max(1, bot.stats.losses)),
			wave_kills = floor(bot.stats.waveKill), wave_losses = floor(bot.stats.waveLoss),
			orders = bot.stats.orders, built = bot.stats.built,
			census = { total = bot.intel.census.total or 0 },
		}
		Spring.Echo("[OVERMIND_STATS] " .. ToJSON(stats))
	end
end

--------------------------------------------------------------------------------
-- 16. wire the callins (with real-time validation)
--------------------------------------------------------------------------------

function gadget:UnitFinished(unitID, unitDefID, unitTeam) OnUnitFinished(unitID, unitDefID, unitTeam) end

function gadget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	OnUnitCreated(unitID, unitDefID, unitTeam, builderID)
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
	OnUnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
end
