function widget:GetInfo()
	return { name = "Voidborn Faction Guide", desc = "A guide to the five factions' special rules (Resonance, Poison, Touch, Ears ...), with live numbers, a stat profile per faction, and hover hints on units. FACTIONS button of the menu bar, or /vbfactions",
		author = "Voidborn", date = "2026", license = "GPL", layer = 70, enabled = true }
end

-- WHAT IT IS
--   The five factions play differently, but the game only said so in a three-line card before the start.  This widget is the
--   place where the rules can be looked up again at any time:
--     * FACTION GUIDE panel: one tab per faction.  Each tab lists the faction's special rules in plain words, how to face
--       them, a STAT PROFILE (sight, reach, toughness, firepower, regeneration, ranked against the other four factions) and the
--       rules that every game has (growth and splitting, mushrooms, Tier 2, burrowing towers, what losing the commander does).
--     * UNIT HINTS: rest the mouse on a unit for half a second and a small plate names its special rule (ears, burst, burrow,
--       poison, resonance, touch, arc) with the numbers.  Works on enemy units too, which is how a player learns what to expect.
--   It never opens by itself: only the FACTIONS button of the menu bar or /vbfactions shows it.
--
-- WHERE THE NUMBERS COME FROM (nothing is typed in twice)
--     * the gadgets publish their constants as game rules params "vb_fx_*" (vb_resonance, vb_touch, vb_miasma, vb_cloak, vb_burrow),
--       vb_experience publishes "vb_split_xp" / "vb_max_growth", vb_commander_end "vb_commander_ends", vb_factory_upgrade "vb_forge_level";
--     * what a unit or a weapon does comes from its customParams (hear, vb_kami_*, burrow*, vb_poison_*, vb_resonance, vb_touch,
--       vb_branch*), read from UnitDefs / WeaponDefs;
--     * the stat profile is computed from the unit definitions, so it moves when the balance does.
--   If a rules param is missing (an old gadget, a replay of an old version) the widget falls back to the mod option, then to the
--   documented default.  The descriptive TEXT is the only thing written here.
--
-- HOW TO USE
--   /vbfactions              open or close the guide (your own faction first)      FACTIONS in the top menu bar does the same
--   /vbfactions maw          open it at that faction     (choir | maw | tympan | miasma | haptic)
--   /vbfactions hints off    unit hints off (on to bring them back)       Left / Right arrows switch tab, Esc closes
--   WG.VBPrimer = { Toggle(), Open(id), Close(), IsOpen() }   for the dashboard
--
--   game/LuaUI/Widgets/vb_faction_primer.lua

local okF, VBFont = pcall(VFS.Include, "LuaUI/Headers/vb_font.h.lua")
if not okF or type(VBFont) ~= "table" or not VBFont.Text or not VBFont.Width then VBFont = nil end

local glColor, glRect, glText = gl.Color, gl.Rect, gl.Text
local min, max, floor = math.min, math.max, math.floor
local sformat = string.format

--------------------------------------------------------------------------------
-- data
--------------------------------------------------------------------------------
local FACTIONS = {
	{ id = "choir",  side = "Choir",  name = "Choir of the Eye", title = "CHOIR OF THE EYE", organ = "THE EYE",   col = { 0.44, 0.70, 1.00 } },
	{ id = "maw",    side = "Maw",    name = "Maw Swarm", title = "MAW SWARM",        organ = "THE MOUTH", col = { 1.00, 0.60, 0.24 } },
	{ id = "tympan", side = "Tympan", name = "Tympan Conclave", title = "TYMPAN CONCLAVE",  organ = "THE EAR",   col = { 1.00, 0.78, 0.29 } },
	{ id = "miasma", side = "Miasma", name = "Miasma Bloom", title = "MIASMA BLOOM",     organ = "THE NOSE",  col = { 0.89, 0.38, 1.00 } },
	{ id = "haptic", side = "Haptic", name = "Haptic Grasp", title = "HAPTIC GRASP",     organ = "THE HAND",  col = { 0.38, 0.69, 1.00 } },
}
local FAC_INDEX = {}
for i, f in ipairs(FACTIONS) do FAC_INDEX[f.id] = i end

-- the stat profile is averaged over these unit kinds (customParams.kind)
local STAT_KINDS = { assault = true, assault2 = true, heavy = true, heavy2 = true }
local STAT_ROWS = {
	{ key = "sight", label = "Sight" },
	{ key = "reach", label = "Reach" },
	{ key = "tough", label = "Toughness" },
	{ key = "fire",  label = "Firepower" },
	{ key = "regen", label = "Regeneration" },
}
local STAT_NOTE = "Averages over each faction's assault and heavy units. Toughness is health per metal, firepower is damage per second per metal. The bar is the share of the best faction."

local MO = Spring.GetModOptions() or {}
local scan                                   -- built once: what the unit and weapon definitions say

local cfg = { hints = true, seen = {} }      -- remembered between games
function widget:GetConfigData() return cfg end
function widget:SetConfigData(d)
	if type(d) ~= "table" then return end
	if d.hints ~= nil then cfg.hints = d.hints and true or false end
	if type(d.seen) == "table" then cfg.seen = d.seen end
end

--------------------------------------------------------------------------------
-- live values
--------------------------------------------------------------------------------
local function Opt(key, def)
	local v = tonumber(MO[key])
	if v == nil then return def end
	return v
end
local function R(name, def)                  -- a rules param published by a gadget, else the fallback
	local v = Spring.GetGameRulesParam and Spring.GetGameRulesParam(name)
	v = tonumber(v)
	if v == nil then return def end
	return v
end
local function Pct(x) return sformat("%d%%", floor(x * 100 + 0.5)) end
local function Round(v) return v >= 10 and sformat("%d", floor(v + 0.5)) or sformat("%.1f", v):gsub("%.0$", "") end
local function Num(x)                                         -- 12, 1.5, 0.14 (two decimals at most, no trailing zeros)
	if x == floor(x) then return sformat("%d", x) end
	local s = sformat("%.2f", x):gsub("0+$", ""):gsub("%.$", "")
	return s
end
local function Range(a, b, fmt)
	fmt = fmt or Num
	if a == nil then return "?" end
	if b == nil or math.abs(a - b) < 1e-6 then return fmt(a) end
	return fmt(a) .. " - " .. fmt(b)
end
local function Join(list, maxN)
	local out = {}
	for i = 1, min(#list, maxN or 4) do out[i] = list[i] end
	local s = table.concat(out, ", ")
	if #list > #out then s = s .. " ..." end
	return s
end

--------------------------------------------------------------------------------
-- scan the definitions
--------------------------------------------------------------------------------
local function UnitName(ud) return ud.humanName or ud.name or "?" end

local function Damage(wd)
	local dm = wd.damages
	if type(dm) ~= "table" then return 0 end
	local arm = (Game and Game.armorTypes and Game.armorTypes.default) or 0
	return dm[arm] or dm[0] or dm[1] or 0
end

local function WeaponDps(wd)
	local reload = wd.reload or wd.reloadTime or 0
	if reload <= 0 then return 0 end
	return Damage(wd) * (wd.salvoSize or 1) * (wd.projectiles or 1) / reload
end

local function Scan()
	scan = { poison = { names = {} }, kami = {}, ears = {}, burrow = {}, branch = {}, stats = {}, hasStats = {} }
	local function widen(t, k, v) if v then t[k .. "Min"] = min(t[k .. "Min"] or v, v); t[k .. "Max"] = max(t[k .. "Max"] or v, v) end end

	for id, wd in pairs(WeaponDefs or {}) do
		if type(id) == "number" and type(wd) == "table" then
			local cp = wd.customParams
			if cp then
				if cp.vb_poison_dps then
					widen(scan.poison, "dps", tonumber(cp.vb_poison_dps)); widen(scan.poison, "secs", tonumber(cp.vb_poison_secs))
					scan.poison.list = scan.poison.list or {}
					scan.poison.list[#scan.poison.list + 1] = tonumber(cp.vb_poison_dps) or 0
				end
				if cp.vb_branch then
					widen(scan.branch, "n", tonumber(cp.vb_branch)); widen(scan.branch, "pct", tonumber(cp.vb_branch_pct)); widen(scan.branch, "range", tonumber(cp.vb_branch_range))
				end
			end
		end
	end

	local sums = {}                                              -- faction -> metric -> { total, count }
	for id, ud in pairs(UnitDefs or {}) do
		if type(id) == "number" and type(ud) == "table" and ud.customParams then
			local cp = ud.customParams
			local name = UnitName(ud)
			if cp.vb_kami_dmg then
				scan.kami[#scan.kami + 1] = { name = name, dmg = tonumber(cp.vb_kami_dmg) or 0, aoe = tonumber(cp.vb_kami_aoe), grip = tonumber(cp.vb_kami_grip) }
			end
			if cp.hear then
				local h = tonumber(cp.hear)
				scan.ears[#scan.ears + 1] = { name = name, range = h }
				widen(scan.ears, "range", h)
			end
			if cp.burrow == "1" or cp.burrow == "true" then
				scan.burrow[#scan.burrow + 1] = { name = name }
				widen(scan.burrow, "cost", tonumber(cp.burrow_mincost)); widen(scan.burrow, "trigger", tonumber(cp.burrow_trigger)); widen(scan.burrow, "hold", tonumber(cp.burrow_hold))
			end
			-- stat profile
			local fac = cp.faction
			if fac and FAC_INDEX[fac] and STAT_KINDS[cp.kind or ""] then
				local hp, metal = ud.health or ud.maxDamage, ud.metalCost
				if hp and metal and metal > 0 then
					local reach, dps = 0, 0
					for _, w in ipairs(ud.weapons or {}) do
						local wd = w.weaponDef and WeaponDefs and WeaponDefs[w.weaponDef]
						if wd then reach = max(reach, wd.range or 0); dps = dps + WeaponDps(wd) end
					end
					local v = { sight = ud.losRadius or ud.sightDistance or 0, reach = reach, tough = hp / metal, fire = dps / metal, regen = ud.autoHeal or 0 }
					sums[fac] = sums[fac] or {}
					for k, x in pairs(v) do
						local s = sums[fac][k] or { 0, 0 }
						s[1], s[2] = s[1] + x, s[2] + 1
						sums[fac][k] = s
					end
				end
			end
		end
	end
	local function byName(a, b) return a.name < b.name end
	table.sort(scan.kami, byName); table.sort(scan.ears, byName); table.sort(scan.burrow, byName)
	-- the poison of one weapon ranges from 1 to 100 a second: show where most of them lie (middle half), and the top
	local pl = scan.poison.list
	if pl and #pl > 0 then
		table.sort(pl)
		scan.poison.q1, scan.poison.q3 = pl[max(1, floor(#pl * 0.25 + 0.5))], pl[max(1, floor(#pl * 0.75 + 0.5))]
	end

	-- averages, best value per metric, ranks
	for _, row in ipairs(STAT_ROWS) do
		local k = row.key
		local best = 0
		for _, f in ipairs(FACTIONS) do
			local s = sums[f.id] and sums[f.id][k]
			local avg = s and s[2] > 0 and s[1] / s[2] or nil
			scan.stats[f.id] = scan.stats[f.id] or {}
			scan.stats[f.id][k] = avg
			if avg and avg > best then best = avg end
		end
		scan.hasStats[k] = best > 0
		for _, f in ipairs(FACTIONS) do
			local v = scan.stats[f.id][k]
			if v and best > 0 then
				local rank = 1
				for _, g in ipairs(FACTIONS) do
					local o = scan.stats[g.id] and scan.stats[g.id][k]
					if o and o > v + best * 0.02 then rank = rank + 1 end     -- within 2% of the best counts as level
				end
				scan.stats[f.id][k .. "Rank"], scan.stats[f.id][k .. "Share"] = rank, v / best
			end
		end
	end
end

local function Ordinal(n) return ({ "1st", "2nd", "3rd", "4th", "5th" })[n] or tostring(n) end

local function ProfileSummary(fid)
	local st = scan and scan.stats[fid]
	if not st then return nil end
	local lead, low = {}, {}
	for _, row in ipairs(STAT_ROWS) do
		local r = st[row.key .. "Rank"]
		if scan.hasStats[row.key] and r then
			if r == 1 then lead[#lead + 1] = row.label:lower() end
			if r >= 4 then low[#low + 1] = row.label:lower() end
		end
	end
	local out = {}
	if #lead > 0 then out[#out + 1] = "Leads in " .. table.concat(lead, ", ") .. "." end
	if #low > 0 then out[#out + 1] = "Weakest in " .. table.concat(low, ", ") .. "." end
	if #out == 0 then return "Middle of the field in every stat." end
	return table.concat(out, " ")
end

--------------------------------------------------------------------------------
-- the text
--------------------------------------------------------------------------------
-- each faction: mechanics = { { name, text }, ... }, counter = text
local function Content(fid)
	if not scan then Scan() end
	local mech, counter = {}, nil

	if fid == "tympan" then
		local step, maxN, window = R("vb_fx_res_step", Opt("resonance_step", 0.12)), R("vb_fx_res_max", Opt("resonance_max", 4)), R("vb_fx_res_window", 1.5)
		if step <= 0 or maxN <= 0 then
			mech[#mech + 1] = { "RESONANCE", "Switched off in this game." }
		else
			mech[#mech + 1] = { "RESONANCE", sformat("Every OTHER Tympan unit that hit the same target in the last %s s adds +%s to a Tympan hit, up to %d others (+%s). A lone unit gets no bonus: the Conclave is built to focus fire.",
				Num(window), Pct(step), maxN, Pct(step * maxN)) }
		end
		if R("vb_fx_hear_on", Opt("hear_cloak", 1) ~= 0 and 1 or 0) == 0 then
			mech[#mech + 1] = { "EARS", "Switched off in this game." }
		elseif #scan.ears > 0 then
			local names = {}
			for _, e in ipairs(scan.ears) do names[#names + 1] = e.name end
			mech[#mech + 1] = { "EARS", sformat("%s listen (%s elmos). An enemy cloaked commander or constructor inside that range is decloaked and cannot cloak again for %s s. Ears also wake buried Tier 2 defences.",
				Join(names, 4), Range(scan.ears.rangeMin, scan.ears.rangeMax), Num(R("vb_fx_hear_lockout", 5))) }
		end
		counter = sformat("The bonus is gone %s s after the first hitters stop: kill or pull back the front units and the stack drops. Keep cloaked units away from Tympan ears.", Num(window))

	elseif fid == "miasma" then
		local scale, stacks, scent = R("vb_fx_poison_scale", Opt("poison_scale", 1.0)), R("vb_fx_poison_stacks", 5), R("vb_fx_scent_secs", Opt("scent_secs", 10))
		if scale <= 0 then
			mech[#mech + 1] = { "POISON", "Switched off in this game." }
		else
			local p = scan.poison
			mech[#mech + 1] = { "POISON", sformat("Every hit adds a poison stack: %s damage per second for most weapons (up to %s on the largest), up to %d stacks on one unit%s. The stacks last %s s after the LAST hit.",
				Range(p.q1 and p.q1 * scale, p.q3 and p.q3 * scale, Round), p.dpsMax and Round(p.dpsMax * scale) or "?", stacks, scale ~= 1 and sformat(", damage x%s in this game", Num(scale)) or "",
				Range(p.secsMin, p.secsMax)) }
		end
		if scent > 0 then
			mech[#mech + 1] = { "SCENT", sformat("A unit hit by a Miasma weapon stays visible to the Bloom through the fog for %s s: what it hits cannot hide.", Num(scent)) }
		else
			mech[#mech + 1] = { "SCENT", "Switched off in this game." }
		end
		counter = "Poison only runs while the timer is alive: pull poisoned units back out of reach and it fades. Do not count on fog or distance to hide, a scented unit is tracked."

	elseif fid == "haptic" then
		local bonus, near, grip, kscale, reach = R("vb_fx_touch_bonus", Opt("touch_bonus", 0.75)), R("vb_fx_touch_near", Opt("touch_near", 80)),
			R("vb_fx_grip_bonus", Opt("grip_bonus", 0.25)), R("vb_fx_kami_scale", Opt("kami_scale", 1.0)), R("vb_fx_touch_reach", 70)
		if bonus <= 0 then
			mech[#mech + 1] = { "CLOSENESS", "Switched off in this game." }
		else
			mech[#mech + 1] = { "CLOSENESS", sformat("Haptic weapons deal up to +%s damage at point-blank range (%d elmos or less between the two units' surfaces), fading in a straight line to nothing at the weapon's maximum range. Short sight, short reach: close the gap.",
				Pct(bonus), floor(near)) }
		end
		if #scan.kami > 0 and kscale > 0 then
			local names, dmin, dmax, gmin, gmax = {}, nil, nil, nil, nil
			for _, k in ipairs(scan.kami) do
				names[#names + 1] = k.name
				dmin = min(dmin or k.dmg, k.dmg); dmax = max(dmax or k.dmg, k.dmg)
				if k.grip then gmin = min(gmin or k.grip, k.grip); gmax = max(gmax or k.grip, k.grip) end
			end
			mech[#mech + 1] = { "BURSTS ON TOUCH", sformat("%s burst the moment an enemy is within %d elmos: the touched enemy takes %s, others in the blast take part of it (60%% in the middle, 15%% at the edge), and the unit dies. Shot down first, it only pops small.",
				Join(names, 3), floor(reach), Range(dmin * kscale, dmax * kscale)) }
			if grip > 0 then
				mech[#mech + 1] = { "GRIP", sformat("Whatever a burst reaches is gripped for %s s: Haptic touch weapons deal +%s more to it, on top of the closeness bonus.", Range(gmin, gmax), Pct(grip)) }
			end
		end
		if scan.branch.nMax then
			mech[#mech + 1] = { "ARC", sformat("Arc weapons branch to %s more enemies within %s elmos of the first target, each for %s of the damage.",
				Range(scan.branch.nMin, scan.branch.nMax), Range(scan.branch.rangeMin, scan.branch.rangeMax), Range(scan.branch.pctMin and scan.branch.pctMin * 100, scan.branch.pctMax and scan.branch.pctMax * 100, function(v) return sformat("%d%%", floor(v + 0.5)) end)) }
		end
		counter = "Fight them at range: the further away, the smaller the closeness bonus. Shoot bursters before they touch (they only pop small) and do not clump, bursts and arcs hit everything near the first target."

	else                                                         -- choir, maw: no scripted rule
		local f = FACTIONS[FAC_INDEX[fid]]
		local prof = ProfileSummary(fid)
		mech[#mech + 1] = { "NO SPECIAL RULE", sformat("The %s has no scripted trick. It wins or loses on its numbers (see the profile). %s", f.name, prof or "") }
	end
	return mech, counter
end

local function SharedRules()
	local out = {}
	local split, growth = R("vb_split_xp", Opt("split_xp", 0.14)), R("vb_max_growth", Opt("max_growth", 1.0))
	out[#out + 1] = { "GROWTH", sformat("Units that fight gain experience, grow up to +%s in size and split in two at %s experience.", Pct(growth), Num(split)) }
	local mush = tostring(MO.mush_enabled)
	if mush == "0" or mush == "false" then
		out[#out + 1] = { "MUSHROOMS", "Off in this game: dead units leave nothing behind." }
	else
		local secs, div = Opt("mush_grow_secs", 150), Opt("mush_health_div", 15)
		out[#out + 1] = { "MUSHROOMS", sformat("A dead unit shrinks into gray matter that sprouts mushrooms: reclaimable energy. They are about 96%% grown after %d s and hold up to the dead unit's health divided by %s.", floor(secs * 2), Num(div)) }
	end
	local flv = R("vb_forge_level", 0)
	local fnote = ({ [0] = " Custom units are disabled in this game.", [1] = " The unit forge opens with your first factory.", [2] = " The unit forge opens at Tier 2.", [3] = " The unit forge opens at Tier 3." })[flv] or ""
	out[#out + 1] = { "TIERS", "Upgrade a factory with its Upgrade button to reach Tier 2, then Tier 3." .. fnote }
	if R("vb_fx_burrow_on", Opt("vb_burrow", 1) ~= 0 and 1 or 0) ~= 0 and #scan.burrow > 0 then
		local names = {}
		for _, b in ipairs(scan.burrow) do names[#names + 1] = b.name end
		out[#out + 1] = { "BURROWING TOWERS", sformat("%s sink underground, hidden. They rise when an enemy worth %s metal or more comes within %s elmos, when hit, or when a Tympan ear hears them.%s",
			Join(names, 5), Range(scan.burrow.costMin, scan.burrow.costMax), Range(scan.burrow.triggerMin, scan.burrow.triggerMax),
			R("vb_fx_burrow_pinned", 0) ~= 0 and " This game they start raised." or " The Stay up button keeps one raised.") }
	end
	local ce = R("vb_commander_ends", Opt("commander_ends", 1) ~= 0 and 1 or 0) ~= 0
	out[#out + 1] = { "COMMANDER", ce and "Losing your commander eliminates you." or "Losing your commander does not end the game; the team lives while it has units." }
	return out
end

--------------------------------------------------------------------------------
-- text drawing helpers
--------------------------------------------------------------------------------
local function W(str, size)
	if VBFont then return VBFont.Width(str, size) end
	return #str * size * 0.55
end
local function T(str, x, y, size, opts, r, g, b, a)
	if VBFont then VBFont.Text(str, x, y, size, opts or "o", r, g, b, a)
	else glColor(r or 1, g or 1, b or 1, a or 1); glText(str, x, y, size, opts or "o") end
end
local function Wrap(text, size, maxW)
	local lines, line = {}, ""
	for word in tostring(text):gmatch("%S+") do
		local try = line == "" and word or (line .. " " .. word)
		if W(try, size) > maxW and line ~= "" then lines[#lines + 1] = line; line = word else line = try end
	end
	if line ~= "" then lines[#lines + 1] = line end
	return lines
end

--------------------------------------------------------------------------------
-- state
--------------------------------------------------------------------------------
local vsx, vsy = Spring.GetViewGeometry()
local open = false
local tab = 1
local mx, my = -1, -1
local ops, hot, panel = {}, {}, nil           -- draw list, clickable rectangles, panel rectangle
local keyEsc, keyLeft, keyRight = 27, 276, 275
local myFaction                               -- faction id of my team, once known
local autoDone = false
local hint = { unit = nil, defID = nil, t = 0, lines = nil, title = nil, col = nil }
local hintCache = {}

local function MyFaction()
	if myFaction then return myFaction end
	local side = select(5, Spring.GetTeamInfo(Spring.GetMyTeamID(), false))
	if type(side) == "string" and side ~= "" and FAC_INDEX[side:lower()] then myFaction = side:lower() return myFaction end
	for _, u in ipairs(Spring.GetTeamUnits and Spring.GetTeamUnits(Spring.GetMyTeamID()) or {}) do
		local ud = UnitDefs[Spring.GetUnitDefID(u)]
		local fac = ud and ud.customParams and ud.customParams.faction
		if fac and FAC_INDEX[fac] then myFaction = fac return fac end
	end
	return nil
end

--------------------------------------------------------------------------------
-- layout: builds the draw list for the current tab at font scale fs
--------------------------------------------------------------------------------
local function Layout(fs)
	local sc = max(0.75, min(1.6, vsy / 1080))
	local pw, ph = min(vsx * 0.94, 1060 * sc), min(vsy * 0.84, 780 * sc)
	local x1 = floor((vsx - pw) / 2)
	local y2 = floor(vsy - max(vsy * 0.075, 60 * sc))
	local y1 = y2 - floor(ph)
	local x2 = x1 + floor(pw)
	local pad = 18 * sc
	local f = FACTIONS[tab]
	local col = f.col
	ops, hot = {}, {}
	local function rect(a, b, c, d, r, g, bb, al) ops[#ops + 1] = { "r", a, b, c, d, r, g, bb, al } end
	local function text(str, x, y, size, opts, r, g, b, a) ops[#ops + 1] = { "t", str, x, y, size, opts, r, g, b, a } end

	rect(x1, y1, x2, y2, 0.04, 0.03, 0.09, 0.94)
	rect(x1, y2 - 3, x2, y2, col[1], col[2], col[3], 0.9)
	rect(x1, y1, x2, y1 + 2, 0.55, 0.50, 0.85, 0.7)

	-- title + close
	text("FACTION GUIDE", x1 + pad, y2 - 34 * sc, 24 * sc * fs, "o", 0.95, 0.93, 1.0)
	local cs = 26 * sc
	local cx1, cy1 = x2 - pad - cs, y2 - pad - cs + 4 * sc
	rect(cx1, cy1, cx1 + cs, cy1 + cs, 0.30, 0.12, 0.16, 0.9)
	text("X", cx1 + cs / 2, cy1 + cs * 0.22, 16 * sc, "co", 1, 0.8, 0.8)
	hot[#hot + 1] = { cx1, cy1, cx1 + cs, cy1 + cs, "close" }

	-- tabs
	local ty2 = y2 - 52 * sc
	local th = 36 * sc
	local tw = (pw - pad * 2) / #FACTIONS
	local mine = MyFaction()
	for i, fac in ipairs(FACTIONS) do
		local a = x1 + pad + (i - 1) * tw
		local on = (i == tab)
		local c = fac.col
		rect(a + 2, ty2 - th, a + tw - 2, ty2, c[1] * (on and 0.32 or 0.12), c[2] * (on and 0.32 or 0.12), c[3] * (on and 0.32 or 0.12), 0.95)
		rect(a + 2, ty2 - 3, a + tw - 2, ty2, c[1], c[2], c[3], on and 1 or 0.5)
		text(fac.title, a + tw / 2, ty2 - th * 0.62, 13 * sc * fs, "co", c[1], c[2], c[3], on and 1 or 0.8)
		if mine == fac.id then text("YOU", a + tw / 2, ty2 - th - 12 * sc, 10 * sc * fs, "co", 0.8, 0.8, 0.9, 0.8) end
		hot[#hot + 1] = { a + 2, ty2 - th, a + tw - 2, ty2, "tab", i }
	end

	local top = ty2 - th - 22 * sc
	local bottomLimit = y1 + 40 * sc
	local gap = 22 * sc
	local colW1 = (pw - pad * 2 - gap) * 0.55
	local colW2 = (pw - pad * 2 - gap) - colW1
	local cx1l, cx1r = x1 + pad, x1 + pad + colW1 + gap
	local body, head, lh = 14 * sc * fs, 17 * sc * fs, 14 * sc * fs * 1.28
	local lowest = top

	local function block(x, y, w, name, textStr, r, g, b)
		text(name, x, y, head * 0.82, "o", r, g, b)
		y = y - lh * 1.15
		for _, line in ipairs(Wrap(textStr, body, w)) do
			text(line, x, y, body, "o", 0.88, 0.88, 0.95)
			y = y - lh
		end
		return y - lh * 0.5
	end

	-- left column: the faction's own rules
	local y = top
	text(f.title, cx1l, y, head * 1.25, "o", col[1], col[2], col[3]); text(f.organ, cx1l + W(f.title, head * 1.25) + 12 * sc, y + 1, body * 0.85, "o", 0.8, 0.8, 0.9, 0.8)
	y = y - lh * 1.9
	local mech, counter = Content(f.id)
	for _, m in ipairs(mech) do y = block(cx1l, y, colW1, m[1], m[2], col[1], col[2], col[3]) end
	if counter then
		y = y - lh * 0.3
		y = block(cx1l, y, colW1, "FACING THEM", counter, 0.95, 0.95, 1.0)
	end
	lowest = min(lowest, y)

	-- right column: the profile, then the shared rules
	local yr = top
	text("STAT PROFILE", cx1r, yr, head * 0.82, "o", 0.95, 0.93, 1.0)
	yr = yr - lh * 1.5
	local barX, barW = cx1r + W("Regeneration", body) + 14 * sc, colW2 - W("Regeneration", body) - 14 * sc - W("5th", body) - 10 * sc
	local st = scan and scan.stats[f.id]
	for _, row in ipairs(STAT_ROWS) do
		if scan.hasStats[row.key] and st and st[row.key .. "Share"] then
			text(row.label, cx1r, yr, body, "o", 0.85, 0.85, 0.93)
			rect(barX, yr - 2 * sc, barX + barW, yr + body * 0.75, 0.12, 0.11, 0.2, 0.9)
			rect(barX, yr - 2 * sc, barX + barW * st[row.key .. "Share"], yr + body * 0.75, col[1], col[2], col[3], 0.85)
			text(Ordinal(st[row.key .. "Rank"]), barX + barW + 10 * sc, yr, body, "o", 0.9, 0.9, 1.0)
			yr = yr - lh * 1.3
		end
	end
	for _, line in ipairs(Wrap(STAT_NOTE, body * 0.8, colW2)) do text(line, cx1r, yr, body * 0.8, "o", 0.65, 0.65, 0.78); yr = yr - lh * 0.95 end
	yr = yr - lh * 0.9
	text("IN EVERY GAME", cx1r, yr, head * 0.82, "o", 0.95, 0.93, 1.0)
	yr = yr - lh * 1.4
	for _, s in ipairs(SharedRules()) do yr = block(cx1r, yr, colW2, s[1], s[2], 0.62, 0.62, 0.85) end
	lowest = min(lowest, yr)

	-- footer
	local hintLabel = "Unit hints: " .. (cfg.hints and "ON" or "OFF")
	local hw = W(hintLabel, 12 * sc) + 22 * sc
	rect(x2 - pad - hw, y1 + 8 * sc, x2 - pad, y1 + 30 * sc, 0.14, 0.12, 0.26, 0.95)
	text(hintLabel, x2 - pad - hw / 2, y1 + 14 * sc, 12 * sc, "co", 0.85, 0.85, 1.0)
	hot[#hot + 1] = { x2 - pad - hw, y1 + 8 * sc, x2 - pad, y1 + 30 * sc, "hints" }
	text("Left / Right: switch faction     Esc: close     /vbfactions", x1 + pad, y1 + 14 * sc, 12 * sc, "o", 0.6, 0.6, 0.75)

	panel = { x1, y1, x2, y2 }
	return lowest >= bottomLimit
end

local function Build()
	local fit, last = false, 1.0
	for _, fs in ipairs({ 1.0, 0.92, 0.85, 0.78, 0.72, 0.66 }) do
		last = fs
		fit = Layout(fs)
		if fit then break end
	end                                                          -- the smallest size is kept even if it does not fit
	widget.vbFontScale, widget.vbFits = last, fit                -- for the smoke test
end

--------------------------------------------------------------------------------
-- open / close
--------------------------------------------------------------------------------
local function Open(id)
	if not scan then Scan() end
	local i = id and FAC_INDEX[id] or FAC_INDEX[MyFaction() or ""] or tab
	tab = i
	open = true
	hint.lines = nil
	Build()
end
local function Close() open = false; panel = nil end
local function Toggle() if open then Close() else Open() end end

--------------------------------------------------------------------------------
-- unit hints
--------------------------------------------------------------------------------
local function HintFor(defID)
	if hintCache[defID] ~= nil then return hintCache[defID] end
	local ud = UnitDefs[defID]
	local cp = ud and ud.customParams
	local res = false
	if cp and cp.faction and FAC_INDEX[cp.faction] then
		local lines = {}
		if cp.hear and R("vb_fx_hear_on", 1) ~= 0 then
			lines[#lines + 1] = sformat("Ears (%s elmos): decloaks enemy commanders and constructors, wakes buried towers.", cp.hear)
		end
		if cp.vb_kami_dmg then
			lines[#lines + 1] = sformat("Bursts on touch for %s, damages everything near and grips it for %s s.", Num((tonumber(cp.vb_kami_dmg) or 0) * R("vb_fx_kami_scale", 1)), cp.vb_kami_grip or "?")
		end
		if cp.burrow == "1" or cp.burrow == "true" then
			lines[#lines + 1] = sformat("Burrows: hidden until an enemy worth %s metal or more comes within %s elmos, or it is hit.", cp.burrow_mincost or "?", cp.burrow_trigger or "?")
		end
		local seen = {}
		for _, w in ipairs(ud.weapons or {}) do
			local wcp = w.weaponDef and WeaponDefs[w.weaponDef] and WeaponDefs[w.weaponDef].customParams
			if wcp then
				if wcp.vb_poison_dps and not seen.p then
					seen.p = true
					lines[#lines + 1] = sformat("Poison: +%s damage per second per hit (up to %d stacks), and the target is scented.", Num((tonumber(wcp.vb_poison_dps) or 0) * R("vb_fx_poison_scale", 1)), floor(R("vb_fx_poison_stacks", 5)))
				end
				if (wcp.vb_resonance == "1" or wcp.vb_resonance == "true") and not seen.r then
					seen.r = true
					lines[#lines + 1] = sformat("Resonance: +%s per other attacker on the same target (up to %d).", Pct(R("vb_fx_res_step", 0.12)), floor(R("vb_fx_res_max", 4)))
				end
				if (wcp.vb_touch == "1" or wcp.vb_touch == "true") and not seen.t then
					seen.t = true
					lines[#lines + 1] = sformat("Touch: up to +%s damage at point-blank, nothing at maximum range.", Pct(R("vb_fx_touch_bonus", 0.75)))
				end
				if wcp.vb_branch and not seen.b then
					seen.b = true
					lines[#lines + 1] = sformat("Arc: branches to %s more enemies nearby.", wcp.vb_branch)
				end
			end
		end
		if #lines > 0 then
			local f = FACTIONS[FAC_INDEX[cp.faction]]
			res = { title = (ud.humanName or ud.name or "?") .. "  -  " .. f.title, col = f.col, lines = lines }
		end
	end
	hintCache[defID] = res
	return res
end

local hintTimer, lastHintUnit, hintAcc = 0, nil, 0
local function UpdateHint(dt)
	if open or not cfg.hints then hint.lines = nil; hintTimer = 0; lastHintUnit = nil return end
	hintAcc = hintAcc + dt
	if hintAcc < 0.08 then return end
	local step = hintAcc; hintAcc = 0
	local kind, id = Spring.TraceScreenRay(mx, my)
	if kind ~= "unit" or not id then hint.lines = nil; hintTimer = 0; lastHintUnit = nil return end
	if id ~= lastHintUnit then lastHintUnit = id; hintTimer = 0; hint.lines = nil return end
	hintTimer = hintTimer + step
	if hintTimer < 0.5 or hint.lines then return end
	local defID = Spring.GetUnitDefID(id)                           -- nil for a radar blip: nothing is revealed
	local h = defID and HintFor(defID)
	if h then hint.lines, hint.title, hint.col = h.lines, h.title, h.col end
end

local function DrawHint()
	if not hint.lines or (Spring.IsGUIHidden and Spring.IsGUIHidden()) then return end
	local sc = max(0.75, min(1.6, vsy / 1080))
	local body = 13 * sc
	local lh = body * 1.3
	local maxW = min(vsx * 0.3, 380 * sc)
	local rows = {}
	for _, l in ipairs(hint.lines) do for _, ln in ipairs(Wrap(l, body, maxW)) do rows[#rows + 1] = ln end end
	local w = max(W(hint.title, body * 1.05), maxW) + 16 * sc
	local h = (#rows + 1.6) * lh + 10 * sc
	local x = min(mx + 18 * sc, vsx - w - 6)
	local y = max(my - 14 * sc, h + 6)
	glColor(0.04, 0.03, 0.09, 0.92); glRect(x, y - h, x + w, y)
	local c = hint.col or { 1, 1, 1 }
	glColor(c[1], c[2], c[3], 0.9); glRect(x, y - 2, x + w, y)
	T(hint.title, x + 8 * sc, y - lh - 2 * sc, body * 1.05, "o", c[1], c[2], c[3])
	local ry = y - lh * 2.4
	for _, ln in ipairs(rows) do T(ln, x + 8 * sc, ry, body, "o", 0.9, 0.9, 0.97); ry = ry - lh end
end

--------------------------------------------------------------------------------
-- callins
--------------------------------------------------------------------------------
function widget:Initialize()
	vsx, vsy = Spring.GetViewGeometry()
	if Spring.GetKeyCode then
		local ok, e, l, r = pcall(function() return Spring.GetKeyCode("escape"), Spring.GetKeyCode("left"), Spring.GetKeyCode("right") end)
		if ok then keyEsc, keyLeft, keyRight = e or keyEsc, l or keyLeft, r or keyRight end
	end
	WG.VBPrimer = { Toggle = Toggle, Open = Open, Close = Close, IsOpen = function() return open end }
	widget.vbOps = function() return ops, hot, panel end               -- for the smoke test
	widget.vbHintFor = HintFor
end

function widget:Shutdown() WG.VBPrimer = nil end

function widget:ViewResize(x, y)
	vsx, vsy = x, y
	if open then Build() end
end

function widget:TextCommand(cmd)
	local rest = cmd:match("^vbfactions%s*(.*)$")
	if not rest then return end
	rest = rest:lower()
	local sub, val = rest:match("^(hints)%s*(%a*)")
	if sub then
		if val == "on" or val == "1" then cfg.hints = true elseif val == "off" or val == "0" then cfg.hints = false else cfg.hints = not cfg.hints end
		hint.lines = nil
		Spring.Echo("[VB] Unit hints " .. (cfg.hints and "on" or "off") .. " (/vbfactions hints on|off)")
		if open then Build() end
		return true
	end
	if rest ~= "" and FAC_INDEX[rest] then Open(rest) return true end
	if rest ~= "" then Spring.Echo("[VB] /vbfactions [choir | maw | tympan | miasma | haptic]   /vbfactions hints on|off") return true end
	Toggle()
	return true
end

function widget:Update(dt)
	mx, my = Spring.GetMouseState()
	-- no automatic opening: the guide only appears when the player asks for it (FACTIONS in the top bar, /vbfactions)
	UpdateHint(dt or 0)
end

function widget:IsAbove(x, y)
	return open and panel and x >= panel[1] and x <= panel[3] and y >= panel[2] and y <= panel[4] or false
end

function widget:MousePress(x, y, button)
	if not open or not panel then return false end
	if x < panel[1] or x > panel[3] or y < panel[2] or y > panel[4] then Close() return true end    -- a click outside closes it
	if button == 1 then
		for _, h in ipairs(hot) do
			if x >= h[1] and x <= h[3] and y >= h[2] and y <= h[4] then
				if h[5] == "close" then Close()
				elseif h[5] == "tab" then tab = h[6]; Build()
				elseif h[5] == "hints" then cfg.hints = not cfg.hints; hint.lines = nil; Build() end
				return true
			end
		end
	end
	return true
end

function widget:KeyPress(key, mods, isRepeat)
	if not open then return false end
	if key == keyEsc then Close() return true end
	if key == keyLeft then tab = (tab - 2) % #FACTIONS + 1; Build() return true end
	if key == keyRight then tab = tab % #FACTIONS + 1; Build() return true end
	return false
end

function widget:DrawScreen()
	if Spring.IsGUIHidden and Spring.IsGUIHidden() then return end
	if not open then DrawHint() glColor(1, 1, 1, 1) return end
	for _, o in ipairs(ops) do
		if o[1] == "r" then glColor(o[6], o[7], o[8], o[9]); glRect(o[2], o[3], o[4], o[5])
		else T(o[2], o[3], o[4], o[5], o[6], o[7], o[8], o[9], o[10]) end
	end
	-- the tab or button under the mouse
	for _, h in ipairs(hot) do
		if mx >= h[1] and mx <= h[3] and my >= h[2] and my <= h[4] then
			glColor(1, 1, 1, 0.10); glRect(h[1], h[2], h[3], h[4]) break
		end
	end
	glColor(1, 1, 1, 1)
end
