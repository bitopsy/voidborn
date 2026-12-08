-- Voidborn: generic LAB PRODUCTION animation.
--
-- Every lab / factory (anything with isFactory, so T1, T2 and all five factions) shows the same "loading" visual around the unit
-- it is producing right now.  It is drawn in the world with plain GL (no textures, effect files or unit scripts), is scaled by the
-- size of the unit being produced, and tinted with the lab's faction colour:
--
--   * a LOADING RING on the ground around the new unit: a faint full ring plus a bright arc that fills with the build progress
--   * a rotating dashed outer ring (the "machine is working" cue) that spins faster the further the build is
--   * a SCAN RING that glides up and down the unit, with a faint vertical cage of four corner beams
--   * motes of light rising off the ground inside the ring
--   * a HOLOGRAM of the unit being produced hovering above the lab, built up from its feet to its top with the progress
--   * a small billboard percentage above the unit
--   * a short flash ring when the unit is finished
--
-- Where the progress comes from: Voidborn labs do NOT make a nanoframe.  The production queue gadget (vb_dev_queue) builds the unit
-- invisibly and only creates it when it is finished, and publishes the state as the team rules param "vbq":
--     <id>|<units left>|<progress 0..1000>|<state b/s/w/h/p>|<lab unitID or 0>;...
-- so the animation is drawn on the LAB itself from that (state b = building, s = stalled: drawn red and slow).  If a lab ever builds a real
-- unit the engine way (Spring.GetUnitIsBuilding), the animation is drawn around that unit instead.
--
--   LuaUI/Widgets/vb_labfx.lua     (a WIDGET, drawing only).  /vblabfx toggles it.
--   Tune the look in the CONFIG block below.

function widget:GetInfo()
	return {
		name    = "Voidborn Lab FX",
		desc    = "Generic loading animation (progress ring, scan ring, motes, %) around the unit a lab is producing. /vblabfx toggles it.",
		author  = "added for the Voidborn mod",
		date    = "2026",
		license = "GPL",
		layer   = 5,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- CONFIG
--------------------------------------------------------------------------------

local MAX_LABS      = 30        -- at most this many labs are drawn per frame
local MAX_DISTANCE  = 3200      -- elmos from the camera; further away nothing is drawn
local FADE_IN       = 0.35      -- seconds for the visual to reach full strength when a unit starts
local ALPHA         = 1.0       -- global opacity multiplier (0.5 = twice as transparent)
local SHOW_PERCENT  = true      -- billboard percentage above the unit
local MOTES         = 14        -- light motes rising inside the ring
local FLASH_TIME    = 0.6       -- seconds of the "finished" flash ring

-- hologram of the unit being produced: it hovers above the lab, turns slowly and is built up from its feet to its top as the
-- progress advances (solid below the build line, a wireframe above it)
local MODEL_PREVIEW = true
local MODEL_WIRE    = true      -- wireframe of the part that is not built yet
local MODEL_SPIN    = 28        -- degrees per second
local MODEL_GAP     = 16        -- elmos between the top of the lab and the feet of the hologram
local REVEAL        = "clip"    -- "clip": cut the model at the build line (solid below, wireframe above); "grow": stretch it up from its feet (no clip plane needed)
local RAW_DRAW      = false     -- gl.UnitShape rawDraw flag.  If the build-up does not cut the model (it shows whole), try true

-- customParams.faction (lower case) -> colour
local FACTION_COLOR = {
	choir   = { 0.85, 0.70, 1.00 },
	maw     = { 1.00, 0.45, 0.25 },
	tympan  = { 0.35, 0.70, 1.00 },
	miasma  = { 0.60, 1.00, 0.35 },
	haptic  = { 1.00, 0.85, 0.35 },
}
local DEFAULT_COLOR = { 0.30, 0.90, 0.40 }

--------------------------------------------------------------------------------

local spGetVisibleUnits     = Spring.GetVisibleUnits
local spGetUnitDefID        = Spring.GetUnitDefID
local spGetUnitIsBuilding   = Spring.GetUnitIsBuilding
local spGetUnitIsBeingBuilt = Spring.GetUnitIsBeingBuilt
local spGetUnitPosition     = Spring.GetUnitPosition
local spGetUnitRadius       = Spring.GetUnitRadius
local spGetUnitHeight       = Spring.GetUnitHeight
local spGetCameraPosition   = Spring.GetCameraPosition
local spIsSphereInView      = Spring.IsSphereInView
local spValidUnitID         = Spring.ValidUnitID
local spGetGroundHeight     = Spring.GetGroundHeight

local glColor, glVertex, glBeginEnd = gl.Color, gl.Vertex, gl.BeginEnd
local GL_LINES, GL_LINE_STRIP, GL_LINE_LOOP, GL_POINTS = GL.LINES, GL.LINE_STRIP, GL.LINE_LOOP, GL.POINTS

local sin, cos, sqrt, floor, min, max, pi = math.sin, math.cos, math.sqrt, math.floor, math.min, math.max, math.pi
local lower = string.lower
local TWO_PI = 2 * pi

local labs   = {}      -- unitDefID -> { col = {r,g,b} }
local state  = {}      -- labID -> { target, t0, last, prog, x, y, z, r, h }
local flashes = {}     -- list of { x, y, z, r, t0, col }
local enabled = true
local dbg, dbgT, modelErr = false, 0, false

function widget:Initialize()
	for defID, ud in pairs(UnitDefs) do
		if ud.isFactory then
			local cp = ud.customParams or {}
			labs[defID] = { col = FACTION_COLOR[lower(cp.faction or "")] or DEFAULT_COLOR }
		end
	end
	if next(labs) == nil then widgetHandler:RemoveWidget(widget) return end
	widgetHandler:AddAction("vblabfx", function()
		enabled = not enabled
		Spring.Echo("[VB] lab fx " .. (enabled and "on" or "off"))
	end, nil, "t")
	-- /vblabfxdebug prints, once a second, what each producing lab reports (entry id, unit def found, progress)
	widgetHandler:AddAction("vblabfxdebug", function()
		dbg = not dbg
		Spring.Echo("[VB] lab fx debug " .. (dbg and "on" or "off"))
	end, nil, "t")
end

function widget:Shutdown()
	widgetHandler:RemoveAction("vblabfxdebug")
	widgetHandler:RemoveAction("vblabfx")
end

--------------------------------------------------------------------------------
-- drawing helpers (all in world space, around a centre x, z at ground height gy)
--------------------------------------------------------------------------------

local function GroundY(x, z, fallback)
	local h = spGetGroundHeight(x, z)
	if h and h > fallback - 400 then return max(h, fallback - 40) end
	return fallback
end

-- arc of a ring that follows the terrain, a0 -> a1 radians, drawn as one line strip
local function Arc(cx, cz, gy, r, a0, a1, lift)
	local n = max(6, floor((a1 - a0) / TWO_PI * 64))
	glBeginEnd(GL_LINE_STRIP, function()
		for i = 0, n do
			local a = a0 + (a1 - a0) * i / n
			local x, z = cx + cos(a) * r, cz + sin(a) * r
			glVertex(x, GroundY(x, z, gy) + lift, z)
		end
	end)
end

-- horizontal ring at a fixed height (the scan ring)
local function FlatRing(cx, y, cz, r)
	glBeginEnd(GL_LINE_LOOP, function()
		for i = 0, 47 do
			local a = i / 48 * TWO_PI
			glVertex(cx + cos(a) * r, y, cz + sin(a) * r)
		end
	end)
end

-- dashed ring: segments of `dash` radians every `period` radians, rotated by `rot`
local function DashRing(cx, cz, gy, r, rot, dash, period, lift)
	local count = floor(TWO_PI / period)
	for i = 0, count - 1 do
		Arc(cx, cz, gy, r, rot + i * period, rot + i * period + dash, lift)
	end
end

--------------------------------------------------------------------------------

local function DrawLab(st, col, now, a)
	local cx, gy, cz = st.x, st.y, st.z
	local r, h = st.r, st.h
	local prog = min(max(st.prog, 0), 1)
	local R = st.R or max(r * 1.25, 24)               -- loading ring radius
	local t = now - st.t0

	-- 1) loading ring: faint full circle + bright arc filled to the progress
	gl.LineWidth(2)
	glColor(col[1], col[2], col[3], 0.22 * a)
	Arc(cx, cz, gy, R, 0, TWO_PI, 2)
	gl.LineWidth(4)
	glColor(col[1], col[2], col[3], 0.95 * a)
	if prog > 0.002 then Arc(cx, cz, gy, R, -pi / 2, -pi / 2 + TWO_PI * prog, 3) end
	-- bright head at the end of the arc
	local ha = -pi / 2 + TWO_PI * prog
	local hx, hz = cx + cos(ha) * R, cz + sin(ha) * R
	local hy = GroundY(hx, hz, gy) + 3
	gl.PointSize(9)
	glColor(1, 1, 1, 0.9 * a)
	glBeginEnd(GL_POINTS, function() glVertex(hx, hy, hz) end)
	-- a beam standing on the head, so the progress reads from far away
	gl.LineWidth(2)
	glColor(col[1], col[2], col[3], 0.55 * a)
	glBeginEnd(GL_LINES, function()
		glVertex(hx, hy, hz); glVertex(hx, hy + h * 0.55 + 12, hz)
	end)

	-- 2) rotating dashed outer ring, spins faster as the build advances
	local spin = t * (st.stalled and 0.25 or (0.8 + 1.6 * prog))
	gl.LineWidth(2)
	glColor(col[1], col[2], col[3], 0.55 * a)
	DashRing(cx, cz, gy, R * 1.18, spin, 0.28, 0.52, 2)
	glColor(1, 1, 1, 0.25 * a)
	DashRing(cx, cz, gy, R * 0.86, -spin * 1.3, 0.16, 0.42, 2)

	-- 3) scan ring gliding up and down the unit + the four corner beams of the cage
	local top = max(h, 16) * 1.1
	local u = 0.5 + 0.5 * sin(t * 2.2)
	local sy = gy + u * top
	gl.LineWidth(3)
	glColor(col[1], col[2], col[3], 0.85 * a)
	FlatRing(cx, sy, cz, r * 0.95 + 4)
	glColor(1, 1, 1, 0.35 * a)
	FlatRing(cx, sy + 1.5, cz, r * 0.95 + 4)
	gl.LineWidth(1)
	glColor(col[1], col[2], col[3], 0.25 * a)
	glBeginEnd(GL_LINES, function()
		for k = 0, 3 do
			local ang = pi / 4 + k * pi / 2
			local x, z = cx + cos(ang) * (r * 0.95 + 4), cz + sin(ang) * (r * 0.95 + 4)
			glVertex(x, gy, z); glVertex(x, gy + top, z)
		end
	end)

	-- 4) motes rising inside the ring
	gl.PointSize(4)
	glBeginEnd(GL_POINTS, function()
		for i = 1, MOTES do
			local seed = i * 12.9898
			local ang  = (seed * 7.31) % TWO_PI
			local rad  = ((seed * 3.17) % 1) * r * 0.9
			local f    = (t * (0.25 + ((seed * 1.7) % 1) * 0.35) + (seed % 1)) % 1
			local x, z = cx + cos(ang + t * 0.4) * rad, cz + sin(ang + t * 0.4) * rad
			glColor(col[1], col[2], col[3], sin(f * pi) * 0.9 * a)
			glVertex(x, gy + 2 + f * top, z)
		end
	end)

	-- 5) percentage floating above the unit
	if SHOW_PERCENT then
		gl.PushMatrix()
		gl.Translate(cx, gy + top + 14, cz)
		gl.Billboard()
		gl.Color(col[1], col[2], col[3], a)
		gl.Text(floor(prog * 100 + 0.5) .. "%", 0, 0, 14, "cdo")
		gl.PopMatrix()
	end
end

local function DrawFlash(f, now)
	local k = (now - f.t0) / FLASH_TIME
	if k >= 1 then return false end
	local r = f.r * (1.1 + 1.6 * k)
	gl.LineWidth(4 * (1 - k) + 1)
	glColor(1, 1, 1, 0.9 * (1 - k) * ALPHA)
	Arc(f.x, f.z, f.y, r, 0, TWO_PI, 3)
	glColor(f.col[1], f.col[2], f.col[3], 0.7 * (1 - k) * ALPHA)
	Arc(f.x, f.z, f.y, r * 0.8, 0, TWO_PI, 3)
	return true
end

--------------------------------------------------------------------------------

local glPush, glPop, glTranslate, glRotate, glScale = gl.PushMatrix, gl.PopMatrix, gl.Translate, gl.Rotate, gl.Scale

-- the unit hologram.  st carries the lab's position / size and the progress; returns the world height of the build line (or nil)
local function DrawModel(defID, team, st, now, col, a)
	local ud = UnitDefs[defID]
	if not ud or not gl.UnitShape then return end
	local unitR = max(ud.radius or 24, 8)
	local unitH = max(ud.height or unitR * 1.5, 8)
	-- the hologram always hovers above the LAB (lx..lh), even when the animation rings are drawn around a real nanoframe
	local lx, ly, lz = st.lx or st.x, st.ly or st.y, st.lz or st.z
	local lr, lh = st.lr or st.r, st.lh or st.h
	local scale = min(max(lr * 0.9 / unitR, 0.3), 1.3)
	local baseY = ly + lh + MODEL_GAP + sin(now * 1.6) * 2.5
	local prog  = min(max(st.prog, 0), 1)
	local level = baseY + prog * unitH * scale
	local spin  = now * MODEL_SPIN

	gl.DepthTest(true)
	gl.DepthMask(true)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.Texture(false)

	-- built part: everything below the build line
	if REVEAL == "grow" then
		-- no clip plane: the model grows up from its feet
		glPush()
		glTranslate(lx, baseY, lz)
		glRotate(spin, 0, 1, 0)
		glScale(scale, scale * max(prog, 0.04), scale)
		gl.Color(1, 1, 1, min(1, a))
		gl.UnitShape(defID, team, RAW_DRAW, false, false)
		glPop()
	elseif prog > 0.003 then
		gl.ClipPlane(1, 0, -1, 0, level)
		glPush()
		glTranslate(lx, baseY, lz)
		glRotate(spin, 0, 1, 0)
		glScale(scale, scale, scale)
		gl.Color(1, 1, 1, min(1, a))
		gl.UnitShape(defID, team, RAW_DRAW, false, false)
		glPop()
	end

	-- not built yet: a wireframe above the build line
	if REVEAL ~= "grow" and MODEL_WIRE and prog < 0.997 and gl.PolygonMode then
		gl.ClipPlane(1, 0, 1, 0, -level)
		gl.PolygonMode(GL.FRONT_AND_BACK, GL.LINE)
		gl.LineWidth(1)
		glPush()
		glTranslate(lx, baseY, lz)
		glRotate(spin, 0, 1, 0)
		glScale(scale, scale, scale)
		gl.Color(col[1], col[2], col[3], 0.45 * a)
		gl.UnitShape(defID, team, RAW_DRAW, false, false)
		glPop()
		gl.PolygonMode(GL.FRONT_AND_BACK, GL.FILL)
	end
	gl.ClipPlane(1, false)

	-- back to the additive state the other effects use, then the glowing build line itself
	gl.DepthMask(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE)
	gl.LineWidth(3)
	glColor(1, 1, 1, 0.8 * a)
	FlatRing(lx, level, lz, unitR * scale * 1.15)
	gl.LineWidth(1)
	glColor(col[1], col[2], col[3], 0.5 * a)
	FlatRing(lx, level, lz, unitR * scale * 1.45)
	-- a faint light column from the lab up to the hologram
	glColor(col[1], col[2], col[3], 0.18 * a)
	glBeginEnd(GL_LINES, function()
		for k = 0, 3 do
			local ang = k * pi / 2 + now * 0.5
			local x, z = lx + cos(ang) * unitR * scale * 0.9, lz + sin(ang) * unitR * scale * 0.9
			glVertex(x, ly + lh, z); glVertex(x, baseY, z)
		end
	end)
end

-- the queue, parsed from the team rules param every 0.1 s:  vbq[labUnitID] = { prog 0..1, stalled, tid }
local vbq, vbqT = {}, -1
local baseOf = {}     -- teamID -> { queue entry id -> unit def name } (team rules param vbqb, published by vb_dev_queue.lua)
local function RefreshQueue(now)
	if now - vbqT < 0.1 then return end
	vbqT = now
	vbq = {}
	baseOf = {}
	local spec, full = Spring.GetSpectatingState()
	local teams = (spec and full) and Spring.GetTeamList() or Spring.GetTeamList(Spring.GetMyAllyTeamID())
	for _, team in ipairs(teams or {}) do
		local bstr = Spring.GetTeamRulesParam(team, "vbqb")
		if type(bstr) == "string" and bstr ~= "" then
			local tb = {}
			baseOf[team] = tb
			for tid, base in bstr:gmatch("([^;=]+)=([^;=]+)") do tb[tid] = base end
		end
		local str = Spring.GetTeamRulesParam(team, "vbq")
		if type(str) == "string" and str ~= "" then
			for entry in str:gmatch("[^;]+") do
				local id, _, pr, stt, line = entry:match("^(.-)|(%-?%d+)|(%-?%d+)|(%a)|(%d+)$")
				line = tonumber(line)
				if line and line ~= 0 and (stt == "b" or stt == "s") then
					vbq[line] = { prog = (tonumber(pr) or 0) / 1000, stalled = (stt == "s"), tid = id, team = team }
				end
			end
		end
	end
end

local RED = { 1.0, 0.25, 0.2 }

function widget:DrawWorld()
	if not enabled then return end
	local now = os.clock()
	local units = spGetVisibleUnits(-1, nil, false)
	if not units then return end
	RefreshQueue(now)

	local camx, camy, camz = spGetCameraPosition()
	local maxD2 = MAX_DISTANCE * MAX_DISTANCE

	local started, drawn = false, 0
	local function Begin()
		started = true
		gl.Texture(false)
		gl.DepthTest(true)
		gl.DepthMask(false)
		gl.Blending(GL.SRC_ALPHA, GL.ONE)       -- additive: glows over anything
	end

	for i = 1, #units do
		local lab = units[i]
		local info = labs[spGetUnitDefID(lab)]
		if info and drawn < MAX_LABS then
			local q = vbq[lab]
			local st = state[lab]
			local key, prog, stalled, x, y, z, r, h, R, defID
			local fx, fy, fz, fr, fh      -- the lab itself (the hologram hovers above it)
			if q then
				-- queue production: drawn on the lab itself
				x, y, z = spGetUnitPosition(lab)
				if x then
					local lr = spGetUnitRadius(lab) or 40
					key, prog, stalled = q.tid, q.prog, q.stalled
					r, R = lr * 0.8, lr * 1.25 + 10
					h = spGetUnitHeight(lab) or lr * 1.5
					fx, fy, fz, fr, fh = x, y, z, lr * 0.8, h
				end
			else
				-- engine production (a real nanoframe): drawn around the new unit
				local tid = spGetUnitIsBuilding(lab)
				if tid and spValidUnitID(tid) then
					local beingBuilt, pg = spGetUnitIsBeingBuilt(tid)
					if beingBuilt then
						x, y, z = spGetUnitPosition(tid)
						if x then
							key, prog, stalled = tid, pg or 0, false
							r = spGetUnitRadius(tid) or 24
							h = spGetUnitHeight(tid) or r * 1.5
							defID = spGetUnitDefID(tid)
							-- the hologram hovers above the lab that builds it, not above the nanoframe
							fx, fy, fz = spGetUnitPosition(lab)
							fr = (spGetUnitRadius(lab) or 40) * 0.8
							fh = spGetUnitHeight(lab) or fr * 1.9
						end
					end
				end
			end

			if q then
				local nm = (baseOf[q.team] and baseOf[q.team][q.tid]) or q.tid
				local bd = UnitDefNames[nm] or (q.tid and UnitDefNames[q.tid:match("^d_(.+)$") or ""])
				defID = bd and bd.id
			end

			if key and x then
				local d2 = (x - camx) ^ 2 + (y - camy) ^ 2 + (z - camz) ^ 2
				if d2 < maxD2 and spIsSphereInView(x, y, z, (R or r) * 2 + 60) then
					if not st or now - st.last > 0.5 then
						st = { target = key, t0 = now }
						state[lab] = st
					elseif st.target ~= key then
						st.target = key
					end
					-- a unit just came out: the queue's progress fell back to ~0
					if q and st.prog and st.prog > 0.9 and prog < st.prog - 0.5 then
						flashes[#flashes + 1] = { x = x, y = y, z = z, r = R or r, t0 = now, col = info.col }
					end
					st.last, st.prog, st.stalled = now, prog, stalled
					st.x, st.y, st.z, st.r, st.h, st.R = x, y, z, r, h, R
					st.lx, st.ly, st.lz, st.lr, st.lh = fx or x, fy or y, fz or z, fr or r, fh or h
					st.col = stalled and RED or info.col
					if not started then Begin() end
					local a = min(1, (now - st.t0) / FADE_IN) * ALPHA
					if stalled then a = a * (0.55 + 0.35 * sin(now * 6)) end
					DrawLab(st, st.col, now, a)
					if dbg and now - dbgT > 1 then
						dbgT = now
						Spring.Echo(string.format("[VB labfx] lab %d  entry=%s  base=%s  def=%s  path=%s  prog=%.2f  stalled=%s",
							lab, tostring(q and q.tid), tostring(q and baseOf[q.team] and baseOf[q.team][q.tid]), tostring(defID and UnitDefs[defID].name), q and "queue" or "engine", prog or 0, tostring(stalled)))
					end
					if MODEL_PREVIEW and defID then
						local ok, err = pcall(DrawModel, defID, Spring.GetUnitTeam(lab), st, now, st.col, a)
						if not ok then
							-- put the GL state back and say what failed, once
							gl.ClipPlane(1, false)
							if gl.PolygonMode then gl.PolygonMode(GL.FRONT_AND_BACK, GL.FILL) end
							gl.DepthMask(false)
							gl.Blending(GL.SRC_ALPHA, GL.ONE)
							if not modelErr then modelErr = true; Spring.Echo("[VB labfx] hologram failed: " .. tostring(err)) end
						end
					end
					drawn = drawn + 1
				end
			elseif st then
				-- nothing in production any more: flash once if it was nearly finished
				if st.prog and st.prog > 0.9 and st.x and now - st.last < 1.0 then
					flashes[#flashes + 1] = { x = st.x, y = st.y, z = st.z, r = st.R or st.r, t0 = now, col = info.col }
				end
				state[lab] = nil
			end
		end
	end

	if #flashes > 0 then
		if not started then Begin() end
		for i = #flashes, 1, -1 do
			if not DrawFlash(flashes[i], now) then table.remove(flashes, i) end
		end
	end

	if started then
		gl.LineWidth(1)
		gl.PointSize(1)
		gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
		gl.DepthMask(false)
		gl.DepthTest(false)
		gl.Color(1, 1, 1, 1)
	end
end

function widget:UnitDestroyed(unitID)
	state[unitID] = nil
end
