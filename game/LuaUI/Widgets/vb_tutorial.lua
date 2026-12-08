function widget:GetInfo()
	return { name = "Voidborn Tutorial", desc = "Guided first game: one hint at a time (commander, metal, energy, factory, units, mushrooms, experience, Tier 2, the forge). Started by the TUTORIAL button of the menu bar, or by /vbtutorial",
		author = "Voidborn", date = "2026", license = "GPL", layer = 62, enabled = true }
end

-- How it works
--   * WG.VBTutorialWanted is raised by the TUTORIAL button / /vbtutorial before the game starts (the faction menu no longer
--     has a tutorial card); this widget then starts when the game starts.  /vbtutorial starts it later, /vbtutorial off
--     stops it, /vbtutorial restart begins again.
--   * The TUTORIAL button of the dashboard's menu bar (vb_dashboard.lua) calls WG.VBTutorial.Toggle(): start it, or stop it
--     when it is running.  The dashboard also publishes WG.VBMenuBarBottom (the lower edge of its menu bar, in pixels); the
--     panel sits just below the menu bar so the two never cover each other.
--   * It never touches the simulation: it only LOOKS at the player's own units once every half second and moves on when
--     the thing it asked for exists.  Steps are matched by customParams.kind (mex, solar, fac, raider ...), so the
--     same script works for all five factions, and the key hints come from WG.VBHotkeys (vb_hotkeys.lua), so they stay
--     right when the player changes the keys.  Because it looks at what exists, a player who runs ahead is not held back:
--     finished steps tick over by themselves.
--   * Every step has a "Skip step" / "Next" button, and the whole thing can be left at any time ("Exit tutorial").
--
--   game/LuaUI/Widgets/vb_tutorial.lua

local glColor, glRect, glText = gl.Color, gl.Rect, gl.Text
local min, max, floor, sin = math.min, math.max, math.floor, math.sin
local spGetMyTeamID, spGetGameFrame = Spring.GetMyTeamID, Spring.GetGameFrame

local okF, VBFont = pcall(VFS.Include, "LuaUI/Headers/vb_font.h.lua")
if not okF or type(VBFont) ~= "table" or not VBFont.Text or not VBFont.Width then VBFont = nil end

local GREEN = { 0.40, 0.92, 0.55 }
local CMD_UPGRADE = 34920

local vsx, vsy = Spring.GetViewGeometry()
local active, started = false, false
local step, note, flash, clock = 1, nil, 0, 0
local acc = 0
local mx, my = -1, -1
local lay                                        -- the current layout { x1, y1, x2, y2, next = rect, exit = rect, ... }

--------------------------------------------------------------------------------
-- small helpers
--------------------------------------------------------------------------------
local function Txt(str, x, y, size, opts, r, g, b, a)
	if VBFont then VBFont.Text(str, x, y, size, opts or "o", r or 1, g or 1, b or 1, a or 1)
	else glColor(r or 1, g or 1, b or 1, a or 1); glText(str, x, y, size, opts or "o") end
end
local function Width(str, size)
	if VBFont then return VBFont.Width(str, size) end
	return gl.GetTextWidth(str) * size
end
local function Wrap(text, size, maxw)
	local lines, cur = {}, ""
	for word in tostring(text):gmatch("%S+") do
		local try = (cur == "") and word or (cur .. " " .. word)
		if cur ~= "" and Width(try, size) > maxw then lines[#lines + 1] = cur; cur = word else cur = try end
	end
	if cur ~= "" then lines[#lines + 1] = cur end
	return lines
end
local function Hit(r, x, y) return r and x >= r.x1 and x <= r.x2 and y >= r.y1 and y <= r.y2 end

local kindOf = {}
local function Kind(defID)
	local k = kindOf[defID]
	if k == nil then
		local ud = defID and UnitDefs[defID]
		k = ud and ud.customParams and ud.customParams.kind or false
		kindOf[defID] = k
	end
	return k or nil
end
local function IsCommander(defID)
	local ud = defID and UnitDefs[defID]
	return ud and ud.customParams and ud.customParams.iscommander == "true" or false
end

-- the faction of the player, read from the commander
local myFaction
local function Faction()
	if myFaction then return myFaction end
	for _, uid in ipairs(Spring.GetTeamUnits(spGetMyTeamID()) or {}) do
		local ud = UnitDefs[Spring.GetUnitDefID(uid)]
		if ud and ud.customParams and ud.customParams.faction then myFaction = ud.customParams.faction break end
	end
	return myFaction
end

-- the unit definition of this faction with a given kind (the lowest id, so the answer never changes)
local defCache = {}
local function DefOf(kind)
	local f = Faction()
	if not f then return nil end
	local key = f .. ":" .. kind
	if defCache[key] == nil then
		local best
		for id, ud in pairs(UnitDefs) do
			local cp = ud.customParams
			if cp and cp.faction == f and cp.kind == kind and (not best or id < best) then best = id end
		end
		defCache[key] = best or false
	end
	return defCache[key] and UnitDefs[defCache[key]] or nil
end
local function NameOf(kind)
	local ud = DefOf(kind)
	return ud and (ud.humanName or ud.name) or nil
end
-- "metal extractor (Root Drill)"
local function Named(what, kind)
	local n = NameOf(kind)
	return n and (what .. " (" .. n .. ")") or what
end

local function KeyFor(tbl, kind)
	local hk = WG.VBHotkeys and WG.VBHotkeys[tbl]
	if type(hk) == "table" then
		for letter, k in pairs(hk) do if k == kind then return string.upper(letter) end end
	end
end
local function KeyForOrder(action)
	return KeyFor("orders", action)
end

local function Opt(name) return (Spring.GetModOptions() or {})[name] end

--------------------------------------------------------------------------------
-- looking at the player's units
--------------------------------------------------------------------------------
local ARMY = { scout = true, raider = true, assault = true, art = true, heavy = true, support = true, con = true }

-- counts of the player's finished units and of units under construction, by kind
local function Scan()
	local fin, bld = {}, {}
	local list = Spring.GetTeamUnits(spGetMyTeamID()) or {}
	for i = 1, #list do
		local uid = list[i]
		local k = Kind(Spring.GetUnitDefID(uid))
		if k then
			if Spring.GetUnitIsBeingBuilt(uid) then bld[k] = (bld[k] or 0) + 1 else fin[k] = (fin[k] or 0) + 1 end
		end
	end
	return fin, bld
end

local function CommanderSelected()
	for _, uid in ipairs(Spring.GetSelectedUnits() or {}) do
		if IsCommander(Spring.GetUnitDefID(uid)) then return true end
	end
	return false
end

local function FindCommander()
	for _, uid in ipairs(Spring.GetTeamUnits(spGetMyTeamID()) or {}) do
		if IsCommander(Spring.GetUnitDefID(uid)) then return uid end
	end
end

local function AnyArmy(fin, bld)
	for k in pairs(ARMY) do if (fin[k] or 0) > 0 or (bld[k] or 0) > 0 then return true end end
	return false
end

local function UpgradeCost()
	local ud = DefOf("fac")
	local cp = ud and ud.customParams
	if not cp or not cp.upgrade_to then return nil end
	return tonumber(cp.upgrade_metal), tonumber(cp.upgrade_energy), tonumber(cp.upgrade_seconds)
end

-- is a factory upgrade under way, or already finished?
local function UpgradeStarted(fin, bld)
	if (fin.fac2 or 0) > 0 or (bld.fac2 or 0) > 0 then return true end
	local team = spGetMyTeamID()
	local list = Spring.GetTeamRulesParam(team, "vbu_list")
	if type(list) == "string" and list ~= "" then return true end
	local t2 = Spring.GetTeamRulesParam(team, "vb_t2")
	return type(t2) == "number" and t2 >= 1
end

--------------------------------------------------------------------------------
-- the steps.  text(): what to say.  done(fin, bld): has the player done it?  info = true: only a Next button.
-- noteFn(fin, bld): an extra line under the text while the step is open.
--------------------------------------------------------------------------------
local STEPS = {
	{ title = "Meet your Commander",
	  text = function()
		return "The big unit in the middle of your start area is your Commander" .. (NameOf("com") and (" (the " .. NameOf("com") .. ")") or "") ..
			". It builds your base and can fight. Click it to select it - the green ring shows where it is."
	  end,
	  done = function(fin, bld) return CommanderSelected() or (fin.mex or bld.mex or fin.solar or bld.solar or fin.fac or bld.fac) ~= nil end },

	{ title = "Metal",
	  text = function()
		local k = KeyFor("build", "mex")
		return "Metal pays for everything you build. With the Commander selected, " ..
			(k and ("press " .. k .. " or click the ") or "click the ") .. Named("metal extractor", "mex") ..
			" tile in the build menu, then click a metal spot. The map switches to the metal view so the spots are easy to see. " ..
			"A right-click on a metal spot also queues an extractor."
	  end,
	  done = function(fin, bld) return (fin.mex or bld.mex) ~= nil end },

	{ title = "Energy",
	  text = function()
		local k = KeyFor("build", "solar")
		return "Units cost energy as well. " .. (k and ("Press " .. k .. " or click the ") or "Click the ") .. Named("energy generator", "solar") ..
			" tile and place one next to your Commander. Generators are cheap - build more as you grow. You will also eat mushrooms for energy soon."
	  end,
	  done = function(fin, bld) return (fin.solar or bld.solar) ~= nil end },

	{ title = "A factory",
	  text = function()
		local k = KeyFor("build", "fac")
		return "Factories turn metal and energy into units. " .. (k and ("Press " .. k .. " or click the ") or "Click the ") .. Named("factory", "fac") ..
			" tile and place it near your Commander. Keep the Commander close until the build bar is full."
	  end,
	  done = function(fin, bld) return (fin.fac or fin.fac2) ~= nil end,
	  noteFn = function(fin, bld) if (bld.fac or 0) > 0 then return "Your factory is under construction - wait for it to finish." end end },

	{ title = "Your first units",
	  text = function()
		local k = KeyFor("factory", "raider")
		return "Select the finished factory, then " .. (k and ("press " .. k .. " or click the ") or "click the ") .. Named("raider", "raider") ..
			" tile to queue one. Raiders are cheap and fast: good for scouting and for picking off stragglers. New units appear next to the factory."
	  end,
	  done = function(fin, bld) return AnyArmy(fin, bld) end },

	{ title = "Mushrooms are free energy", info = true,
	  text = function()
		local e = KeyForOrder("reclaim")
		return "When a unit dies it leaves gray matter that sprouts mushrooms, and the longer they grow, the more energy they hold. " ..
			"Select the Commander or a constructor and right-click a patch to eat it (hold Shift to queue several)" ..
			(e and (", or press " .. e .. " and drag a circle to take a whole field") or "") ..
			". Anyone can eat them, so a fight leaves energy on the ground for whoever holds the field."
	  end },

	{ title = "Experience and splitting", info = true,
	  text = function()
		local xp = tonumber(Opt("split_xp")) or 0.25
		return "Units that fight gain experience and visibly grow. At experience " .. tostring(xp) ..
			" a unit splits in two. Keep your veterans alive and pull back the hurt ones: a grown unit is worth more than a fresh one."
	  end },

	{ title = "Tier 2",
	  text = function()
		local m, e, s = UpgradeCost()
		local cost = (m and e) and (" It costs " .. m .. " metal and " .. e .. " energy" .. (s and (" over " .. s .. " seconds") or "") ..
			" and stalls if you cannot pay, so grow your economy first.") or ""
		return "Select your factory and press its \"Upgrade T2\" order button. Tier 2 unlocks stronger units and the unit forge." .. cost
	  end,
	  done = function(fin, bld) return UpgradeStarted(fin, bld) end,
	  noteFn = function()
		local m, e = UpgradeCost()
		if not (m and e) then return nil end
		local cm = Spring.GetTeamResources(spGetMyTeamID(), "metal")
		local ce = Spring.GetTeamResources(spGetMyTeamID(), "energy")
		if cm and ce and (cm < m or ce < e) then
			return "In stock now: " .. floor(cm) .. " metal, " .. floor(ce) .. " energy. More extractors and generators will get you there. You may also skip this step."
		end
	  end },

	{ title = "The unit forge", info = true,
	  text = function()
		local lv = tostring(Opt("vb_forge_unlock") or "never")
		local when = ({ never = "Custom units are disabled in this game.", t1 = "It unlocks when your first factory is finished.", t2 = "It unlocks when your factory reaches Tier 2.", t3 = "It unlocks when your factory reaches Tier 3." })[lv] or "Custom units are disabled in this game."
		return "The [+] tile at the end of the build menu (or /vbforge) opens the unit forge: pick a base unit, shape its weapons and numbers, then build it like any other unit. " .. when
	  end },

	{ title = "You are ready", info = true, final = true,
	  text = function()
		local o = Opt("commander_ends")
		local cend = not (o == "0" or o == 0 or o == false)
		return (cend and "A team that loses its Commander is eliminated - guard yours and hunt theirs. "
			or "A team is out when it has no units left - destroy every enemy unit and building to win. ") ..
			"Press F11 to see all widgets, and type /vbtutorial to run this tutorial again. Good luck!"
	  end },
}

--------------------------------------------------------------------------------
-- progress
--------------------------------------------------------------------------------
local function Finish()
	active = false
	WG.VBTutorialWanted = false
	Spring.Echo("[VB] Tutorial finished.")
end

local function Advance(byPlayer)
	step = step + 1
	note = nil
	if byPlayer then flash = 1.6 end
	if step > #STEPS then Finish() end
end

-- look at the world and move on while the current step is already done (so a player who runs ahead is not held back)
local function CheckSteps()
	if not active then return end
	local fin, bld = Scan()
	local guard = 0
	while active and STEPS[step] and not STEPS[step].info and guard < #STEPS do
		guard = guard + 1
		local st = STEPS[step]
		if st.done(fin, bld) then
			Advance(true)
		else
			note = st.noteFn and st.noteFn(fin, bld) or nil
			return
		end
	end
	if active and STEPS[step] then note = nil end
end

local function Start()
	if (Spring.GetSpectatingState()) then return end
	active, started = true, true
	step, note, flash, myFaction = 1, nil, 0, nil
	WG.VBTutorialWanted = true
	Spring.Echo("[VB] Tutorial started - /vbtutorial off stops it, /vbtutorial restart begins again.")
	CheckSteps()
end

local function Stop()
	active = false
	WG.VBTutorialWanted = false
	Spring.Echo("[VB] Tutorial stopped. /vbtutorial starts it again.")
end

--------------------------------------------------------------------------------
-- layout and drawing
--------------------------------------------------------------------------------
local function Layout()
	local st = STEPS[step]
	if not st then lay = nil return end
	local sc = max(0.75, min(1.7, vsy / 1080))
	local W = min(560 * sc, vsx * 0.42)
	local pad = 14 * sc
	local x1 = floor((vsx - W) / 2)
	-- the resource bar (vb_resbar.lua, two panels of 250 + gap, top right) must stay clear: on a narrow screen slide left
	local resLeft = vsx - 520 * max(0.75, min(1.8, vsy / 1080))
	if x1 + W > resLeft - 8 then x1 = max(8, floor(resLeft - 8 - W)) end
	local bar = WG.VBMenuBarBottom                    -- the dashboard's menu bar is at the very top: sit below it
	local y2 = bar and floor(bar - 8 * sc) or (vsy - floor(14 * sc))
	local bodySize, titleSize, smallSize = 15 * sc, 19 * sc, 12 * sc
	local body = Wrap(st.text(), bodySize, W - 2 * pad)
	local noteLines = note and Wrap(note, 13 * sc, W - 2 * pad) or {}

	local L = { x1 = x1, x2 = x1 + W, y2 = y2, sc = sc, pad = pad, body = body, noteLines = noteLines,
		bodySize = bodySize, titleSize = titleSize, smallSize = smallSize }
	local cy = y2 - pad
	L.headY = cy - smallSize; cy = cy - smallSize - 6 * sc
	L.barY2 = cy; L.barY1 = cy - 5 * sc; cy = L.barY1 - 10 * sc
	L.titleY = cy - titleSize; cy = cy - titleSize - 6 * sc
	L.bodyY = cy - bodySize; cy = cy - #body * bodySize * 1.28
	if #noteLines > 0 then
		cy = cy - 4 * sc
		L.noteY = cy - 13 * sc; cy = cy - #noteLines * 13 * sc * 1.25
	end
	cy = cy - 10 * sc
	local bh = 26 * sc
	local nextLabel = st.final and "Finish" or (st.info and "Next" or "Skip step")
	local nw = Width(nextLabel, 14 * sc) + 28 * sc
	local ew = Width("Exit tutorial", 12 * sc) + 24 * sc
	L.nextLabel = nextLabel
	L.next = { x1 = L.x2 - pad - nw, x2 = L.x2 - pad, y1 = cy - bh, y2 = cy }
	L.exit = { x1 = x1 + pad, x2 = x1 + pad + ew, y1 = cy - bh, y2 = cy }
	cy = cy - bh - pad
	L.y1 = cy
	lay = L
end

function widget:ViewResize(x, y) vsx, vsy = x, y end

function widget:IsAbove(x, y)
	return active and lay and x >= lay.x1 and x <= lay.x2 and y >= lay.y1 and y <= lay.y2 or false
end

function widget:MousePress(x, y, button)
	if not active or not lay then return false end
	if x < lay.x1 or x > lay.x2 or y < lay.y1 or y > lay.y2 then return false end
	if button == 1 then
		if Hit(lay.next, x, y) then
			if STEPS[step] and STEPS[step].final then Finish() else Advance(false); CheckSteps() end
		elseif Hit(lay.exit, x, y) then
			Stop()
		end
	end
	return true                                       -- the click is the panel's, not the map's
end

local function Button(r, label, size, on, r1, g1, b1)
	glColor(r1 * (on and 0.38 or 0.20), g1 * (on and 0.38 or 0.20), b1 * (on and 0.38 or 0.20), 0.95); glRect(r.x1, r.y1, r.x2, r.y2)
	glColor(r1, g1, b1, on and 1 or 0.65)
	glRect(r.x1, r.y2 - 1, r.x2, r.y2); glRect(r.x1, r.y1, r.x2, r.y1 + 1); glRect(r.x1, r.y1, r.x1 + 1, r.y2); glRect(r.x2 - 1, r.y1, r.x2, r.y2)
	Txt(label, (r.x1 + r.x2) / 2, (r.y1 + r.y2) / 2 - size * 0.32, size, "co", 0.95, 0.97, 0.95)
end

function widget:DrawScreen()
	if not active or (Spring.IsGUIHidden and Spring.IsGUIHidden()) then return end
	Layout()
	local L = lay
	if not L then return end
	local sc = L.sc
	-- panel
	glColor(0.03, 0.06, 0.04, 0.90); glRect(L.x1, L.y1, L.x2, L.y2)
	glColor(GREEN[1], GREEN[2], GREEN[3], 0.85)
	glRect(L.x1, L.y2 - 2, L.x2, L.y2); glRect(L.x1, L.y1, L.x2, L.y1 + 2); glRect(L.x1, L.y1, L.x1 + 2, L.y2); glRect(L.x2 - 2, L.y1, L.x2, L.y2)
	-- header and progress bar
	Txt("TUTORIAL   STEP " .. step .. " / " .. #STEPS, L.x1 + L.pad, L.headY, L.smallSize, "o", 0.62, 0.95, 0.72, 0.95)
	if flash > 0 then Txt("Step complete!", L.x2 - L.pad, L.headY, L.smallSize, "ro", 1, 0.96, 0.55, min(1, flash)) end
	local bw = L.x2 - L.x1 - 2 * L.pad
	glColor(0.15, 0.25, 0.18, 0.9); glRect(L.x1 + L.pad, L.barY1, L.x1 + L.pad + bw, L.barY2)
	glColor(GREEN[1], GREEN[2], GREEN[3], 0.95); glRect(L.x1 + L.pad, L.barY1, L.x1 + L.pad + bw * (step - 1) / #STEPS, L.barY2)
	-- title and text
	local st = STEPS[step]
	Txt(st.title, L.x1 + L.pad, L.titleY, L.titleSize, "o", GREEN[1], GREEN[2], GREEN[3])
	for i, line in ipairs(L.body) do Txt(line, L.x1 + L.pad, L.bodyY - (i - 1) * L.bodySize * 1.28, L.bodySize, "o", 0.92, 0.95, 0.93) end
	for i, line in ipairs(L.noteLines) do Txt(line, L.x1 + L.pad, L.noteY - (i - 1) * 13 * sc * 1.25, 13 * sc, "o", 1.0, 0.86, 0.45) end
	-- buttons
	Button(L.exit, "Exit tutorial", 12 * sc, Hit(L.exit, mx, my), 0.85, 0.55, 0.50)
	Button(L.next, L.nextLabel, 14 * sc, Hit(L.next, mx, my), GREEN[1], GREEN[2], GREEN[3])
	glColor(1, 1, 1, 1)
end

-- a pulsing ring on the ground around the Commander while the first step is open
function widget:DrawWorld()
	if not active or step ~= 1 then return end
	local cu = FindCommander()
	if not cu then return end
	local x, y, z = Spring.GetUnitPosition(cu)
	if not x then return end
	local gy = Spring.GetGroundHeight(x, z) or y
	gl.Color(GREEN[1], GREEN[2], GREEN[3], 0.55 + 0.35 * sin(clock * 4))
	gl.LineWidth(3)
	gl.DrawGroundCircle(x, gy, z, 150 + 18 * sin(clock * 3), 48)
	gl.LineWidth(1)
	gl.Color(1, 1, 1, 1)
end

--------------------------------------------------------------------------------
-- callins
--------------------------------------------------------------------------------
function widget:Update(dt)
	dt = dt or 0
	clock = clock + dt
	mx, my = Spring.GetMouseState()
	if flash > 0 then flash = flash - dt end
	if not started and WG.VBTutorialWanted and spGetGameFrame() > 0 then Start() end
	if active then
		acc = acc + dt
		if acc >= 0.5 then acc = 0; CheckSteps() end
	end
end

function widget:GameStart()
	if WG.VBTutorialWanted and not started then Start() end
end

-- start it, or stop it when it is running (the TUTORIAL button of the dashboard's menu bar)
local function Toggle()
	if active then Stop()
	elseif spGetGameFrame() == 0 then
		WG.VBTutorialWanted = true                    -- before the start: it begins with the game
		Spring.Echo("[VB] The tutorial starts with the game.")
	else Start() end
end

function widget:TextCommand(cmd)
	local arg = cmd:match("^vbtutorial%s*(%a*)")
	if not arg then return end
	arg = string.lower(arg)
	if arg == "off" or arg == "stop" then
		if active then Stop() else Spring.Echo("[VB] The tutorial is not running.") end
	elseif spGetGameFrame() == 0 then
		WG.VBTutorialWanted = true
		Spring.Echo("[VB] The tutorial starts with the game (pick a faction first).")
	else
		Start()                                       -- also restarts it ("restart") or brings it back after "off"
	end
	return true
end

function widget:Initialize()
	vsx, vsy = Spring.GetViewGeometry()
	WG.VBTutorial = { Start = Start, Stop = Stop, Toggle = Toggle, IsActive = function() return active end,
		IsWanted = function() return WG.VBTutorialWanted == true end, Step = function() return step end, Steps = STEPS }
	-- the widget was loaded (or reloaded) in a running game: carry on
	if WG.VBTutorialWanted and spGetGameFrame() > 0 and not (Spring.GetSpectatingState()) then Start() end
end

function widget:Shutdown()
	WG.VBTutorial = nil
end
