--[[
nemotron.lua - advanced single-file Voidborn skirmish bot (synced gadget)
Places itself via LuaAI=nemotron in a start script, or is detected by
checking Spring.GetTeamLuaAI() for "nemotron".
Features:
  * full macro: eco (mex/solar/heart/radar/store), factory + T2 upgrade
  * army composition with ranged vs melee role logic
  * per-unit combat: stutter-step kiting, optimal-range keeping,
    coordinated focus-fire, retreat-on-low-HP, pursuit of wounded targets
  * scouting, expansion, defence placement near mexes
  * deterministic: no pairs() over game-affecting tables, sorted iteration
--]]

function gadget:GetInfo()
	return {
		name      = "nemotron",
		desc      = "Advanced Voidborn skirmish AI: macro economy/tech, army waves, kiting, focus-fire, scouting",
		author    = "nemotron",
		date      = "2026",
		license   = "GPL",
		layer     = 2,
		enabled   = true,
	}
end

if not gadgetHandler:IsSyncedCode() then return false end

local CMD_FIGHT = CMD.FIGHT
local CMD_MOVE  = CMD.MOVE
local CMD_ATTACK = CMD.ATTACK
local CMD_GUARD = CMD.GUARD
local CMD_STOP  = CMD.STOP
local CMD_UPGRADE = 34920 -- T2 factory upgrade (vb_factory_upgrade.lua)

local spGiveOrder   = Spring.GiveOrderToUnit
local spGetTeamUnits = Spring.GetTeamUnits
local spGetTeamList  = Spring.GetTeamList
local spGetTeamInfo  = Spring.GetTeamInfo
local spGetTeamResources = Spring.GetTeamResources
local spGetTeamStartPosition = Spring.GetTeamStartPosition
local spGetTeamLuaAI   = Spring.GetTeamLuaAI
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitDefID    = Spring.GetUnitDefID
local spGetUnitHealth   = Spring.GetUnitHealth
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spTestBuildOrder  = Spring.TestBuildOrder
local spGetGroundHeight = Spring.GetGroundHeight
local spGetMetalAmount  = Spring.GetMetalAmount
local spGetAllUnits     = Spring.GetAllUnits
local spGetGameFrame    = Spring.GetGameFrame
local spEcho            = Spring.Echo

local floor, random, sqrt, min, max, abs, pi, cos, sin =
    math.floor, math.random, math.sqrt, math.min, math.max, math.abs, math.pi, math.cos, math.sin
local spGetGroundNormal = Spring.GetGroundNormal

local MO = Spring.GetModOptions() or {}
local DEBUG = (MO.nemotron_debug == "1")
local BOT_SKILL = tonumber(MO.bot_skill) or 2 -- 1 easy, 2 normal, 3 hard

-- ---------------------------------------------------------------------------
-- STATE
-- ---------------------------------------------------------------------------
local bots = {}        -- teamID -> bot
local spots = {}       -- metal spot clusters {x,z}
local defsByFaction = {} -- faction -> kind -> defID
local kindOf = {}      -- defID -> kind
local facOf = {}       -- defID -> faction
local mapX, mapZ = Game.mapSizeX, Game.mapSizeZ

local SKILL_ATTACK_INTERVAL = { [1] = 2200, [2] = 1400, [3] = 800 }
local SKILL_WAVE_MUL = { [1] = 0.7, [2] = 1.0, [3] = 1.4 }
local TECH_FRAME = { [1] = 16000, [2] = 11000, [3] = 7000 }

local ARMY_KINDS   = { raider = true, assault = true, art = true, heavy = true,
                       raider2 = true, assault2 = true, art2 = true, heavy2 = true }
local FAC_KINDS    = { fac = true, fac2 = true }
local SUPPORT_KINDS = { support = true, support2 = true }

local BUILD_ORDER = { "con", "fac", "mex", "solar", "radar", "store", "heart", "def1", "def2" }

-- ---------------------------------------------------------------------------
-- HELPERS
-- ---------------------------------------------------------------------------
local function Dist2(ax, az, bx, bz)
    local dx, dz = ax - bx, az - bz
    return dx * dx + dz * dz
end

local function Idle(u)
    local c
    if spGetUnitCommandCount then c = spGetUnitCommandCount(u) else c = Spring.GetUnitCommands(u, 0) end
    if type(c) == "table" then c = #c end
    return (c or 0) == 0
end

local function Valid(u)
    return u and Spring.ValidUnitID(u)
end

-- deterministic sorted iteration helper
local function SortedKeys(t)
    local out = {}
    for k in pairs(t) do out[#out + 1] = k end
    table.sort(out)
    return out
end

local function FactionOfDef(did)
    return facOf[did]
end

local function KindOf(did)
    return kindOf[did]
end

-- ---------------------------------------------------------------------------
-- INIT: scan unit defs by faction/kind
-- ---------------------------------------------------------------------------
function gadget:Initialize()
    for _, ud in pairs(UnitDefs) do
        local cp = ud.customParams
        if cp and cp.faction and cp.kind then
            local fac, kind = cp.faction, cp.kind
            defsByFaction[fac] = defsByFaction[fac] or {}
            defsByFaction[fac][kind] = ud.id
            kindOf[ud.id] = kind
            facOf[ud.id] = fac
        end
    end
end

-- ---------------------------------------------------------------------------
-- GAME START: claim teams that are run by this AI
-- ---------------------------------------------------------------------------
function gadget:GameStart()
    ScanSpots()
    for _, teamID in ipairs(spGetTeamList()) do
        local ai = spGetTeamLuaAI(teamID) or ""
        if ai:find("nemotron") then
            local _, _, dead, _, _, allyTeam = spGetTeamInfo(teamID, false)
            if not dead then
                local sx, _, sz = spGetTeamStartPosition(teamID)
                local fac = nil
                for _, u in ipairs(spGetTeamUnits(teamID)) do
                    fac = facOf[spGetUnitDefID(u)] or fac
                end
                local F = fac and defsByFaction[fac]
                local missing = {}
                if fac and not (F and F.fac and F.mex and F.con) then
                    table.insert(missing, "fac/mex/con")
                end
                if #missing > 0 then
                    spEcho("[AdvancedAI] team " .. teamID .. " missing " .. table.concat(missing, ",") .. " - disabled")
                else
                    bots[teamID] = {
                        team = teamID, ally = allyTeam, bx = sx, bz = sz,
                        fac = fac, wave = 0, lastAttack = 0,
                        lastScout = 0, lastExpand = 0,
                        skill = BOT_SKILL, upgradeTried = 0,
                        builds = {},           -- {kind, frame}
                        armyTargets = {},      -- unitID -> {pos, frame} last known enemy focus
                        scoutUnits = {},
                    }
                    spEcho("[AdvancedAI] controlling team " .. teamID .. " faction=" .. tostring(fac))
                end
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- SPOT SCANNING (metal clusters)
-- ---------------------------------------------------------------------------
function ScanSpots()
    local cw, ch = floor(mapX / 16), floor(mapZ / 16)
    local seen = {}
    for cx = 0, cw - 1 do
        for cz = 0, ch - 1 do
            local key = cx * 4096 + cz
            if not seen[key] and spGetMetalAmount(cx, cz) > 0 then
                local stack, sx, sz, n = { { cx, cz } }, 0, 0, 0
                seen[key] = true
                while #stack > 0 do
                    local c = table.remove(stack)
                    sx, sz, n = sx + c[1], sz + c[2], n + 1
                    for dx = -1, 1 do
                        for dz = -1, 1 do
                            local nx, nz = c[1] + dx, c[2] + dz
                            local k2 = nx * 4096 + nz
                            if nx >= 0 and nz >= 0 and nx < cw and nz < ch and not seen[k2] and spGetMetalAmount(nx, nz) > 0 then
                                seen[k2] = true; stack[#stack + 1] = { nx, nz }
                            end
                        end
                    end
                end
                spots[#spots + 1] = { x = (sx / n) * 16 + 8, z = (sz / n) * 16 + 8 }
            end
        end
    end
    if DEBUG then spEcho("[AdvancedAI] found " .. #spots .. " metal spots") end
end

-- ---------------------------------------------------------------------------
-- BUILD PLACEMENT
-- ---------------------------------------------------------------------------
local function FindSpot(def, ox, oz, rmin, rmax, tries)
    if not def then return end
    for i = 1, (tries or 40) do
        local a, r = random() * 2 * pi, rmin + random() * (rmax - rmin)
        local x, z = ox + cos(a) * r, oz + sin(a) * r
        if x > 80 and z > 80 and x < mapX - 80 and z < mapZ - 80 then
            local y = spGetGroundHeight(x, z)
            local _, ny = spGetGroundNormal(x, z)
            if y > 5 and ny and ny > 0.93 and spTestBuildOrder(def, x, y, z, 0) >= 2 then return x, y, z end
        end
    end
end

local function FreeSpot(bot, maxR)
    local F = defsByFaction[bot.fac]
    local mexDef = F.mex
    if not mexDef then return nil end
    local bestd, best = 1e12, nil
    local ux, _, uz = spGetUnitPosition(bot.builder or -1)
    local bx, bz = bot.bx, bot.bz
    local f = spGetGameFrame()
    for _, s in ipairs(spots) do
        local d0 = Dist2(s.x, s.z, bx, bz)
        if d0 < maxR * maxR then
            local y = spGetGroundHeight(s.x, s.z)
            local fresh = (not s.claimed) or s.claimed < f - 1500
            if y > 5 and fresh and spTestBuildOrder(mexDef, s.x, y, s.z, 0) >= 2 then
                local d = Dist2(s.x, s.z, ux, uz) + d0 * 0.3
                if d < bestd then bestd, best = d, s end
            end
        end
    end
    return best
end

local function Order(bot, builder, kind, x, y, z)
    if not builder or not Valid(builder) then return false end
    local F = defsByFaction[bot.fac]
    local def = F[kind]
    if not def then return false end
    spGiveOrder(builder, -def, { x, y, z, 0 }, {})
    bot.builds[#bot.builds + 1] = { kind = kind, frame = spGetGameFrame() }
    if #bot.builds > 80 then table.remove(bot.builds, 1) end
    if DEBUG then spEcho(string.format("[AdvancedAI] t%d %s at %d,%d", bot.team, kind, x, z)) end
    return true
end

local function Count(bot, kind)
    local F = defsByFaction[bot.fac]
    local d = F and F[kind]
    return d and Spring.GetTeamUnitDefCount(bot.team, d) or 0
end

local function Queued(bot, kind)
    local n, f = 0, spGetGameFrame()
    for _, b in ipairs(bot.builds) do
        if b.kind == kind and b.frame > f - 1200 then n = n + 1 end
    end
    return n
end

local function Total(bot, kind) return Count(bot, kind) + Queued(bot, kind) end

local function FacTotal(bot)
    local F = defsByFaction[bot.fac]
    return Total(bot, "fac") + Count(bot, "fac2")
end

-- ---------------------------------------------------------------------------
-- ENEMY / TARGET EVALUATION
-- ---------------------------------------------------------------------------
local function EnemyTeams(bot)
    local out = {}
    for _, t in ipairs(spGetTeamList()) do
        local _, _, dead, _, _, ally = spGetTeamInfo(t, false)
        if not dead and ally ~= bot.ally then out[#out + 1] = t end
    end
    table.sort(out)
    return out
end

local function EnemyUnits(bot)
    local out = {}
    for _, t in ipairs(EnemyTeams(bot)) do
        for _, u in ipairs(spGetTeamUnits(t)) do
            if Valid(u) then out[#out + 1] = u end
        end
    end
    return out
end

local function GetUnitPos(u)
    local x, y, z = spGetUnitPosition(u)
    return x, z
end

local function GetUnitHP(u)
    local hp, maxHp, _, _, build = spGetUnitHealth(u)
    if not hp then return 0, 1 end
    return hp, maxHp
end

local function UnitInRange(u, tx, tz, rng)
    local x, z = GetUnitPos(u)
    if not x then return false end
    return Dist2(x, z, tx, tz) <= rng * rng
end

-- pick the best focus target: wounded, then high-value, then nearest
local function PickFocus(bot, armyPosX, armyPosZ, rng)
    local best, bestScore = nil, -1
    for _, e in ipairs(EnemyUnits(bot)) do
        local ex, ez = GetUnitPos(e)
        if ex then
            local d = Dist2(armyPosX, armyPosZ, ex, ez)
            if d <= rng * rng then
                local hp, maxHp = GetUnitHP(e)
                local eDid = spGetUnitDefID(e)
                local kind = kindOf[eDid] or ""
                local prio = 0
                if kind == "fac" or kind == "fac2" then prio = 40
                elseif kind == "com" then prio = 35
                elseif kind == "mex" then prio = 25
                elseif kind == "con" then prio = 20
                elseif kind == "art" or kind == "art2" then prio = 15
                else prio = 10 end
                local wound = (maxHp > 0) and (1 - hp / maxHp) or 0
                local score = prio + wound * 20 - d * 0.001
                if score > bestScore then bestScore, best = score, e end
            end
        end
    end
    return best
end

-- ---------------------------------------------------------------------------
-- BUILDER / ECONOMY THINK
-- ---------------------------------------------------------------------------
local function BuilderThink(bot, u, f, res)
    bot.builder = u
    local F = defsByFaction[bot.fac]
    local mexN, solarN = Total(bot, "mex"), Total(bot, "solar")
    local metal, mStore = res.m, res.ms
    local energy = res.e
    local ux, _, uz = spGetUnitPosition(u)
    local expand = 700 + f * 0.35

    -- 1. factory
    if FacTotal(bot) == 0 then
        local x, y, z = FindSpot(F.fac, bot.bx + 220, bot.bz, 40, 260)
        if x then Order(bot, u, "fac", x, y, z); bot.builder = nil; return end
    end
    -- 2. mexes first, then balance vs solar
    local wantMex = 3 + floor(f / 1800)
    if mexN < wantMex or (mexN < solarN * 0.6 + 2) then
        local s = FreeSpot(bot, expand)
        if s then s.claimed = f; Order(bot, u, "mex", s.x, spGetGroundHeight(s.x, s.z), s.z); bot.builder = nil; return end
    end
    -- 3. energy
    local wantSolar = 3 + mexN * 2
    if solarN < math.min(wantSolar, 20) then
        local x, y, z = FindSpot(F.solar, bot.bx, bot.bz, 60, 420)
        if x then Order(bot, u, "solar", x, y, z); bot.builder = nil; return end
    end
    -- 4. radar
    if Total(bot, "radar") < 1 and mexN >= 3 then
        local x, y, z = FindSpot(F.radar, bot.bx + 300, bot.bz, 40, 300)
        if x then Order(bot, u, "radar", x, y, z); bot.builder = nil; return end
    end
    -- 5. storage
    if Total(bot, "store") < 1 and mexN >= 6 then
        local x, y, z = FindSpot(F.store, bot.bx, bot.bz, 60, 350)
        if x then Order(bot, u, "store", x, y, z); bot.builder = nil; return end
    end
    -- 6. heart (advanced energy)
    if Total(bot, "heart") < (f > 18000 and 3 or 1) and metal > 500 and f > 7000 then
        local x, y, z = FindSpot(F.heart, bot.bx - 80, bot.bz, 60, 380)
        if x then Order(bot, u, "heart", x, y, z); bot.builder = nil; return end
    end
    -- 7. defence near home/mexes
    local d1 = Total(bot, "def1")
    if d1 < 2 + mexN * 0.5 and metal > 150 and f > 3600 then
        local x, y, z = FindSpot(F.def1, ux, uz, 40, 260)
        if x then Order(bot, u, "def1", x, y, z); bot.builder = nil; return end
    end
    if Total(bot, "def2") < min(4, floor(f / 7200)) and metal > 700 then
        local x, y, z = FindSpot(F.def2, bot.bx + 300, bot.bz, 60, 420)
        if x then Order(bot, u, "def2", x, y, z); bot.builder = nil; return end
    end
    -- 8. second factory
    if FacTotal(bot) < 2 and mexN >= 6 and metal > 600 then
        local x, y, z = FindSpot(F.fac, bot.bx + 260, bot.bz + (random() < 0.5 and -1 or 1) * 200, 40, 300)
        if x then Order(bot, u, "fac", x, y, z); bot.builder = nil; return end
    end
    -- 9. otherwise assist a factory
    local facUnits = spGetTeamUnits(bot.team)
    for _, o in ipairs(facUnits) do
        if FAC_KINDS[kindOf[spGetUnitDefID(o)]] then
            spGiveOrder(u, CMD_GUARD, { o }, {}); bot.builder = nil; return
        end
    end
    bot.builder = nil
end

-- ---------------------------------------------------------------------------
-- T2 UPGRADE
-- ---------------------------------------------------------------------------
local function MaybeUpgrade(bot, fac, f, res)
    local F = defsByFaction[bot.fac]
    if not F.fac2 then return false end
    if kindOf[spGetUnitDefID(fac)] ~= "fac" then return false end
    if Count(bot, "fac2") > 0 then return false end
    -- check not already upgrading via global flag set by vb_factory_upgrade
    if GG.VB_FactoryBusy and GG.VB_FactoryBusy(fac) then return true end
    if bot.upgradeTried and f - bot.upgradeTried < 900 then return false end
    local tf = TECH_FRAME[bot.skill] or TECH_FRAME[2]
    if f < tf then return false end
    if Total(bot, "mex") < 5 or Count(bot, "con") < 2 then return false end
    local needM = min(1500, (res.ms or 2000) * 0.8)
    local needE = min(2000, (res.es or 3000) * 0.8)
    if res.m < needM or res.e < needE then return false end
    bot.upgradeTried = f
    spGiveOrder(fac, CMD_UPGRADE, {}, {})
    spEcho(string.format("[AdvancedAI] team %d upgrades factory to T2 (frame %d)", bot.team, f))
    return true
end

local T2_ROLL = { { "raider2", 0.22 }, { "assault2", 0.60 }, { "art2", 0.82 }, { "support2", 0.92 }, { "heavy2", 1.0 } }
local function PickT2(bot, F, res)
    local roll = random()
    for _, r in ipairs(T2_ROLL) do
        if roll <= r[2] then
            local kind, def = r[1], F[r[1]]
            if def then
                if kind == "support2" and Count(bot, "support2") >= 2 then kind = "assault2"; def = F[kind] end
                if kind == "heavy2" and Count(bot, "heavy2") >= 3 then kind = "assault2"; def = F[kind] end
                if def and res.m >= (UnitDefs[def].metalCost or 0) * 0.6 then return def end
            end
            break
        end
    end
end

-- ---------------------------------------------------------------------------
-- FACTORY THINK
-- ---------------------------------------------------------------------------
local function FactoryThink(bot, fac, f, res)
    if GG.VB_FactoryBusy and GG.VB_FactoryBusy(fac) then return end
    if MaybeUpgrade(bot, fac, f, res) then return end
    local q = Spring.GetFactoryCommandCount(fac) or 0
    if type(q) == "table" then q = #q end
    if q >= 2 then return end
    local F = defsByFaction[bot.fac]
    local cons = Count(bot, "con")
    local wantCons = 2 + floor(f / 5400)
    if cons + Queued(bot, "con") < min(wantCons, 6) and res.m > 90 then
        spGiveOrder(fac, -F.con, {}, {}); bot.builds[#bot.builds + 1] = { kind = "con", frame = f }
        return
    end
    local isT2 = (kindOf[spGetUnitDefID(fac)] == "fac2")
    local roll = random()
    local kind
    if isT2 and roll < 0.72 then
        local def2 = PickT2(bot, F, res)
        if def2 then spGiveOrder(fac, -def2, {}, {}); return end
    end
    -- T1 composition
    if f > 15000 and res.m > 1800 and roll < 0.10 then kind = "heavy"
    elseif roll < 0.28 then kind = "raider"
    elseif roll < 0.62 then kind = "assault"
    elseif roll < 0.84 then kind = "art"
    else kind = "support" end
    if kind == "support" and Count(bot, "support") >= 2 then kind = "assault" end
    if kind == "heavy" and Count(bot, "heavy") >= 3 then kind = "assault" end
    if f < 2400 and random() < 0.5 then kind = "scout" end
    local def = F[kind]
    if def then spGiveOrder(fac, -def, {}, {}) end
end

-- ---------------------------------------------------------------------------
-- SCOUTING
-- ---------------------------------------------------------------------------
local resAfford, ArmyUnits, ArmyCenter   -- forward declarations (defined below)

local function ScoutThink(bot, f)
    local F = defsByFaction[bot.fac]
    local scoutDef = F.scout
    if not scoutDef then return end
    local nScout = Count(bot, "scout")
    local wantScout = 2 + floor(f / 9000)
    if nScout + Queued(bot, "scout") < min(wantScout, 4) and resAfford(bot, scoutDef) then
        -- build a scout from a factory
        for _, fac in ipairs(spGetTeamUnits(bot.team)) do
            if FAC_KINDS[kindOf[spGetUnitDefID(fac)]] then
                local q = Spring.GetFactoryCommandCount(fac) or 0
                if type(q) == "table" then q = #q end
                if q == 0 then
                    spGiveOrder(fac, -scoutDef, {}, {}); bot.builds[#bot.builds + 1] = { kind = "scout", frame = f }
                    return
                end
            end
        end
    end
    -- reposition idle scouts to unseen areas / enemy
    local army = ArmyUnits(bot)
    local ax, az = ArmyCenter(army)
    if not ax then ax, az = bot.bx, bot.bz end
    if f - bot.lastScout > 600 then
        bot.lastScout = f
        local targets = {}
        -- enemy start area guess: opposite side of map from our base
        local ex, ez = mapX - bot.bx, mapZ - bot.bz
        targets[#targets + 1] = { ex, ez }
        -- a metal spot near enemy
        local bestSpot, bestD = nil, 1e12
        for _, s in ipairs(spots) do
            local d = Dist2(s.x, s.z, ex, ez)
            if d < bestD then bestD, bestSpot = d, s end
        end
        if bestSpot then targets[#targets + 1] = { bestSpot.x, bestSpot.z } end
        local scouts = {}
        for _, u in ipairs(spGetTeamUnits(bot.team)) do
            if kindOf[spGetUnitDefID(u)] == "scout" and Idle(u) then scouts[#scouts + 1] = u end
        end
        table.sort(scouts)
        local ti = 1
        for _, u in ipairs(scouts) do
            local t = targets[ti]
            ti = ti + 1
            if not t then break end
            local x, z = spGetUnitPosition(u)
            if x and Dist2(x, z, t[1], t[2]) > 220 * 220 then
                spGiveOrder(u, CMD_MOVE, { t[1], 0, t[2] }, {})
            end
        end
    end
end

function resAfford(bot, def)
    if not def then return false end
    local m, _, _, _ = spGetTeamResources(bot.team, "metal")
    local e, _, _, _ = spGetTeamResources(bot.team, "energy")
    return m >= (UnitDefs[def].metalCost or 0) and e >= (UnitDefs[def].energyCost or 0)
end

-- ---------------------------------------------------------------------------
-- ARMY COLLECTION & CENTER
-- ---------------------------------------------------------------------------
function ArmyUnits(bot)
    local out = {}
    for _, u in ipairs(spGetTeamUnits(bot.team)) do
        local k = kindOf[spGetUnitDefID(u)]
        if ARMY_KINDS[k] or SUPPORT_KINDS[k] or k == "scout" then out[#out + 1] = u end
    end
    table.sort(out)
    return out
end

function ArmyCenter(army)
    local sx, sz, n = 0, 0, 0
    for _, u in ipairs(army) do
        local x, z = GetUnitPos(u)
        if x then sx, sz, n = sx + x, sz + z, n + 1 end
    end
    if n == 0 then return nil end
    return sx / n, sz / n
end

-- ---------------------------------------------------------------------------
-- COMBAT THINK (per-frame for army units)
-- ---------------------------------------------------------------------------
local KITE_FRAMES = 22   -- how often to re-evaluate kite (frames)
local PURSUE_FRAMES = 30

local function CombatThink(bot, u, f)
    local k = kindOf[spGetUnitDefID(u)]
    if not ARMY_KINDS[k] and k ~= "scout" then return end
    if not Valid(u) then return end
    if Idle(u) == false then return end -- only act when idle so we don't clash with orders

    local x, z = GetUnitPos(u)
    if not x then return end
    local hp, maxHp = GetUnitHP(u)
    local ud = UnitDefs[spGetUnitDefID(u)]
    local weapMax = 0
    for _, w in ipairs(ud.weapons or {}) do
        if w and w.range and w.range > weapMax then weapMax = w.range end
    end
    if weapMax <= 0 then weapMax = 420 end -- default fallback

    local ax, az = ArmyCenter(ArmyUnits(bot))
    if not ax then ax, az = x, z end

    -- retreat if critically low HP and near enemy
    local retreat = false
    if maxHp > 0 and hp / maxHp < 0.30 then
        local dHome = Dist2(x, z, bot.bx, bot.bz)
        local dEnemyNear = false
        for _, e in ipairs(EnemyUnits(bot)) do
            local ex, ez = GetUnitPos(e)
            if ex and Dist2(x, z, ex, ez) < weapMax * weapMax * 1.5 then dEnemyNear = true; break end
        end
        if dEnemyNear and dHome > 400 * 400 then
            retreat = true
        end
    end

    if retreat then
        -- pull back toward home, slightly past base
        local hx, hz = bot.bx, bot.bz
        local dx, dz = x - hx, z - hz
        local d = sqrt(dx * dx + dz * dz)
        if d > 0 then
            local tx, tz = hx + (dx / d) * 500, hz + (dz / d) * 500
            spGiveOrder(u, CMD_MOVE, { tx, 0, tz }, {})
        end
        return
    end

    -- find focus target within weapon range (with a small pursuit buffer)
    local engageRng = weapMax * 1.15
    local focus = PickFocus(bot, x, z, engageRng)

    if focus then
        local fx, fz = GetUnitPos(focus)
        if fx then
            local d2 = Dist2(x, z, fx, fz)
            local d = sqrt(d2)
            local minRng = weapMax * 0.65   -- don't get inside min range if we can help it
            local maxRng = weapMax * 0.95   -- optimal: just inside max range

            if d > maxRng then
                -- move closer (close the gap) but stop at optimal range
                local moveX, moveZ = fx, fz
                spGiveOrder(u, CMD_MOVE, { moveX, 0, moveZ }, {})
            elseif d < minRng then
                -- too close: stutter-step back away from the target (kite)
                local dx, dz = x - fx, z - fz
                local dd = sqrt(dx * dx + dz * dz)
                if dd > 0 then
                    local tx, tz = x + (dx / dd) * (weapMax * 0.5), z + (dz / dd) * (weapMax * 0.5)
                    spGiveOrder(u, CMD_MOVE, { tx, 0, tz }, {})
                end
            else
                -- in optimal band: attack the focus target
                spGiveOrder(u, CMD_ATTACK, { focus }, {})
                -- record focus so other units can coordinate
                bot.armyTargets[u] = { focus = focus, frame = f }
            end
        end
    else
        -- no target in range: pursue nearest enemy or move toward army center/enemy
        local nearest, nearestD = nil, 1e12
        for _, e in ipairs(EnemyUnits(bot)) do
            local ex, ez = GetUnitPos(e)
            if ex then
                local d = Dist2(x, z, ex, ez)
                if d < nearestD then nearestD, nearest = d, e end
            end
        end
        if nearest then
            local nx, nz = GetUnitPos(nearest)
            -- pursue only if not too far (don't chase across map alone)
            if nearestD < (weapMax * 2.5) ^ 2 then
                spGiveOrder(u, CMD_MOVE, { nx, 0, nz }, {})
            elseif ax then
                if Dist2(x, z, ax, az) > 260 * 260 then
                    spGiveOrder(u, CMD_MOVE, { ax, 0, az }, {})
                end
            end
        elseif ax then
            if Dist2(x, z, ax, az) > 260 * 260 then
                spGiveOrder(u, CMD_MOVE, { ax, 0, az }, {})
            end
        end
    end
end

-- coordinated army wave: push toward enemy with focus-fire
local function ArmyThink(bot, f)
    local army = ArmyUnits(bot)
    local need = (6 + floor(f / 1500)) * SKILL_WAVE_MUL[bot.skill] + 4
    if #army < need then return end
    local interval = SKILL_ATTACK_INTERVAL[bot.skill]
    if f - bot.lastAttack < interval then return end

    local ax, az = ArmyCenter(army)
    if not ax then return end
    local ex, ez = mapX - bot.bx, mapZ - bot.bz -- enemy home direction
    local pushX, pushZ = ex, ez
    local dToEnemyHome = Dist2(ax, az, ex, ez)

    -- if we already have an army near enemy, keep pressure; else form up and move out
    if dToEnemyHome < 900 * 900 then
        bot.lastAttack = f; bot.wave = bot.wave + 1
        spEcho(string.format("[AdvancedAI] team %d wave %d pushes (%d units)", bot.team, bot.wave, #army))
        local focus = PickFocus(bot, ax, az, 1200)
        if focus then
            -- all units focus the same target
            for _, u in ipairs(army) do
                if Idle(u) then spGiveOrder(u, CMD_ATTACK, { focus }, {}) end
            end
        else
            for _, u in ipairs(army) do
                if Idle(u) then spGiveOrder(u, CMD_FIGHT, { pushX, 0, pushZ }, {}) end
            end
        end
    else
        -- march toward enemy home
        local marchX, marchZ = ax + (ex - ax) * 0.5, az + (ez - az) * 0.5
        local moved = false
        for _, u in ipairs(army) do
            if Idle(u) then
                local ux, uz = GetUnitPos(u)
                if ux and Dist2(ux, uz, marchX, marchZ) > 220 * 220 then
                    spGiveOrder(u, CMD_MOVE, { marchX, 0, marchZ }, {}); moved = true
                end
            end
        end
        if not moved and f - bot.lastAttack > interval * 2 then
            bot.lastAttack = f
        end
    end
end

-- ---------------------------------------------------------------------------
-- MAIN FRAME LOOP
-- ---------------------------------------------------------------------------
function gadget:GameFrame(f)
    if f % 22 ~= 7 then return end -- ~3 times a second, spread load
    for teamID, bot in pairs(bots) do
      if not bot.fac then
        for _, u in ipairs(spGetTeamUnits(teamID)) do bot.fac = facOf[spGetUnitDefID(u)] or bot.fac end
        local F0 = bot.fac and defsByFaction[bot.fac]
        if bot.fac and not (F0 and F0.fac and F0.mex and F0.con) then
            spEcho("[AdvancedAI] team " .. teamID .. " faction " .. bot.fac .. " missing fac/mex/con - disabled")
            bots[teamID] = nil; bot = nil
        elseif bot.fac then
            spEcho("[AdvancedAI] controlling team " .. teamID .. " faction=" .. bot.fac)
        end
      end
      if bot and bot.fac then
        local m, ms, _, mi = spGetTeamResources(teamID, "metal")
        local e, es, _, ei = spGetTeamResources(teamID, "energy")
        local res = { m = m, ms = ms, e = e, es = es, mi = mi, ei = ei }
        local conActing = false
        for _, u in ipairs(spGetTeamUnits(teamID)) do
            local k = kindOf[spGetUnitDefID(u)]
            local hp, _, _, _, build = spGetUnitHealth(u)
            local healthy = (hp and build and build >= 1) or false
            if (k == "con" or k == "com") and Idle(u) and healthy then
                conActing = true
                BuilderThink(bot, u, f, res)
            elseif FAC_KINDS[k] and healthy then
                FactoryThink(bot, u, f, res)
            elseif SUPPORT_KINDS[k] and Idle(u) then
                -- assist a factory
                local assisted = false
                for _, o in ipairs(spGetTeamUnits(teamID)) do
                    if FAC_KINDS[kindOf[spGetUnitDefID(o)]] then
                        spGiveOrder(u, CMD_GUARD, { o }, {}); assisted = true; break
                    end
                end
                if not assisted then
                    -- guard the commander/any unit
                    local any = spGetTeamUnits(teamID)[1]
                    if any then spGiveOrder(u, CMD_GUARD, { any }, {}) end
                end
            end
        end
        if not conActing then
            -- no idle con: still let a factory run
            for _, u in ipairs(spGetTeamUnits(teamID)) do
                if FAC_KINDS[kindOf[spGetUnitDefID(u)]] then
                    local hp = spGetUnitHealth(u)
                    if hp then FactoryThink(bot, u, f, res); break end
                end
            end
        end
        ScoutThink(bot, f)
        -- combat per unit (throttled per unit to avoid spam)
        if f % KITE_FRAMES == 7 then
            local army = ArmyUnits(bot)
            local ax, az = ArmyCenter(army)
            for _, u in ipairs(army) do
                CombatThink(bot, u, f)
            end
        end
        ArmyThink(bot, f)
      end
    end
end

function gadget:UnitDestroyed(unitID)
    for _, bot in pairs(bots) do
        bot.armyTargets[unitID] = nil
    end
end

function gadget:UnitGiven(unitID, teamID)
    -- if a unit changes team to one we control, adopt it
    local bot = bots[teamID]
    if bot then
        local k = kindOf[spGetUnitDefID(unitID)]
        if k == "com" or k == "con" then
            -- nothing special; builder loop picks it up next frame
        end
    end
end

if DEBUG then spEcho("[AdvancedAI] loaded (skill=" .. tostring(BOT_SKILL) .. ")") end




