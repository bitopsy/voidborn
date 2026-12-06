function widget:GetInfo()
	return {
		name      = "Voidborn Sensor Zones",
		desc      = "Radar (green) and jammer (red) reach overlays. Selected: full-surface tint with sonar rings, matrix code rain, grid and sweep (animation at half opacity). Radar/jammer buildings are not picked up by box/group selections. Unselected: soft diffuse tint. Chromatic-aberration bleeding edges. /vbszones toggles it.",
		author    = "Voidborn",
		date      = "2026",
		license   = "GPL",
		layer     = 0,
		enabled   = true,
	}
end

-- ---------------------------------------------------------------------------------------------
-- config
local RADAR_COLOUR  = { 0.15, 1.00, 0.35 }
local JAMMER_COLOUR = { 1.00, 0.12, 0.10 }
local HOVER         = 3        -- elmos above the ground
local MOVE_REBUILD  = 48       -- rebuild a mobile unit's mesh after it moved this far (capped to 10% of the radius, see Update)
local FADE_IN_SEL    = 0.7   -- seconds for the selected effects to fade IN when you select a sensor
local FADE_OUT_SEL   = 1.2   -- seconds for them to fade back out to the soft unselected look
local FADE_POWER     = 0.5   -- seconds for the whole overlay to fade when the sensor goes on / off
local MAX_REBUILDS  = 1        -- mesh rebuilds per Update frame (keeps frame time flat)
local SEL_ANIM_OPACITY = 0.5   -- opacity of the selected-state animation (rings, rain, grid, sweep, static); 1.0 = old look, 0.5 = twice as transparent
local KEEP_SENSORS_OUT = true  -- radar / jammer buildings are not picked up by box / group / select-all (click them to select)

-- ---------------------------------------------------------------------------------------------
-- callins
local spGetSelectedUnits  = Spring.GetSelectedUnits
local spGetUnitDefID      = Spring.GetUnitDefID
local spGetUnitPosition   = Spring.GetUnitPosition
local spGetUnitAllyTeam   = Spring.GetUnitAllyTeam
local spGetMyAllyTeamID   = Spring.GetMyAllyTeamID
local spGetIsBeingBuilt   = Spring.GetUnitIsBeingBuilt
local spGetSensorRadius   = Spring.GetUnitSensorRadius
local spGetTeamUnits      = Spring.GetTeamUnits
local spGetTeamList       = Spring.GetTeamList
local spGetSpectatingState= Spring.GetSpectatingState
local spGetGroundHeight   = Spring.GetGroundHeight
local spIsSphereInView    = Spring.IsSphereInView

local floor, max, min, cos, sin, pi = math.floor, math.max, math.min, math.cos, math.sin, math.pi

local enabled = true
local time    = 0
local zones   = {}            -- key -> zone  (key = unitID*2 + (jammer and 1 or 0))
local selSet  = {}            -- unitID -> true
local shader, uCenter, uRadius, uTime, uSel, uKind, uCol, uPow, uST
local checkTimer = 0

-- ---------------------------------------------------------------------------------------------
-- shader
local vsSrc = [[
	varying vec3 wp;
	void main() {
		wp = gl_Vertex.xyz;
		gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;
	}
]]

local fsSrc = [[
	uniform vec3  center;
	uniform vec3  col;
	uniform float radius;
	uniform float time;
	uniform float sel;     // 0 = not selected, 1 = selected (smoothly animated)
	uniform float kind;    // 0 = radar, 1 = jammer
	uniform float pw;      // 0 = sensor off (nothing drawn), 1 = working; fades between
	uniform float stime;   // seconds since the zone was selected (rings start at the centre when you select it)
	varying vec3 wp;

	const float PI = 3.14159265;

	float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

	float vnoise(vec2 p) {
		vec2 i = floor(p);
		vec2 f = fract(p);
		f = f * f * (3.0 - 2.0 * f);
		return mix(mix(hash(i),               hash(i + vec2(1.0, 0.0)), f.x),
		           mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
	}

	float band(float x, float c, float w) {
		float t = (x - c) / w;
		return exp(-t * t);
	}

	void main() {
		vec2  rel  = wp.xz - center.xz;
		float dist = length(rel);
		float d0   = dist / radius;
		if (d0 > 1.12) discard;
		float ang  = atan(rel.y, rel.x);

		// jammer edge glitches / wobbles, radar edge stays clean
		float glitch = hash(vec2(floor(ang * 48.0), floor(time * 14.0)));
		float d = d0 + kind * (sin(ang * 19.0 + time * 5.0) * 0.004
		                     + (glitch > 0.82 ? (glitch - 0.82) * 0.05 : 0.0));

		float inside = 1.0 - smoothstep(0.995, 1.005, d);
		float dc     = clamp(d, 0.0, 1.0);

		vec3 hot = mix(col, vec3(1.0), 0.45);

		// ---------- base surface tint ----------
		// unselected: faint, cloudy, denser toward the rim
		float cloud = vnoise(wp.xz * 0.006 + vec2(time * 0.03, -time * 0.02));
		float fillU = inside * (0.025 + 0.07 * pow(dc, 2.5)) * (0.7 + 0.6 * cloud);
		// selected: whole surface washed in colour
		float fillS = inside * (0.10 + 0.12 * dc * dc);
		float fill  = mix(fillU, fillS, sel);

		// ---------- selected-only effects ----------
		// world-space grid
		float cellG = 40.0;
		vec2  g     = wp.xz / cellG;
		vec2  fw    = fwidth(g);
		vec2  gf    = abs(fract(g - 0.5) - 0.5) / max(fw, vec2(1e-5));
		float line  = 1.0 - min(min(gf.x, gf.y), 1.0);
		line *= clamp(1.0 - max(fw.x, fw.y) * 8.0, 0.0, 1.0);

		// matrix code rain: pixel glyphs falling in columns
		float cell     = 20.0;
		vec2  cg       = wp.xz / cell;
		vec2  id       = floor(cg);
		vec2  cuv      = fract(cg);
		float colSpeed = 0.5 + hash(vec2(id.x, 3.7));
		float v        = fract(id.y / 36.0 + time * colSpeed * 0.18 + hash(vec2(id.x, 9.1)));
		float streak   = pow(v, 6.0) + step(0.97, v) * 0.6;
		vec2  sub      = cuv * vec2(3.0, 5.0);
		vec2  px       = floor(sub);
		float pxMask   = step(0.15, fract(sub.x)) * step(0.15, fract(sub.y));
		float on       = step(0.42, hash(id * 1.37 + px * 7.0 + floor(time * colSpeed * 5.0)));
		float active   = step(0.6, hash(vec2(id.x, 1.3)));
		float rainFade = clamp(1.0 - fwidth(cg.x) * 3.0, 0.0, 1.0);
		float rain     = on * pxMask * streak * active * rainFade * mix(1.0, 0.6, kind);

		// sonar rings expanding to the edge
		float rings = 0.0;
		float rspd  = 0.16 + 0.10 * kind;
		for (int k = 0; k < 4; k++) {
			float p = fract(stime * rspd + float(k) * 0.25);
			rings += band(d0, p, 0.010 + 0.012 * p) * pow(1.0 - p, 0.7);
		}

		// radar sweep (trailing glow behind a rotating beam)
		float a     = mod(ang - time * 1.3, 2.0 * PI);
		float sweep = exp(-a * 1.6) * (1.0 - kind);

		// jammer static
		float noise = hash(floor(wp.xz / 9.0) + floor(time * 18.0));
		float stat  = step(0.93, noise) * kind * (0.4 + 0.6 * d0);

		vec3 glowSel = (col * line * 0.30
		              + hot * rain * 0.90
		              + hot * rings * 0.80
		              + col * sweep * 0.55
		              + hot * stat * 0.70)
		             * inside * (0.55 + 0.45 * d0) * sel * SEL_ANIM_OPACITY;

		// ---------- chromatic-aberration bleeding edge ----------
		float ab   = 0.012 + 0.008 * sel + 0.006 * kind;   // channel separation
		float w    = 0.006 + 0.004 * sel;
		float edgeAmt = mix(0.45, 1.0, sel);
		vec3  tint = mix(vec3(1.0), col * 1.3 + vec3(0.15), 0.5);

		// R sits outside the edge, G on it, B inside it -> colour fringing
		vec3 edge = vec3(band(d, 1.0 + ab, w), band(d, 1.0, w), band(d, 1.0 - ab, w)) * tint * edgeAmt * 1.1;

		// colour channels bleed outward by different amounts
		vec3 bleed = vec3(exp(-max(d - 1.0 - ab, 0.0) * 18.0),
		                  exp(-max(d - 1.0,       0.0) * 26.0),
		                  exp(-max(d - 1.0 + ab,  0.0) * 40.0))
		           * smoothstep(0.985, 1.0, d) * 0.28 * edgeAmt * tint;

		// soft inner rim glow
		float rim = pow(dc, 12.0) * inside * (0.18 + 0.20 * sel);

		vec3 rgb = col * fill + glowSel + edge + bleed + col * rim;
		float alpha = fill
		            + dot(glowSel, vec3(0.33)) * 0.40
		            + dot(edge + bleed, vec3(0.33)) * 0.50
		            + rim * 0.5;

		gl_FragColor = vec4(rgb * pw, clamp(alpha, 0.0, 1.0) * pw);   // premultiplied, faded by the power state
	}
]]

-- ---------------------------------------------------------------------------------------------
-- detection
local function KindOf(ud)
	return (ud and ud.customParams and ud.customParams.kind) or ""
end

-- the Lua UnitDefs table calls these radarRadius / jammerRadius (radarDistance / radarDistanceJam are only the
-- unitdef FILE keys and are nil here, which silently made every fallback below return 0)
local function DefRadar(ud)  return (ud and (ud.radarRadius  or ud.radarDistance))    or 0 end
local function DefJammer(ud) return (ud and (ud.jammerRadius or ud.radarDistanceJam)) or 0 end

-- returns which zone kinds ("radar"/"jammer") a unit def should get
-- only dedicated sensor STRUCTURES get the overlay. Mobile units (the commander, scouts, support bots ...) carry a
-- small built-in radar, but they are not radar/jammer buildings and must not get the sweep/rain/ring animation.
local function IsSensorStructure(ud)
	if not ud then return false end
	local cp = ud.customParams
	if cp and cp.iscommander == "true" then return false end
	if ud.canMove then return false end
	return ud.isBuilding or KindOf(ud) == "radar" or KindOf(ud) == "jammer"
end

local function ZoneKinds(ud)
	if not ud then return false, false end
	if not IsSensorStructure(ud) then return false, false end
	local k = KindOf(ud)
	local isRadar  = (k == "radar")  or DefRadar(ud)  > 0
	local isJammer = (k == "jammer") or DefJammer(ud) > 0
	return isRadar, isJammer
end

-- is the sensor working right now?  The sensor power gadget publishes vb_sensor_on (0 = switched off or out of energy);
-- the live sensor radius is 0 in both cases too, so either one says "off".
local function IsWorking(unitID, liveRadius)
	if liveRadius <= 0 then return false end
	local rp = Spring.GetUnitRulesParam(unitID, "vb_sensor_on")
	return rp == nil or rp ~= 0
end

local function Radius(unitID, ud, jam)
	local ok, r
	if jam then
		ok, r = pcall(spGetSensorRadius, unitID, "radarJammer")
		if ok and r and r > 0 then return r end
		if ok and r == nil then return DefJammer(ud) end
		return 0   -- live value 0 = switched off / no jammer: nothing to draw
	end
	ok, r = pcall(spGetSensorRadius, unitID, "radar")
	if ok and r and r > 0 then return r end
	if ok and r == 0 then return 0 end   -- radar switched off
	return DefRadar(ud)
end

-- ---------------------------------------------------------------------------------------------
-- terrain-following disc mesh (display list in world coordinates)
local function BuildMesh(z)
	if z.list then gl.DeleteList(z.list); z.list = nil end
	local R = z.radius * 1.12
	if R <= 1 then return end
	local rings = max(20, min(48, floor(z.radius / 50)))
	local segs  = max(64, min(112, floor(z.radius / 18)))
	local cx, cz = z.x, z.z

	local xs, hs, zs = {}, {}, {}
	local n = 0
	for i = 0, rings do
		local rr = R * (i / rings)
		for j = 0, segs do
			local a = (j / segs) * 2 * pi
			local px, pz = cx + cos(a) * rr, cz + sin(a) * rr
			n = n + 1
			xs[n], zs[n] = px, pz
			hs[n] = max(spGetGroundHeight(px, pz) or 0, 0) + HOVER
		end
	end

	local stride = segs + 1
	z.list = gl.CreateList(function()
		for i = 0, rings - 1 do
			gl.BeginEnd(GL.TRIANGLE_STRIP, function()
				for j = 0, segs do
					local a = i * stride + j + 1
					local b = (i + 1) * stride + j + 1
					gl.Vertex(xs[a], hs[a], zs[a])
					gl.Vertex(xs[b], hs[b], zs[b])
				end
			end)
		end
	end)
	z.meshX, z.meshZ, z.meshR = cx, cz, z.radius
	z.dirty = false
end

local function DeleteZone(key)
	local z = zones[key]
	if z then
		if z.list then gl.DeleteList(z.list) end
		zones[key] = nil
	end
end

local function ClearZones()
	for key in pairs(zones) do DeleteZone(key) end
end

-- ---------------------------------------------------------------------------------------------
-- tracking
local function IsVisibleToMe(unitID)
	local spec, fullview = spGetSpectatingState()
	if spec and fullview then return true end
	return spGetUnitAllyTeam(unitID) == spGetMyAllyTeamID()
end

local function AddZone(unitID, ud, jam)
	local key = unitID * 2 + (jam and 1 or 0)
	if zones[key] then return end
	local x, y, zz = spGetUnitPosition(unitID)
	if not x then return end
	zones[key] = {
		unitID = unitID, jam = jam, ud = ud,
		col = jam and JAMMER_COLOUR or RADAR_COLOUR,
		x = x, y = y, z = zz,
		radius = 0,
		sel = 0, selLin = 0, selStart = 0,
		pow = 0, on = false,
		dirty = true,
		mobile = not ud.isBuilding,
	}
	local z = zones[key]
	local live = Radius(unitID, ud, jam)
	z.on = IsWorking(unitID, live)
	-- keep the last working radius for the mesh even while switched off (so it can fade out and back in)
	z.radius = live > 0 and live or (jam and DefJammer(ud) or DefRadar(ud))
end

local function Consider(unitID, unitDefID)
	local ud = UnitDefs[unitDefID or -1]
	if not ud then return end
	local isRadar, isJammer = ZoneKinds(ud)
	if not isRadar and not isJammer then return end
	if not IsVisibleToMe(unitID) then return end
	if spGetIsBeingBuilt and spGetIsBeingBuilt(unitID) then return end
	if isRadar  then AddZone(unitID, ud, false) end
	if isJammer then AddZone(unitID, ud, true)  end
end

local function RemoveUnit(unitID)
	DeleteZone(unitID * 2)
	DeleteZone(unitID * 2 + 1)
end

local function Rescan()
	ClearZones()
	local spec, fullview = spGetSpectatingState()
	local teams = {}
	if spec and fullview then
		teams = spGetTeamList() or {}
	else
		teams = spGetTeamList(spGetMyAllyTeamID()) or {}
	end
	for _, teamID in ipairs(teams) do
		for _, unitID in ipairs(spGetTeamUnits(teamID) or {}) do
			Consider(unitID, spGetUnitDefID(unitID))
		end
	end
end

function widget:UnitFinished(unitID, unitDefID) Consider(unitID, unitDefID) end
function widget:UnitGiven(unitID, unitDefID)    Consider(unitID, unitDefID) end
function widget:UnitDestroyed(unitID)           RemoveUnit(unitID) end
function widget:UnitTaken(unitID)               RemoveUnit(unitID) end
function widget:PlayerChanged()                 Rescan() end

function widget:Initialize()
	if not gl.CreateShader then
		Spring.Echo("[VB] sensor zones: shaders unsupported, widget disabled")
		widgetHandler:RemoveWidget(self)
		return
	end
	local fsFinal = fsSrc:gsub("SEL_ANIM_OPACITY", string.format("%.3f", SEL_ANIM_OPACITY))
	shader = gl.CreateShader({ vertex = vsSrc, fragment = fsFinal })
	if not shader then
		Spring.Echo("[VB] sensor zones shader failed:\n" .. tostring(gl.GetShaderLog()))
		widgetHandler:RemoveWidget(self)
		return
	end
	uCenter = gl.GetUniformLocation(shader, "center")
	uRadius = gl.GetUniformLocation(shader, "radius")
	uTime   = gl.GetUniformLocation(shader, "time")
	uSel    = gl.GetUniformLocation(shader, "sel")
	uKind   = gl.GetUniformLocation(shader, "kind")
	uCol    = gl.GetUniformLocation(shader, "col")
	uPow    = gl.GetUniformLocation(shader, "pw")
	uST     = gl.GetUniformLocation(shader, "stime")

	widgetHandler:AddAction("vbszones", function()
		enabled = not enabled
		Spring.Echo("[VB] sensor zones " .. (enabled and "on" or "off"))
	end, nil, "t")
	widgetHandler:AddAction("vbsensorcheck", function()
		Spring.SendLuaRulesMsg("vbsensorcheck")
	end, nil, "t")
	Rescan()
end

function widget:Shutdown()
	widgetHandler:RemoveAction("vbsensorcheck")
	widgetHandler:RemoveAction("vbszones")
	ClearZones()
	if shader then gl.DeleteShader(shader) end
end

-- ---------------------------------------------------------------------------------------------
-- selection filter: radar / jammer buildings are left out of box / group / select-all selections.
-- They stay selectable by clicking them (alone, or shift/ctrl-click to add one to a selection), and a
-- selection made of nothing but sensors (box around only a radar) is kept as it is.
local sensorDefCache = {}
local function IsSensorDef(defID)
	local c = sensorDefCache[defID]
	if c == nil then
		local a, b = ZoneKinds(UnitDefs[defID or -1])
		c = (a or b) and true or false
		sensorDefCache[defID] = c
	end
	return c
end

local prevSel = {}     -- unitID -> true, the selection as of the last Update

local function FilterSelection(sel)
	local same = (#sel == (prevSel.n or 0))
	if same then
		for i = 1, #sel do if not prevSel[sel[i]] then same = false break end end
	end
	if same then return sel end

	local keep, added, addedSensors, others = {}, 0, {}, 0
	for i = 1, #sel do
		local u = sel[i]
		local sensor = IsSensorDef(spGetUnitDefID(u))
		if not sensor then others = others + 1 end
		if not prevSel[u] then
			added = added + 1
			if sensor then addedSensors[#addedSensors + 1] = u end
		end
	end

	local result = sel
	if KEEP_SENSORS_OUT and #addedSensors > 0 and others > 0 and added > 1 then
		-- several units were added at once (box / group / select-all) and some are sensors: drop the new sensors
		local drop = {}
		for i = 1, #addedSensors do drop[addedSensors[i]] = true end
		for i = 1, #sel do if not drop[sel[i]] then keep[#keep + 1] = sel[i] end end
		if #keep > 0 then
			Spring.SelectUnitArray(keep)
			result = keep
		end
	end

	prevSel = { n = #result }
	for i = 1, #result do prevSel[result[i]] = true end
	return result
end

-- ---------------------------------------------------------------------------------------------
-- update: animation time, selection fade, mesh maintenance
function widget:Update(dt)
	time = time + dt

	selSet = {}
	local sel = FilterSelection(spGetSelectedUnits())
	for i = 1, #sel do selSet[sel[i]] = true end

	for _, z in pairs(zones) do
		-- selection: linear ramp, eased in the draw call -> the selected effects fade in on select, fade out on deselect
		if selSet[z.unitID] and z.on then
			if z.selLin <= 0.001 then z.selStart = time end      -- sonar rings restart from the centre
			z.selLin = min(1, z.selLin + dt / FADE_IN_SEL)
		else
			z.selLin = max(0, z.selLin - dt / FADE_OUT_SEL)
		end
		z.sel = z.selLin * z.selLin * (3 - 2 * z.selLin)
		-- power: whole overlay fades in / out when the sensor is switched on / off or runs out of energy
		if z.on then z.pow = min(1, z.pow + dt / FADE_POWER) else z.pow = max(0, z.pow - dt / FADE_POWER) end
		if z.mobile then
			local x, y, zz = spGetUnitPosition(z.unitID)
			if x then z.x, z.y, z.z = x, y, zz end
		end
	end

	-- periodic check: moved units / upgraded radii -> flag mesh for rebuild
	checkTimer = checkTimer + dt
	if checkTimer > 0.1 then
		checkTimer = 0
		for key, z in pairs(zones) do
			local x, y, zz = spGetUnitPosition(z.unitID)
			if not x then
				DeleteZone(key)
			else
				z.x, z.y, z.z = x, y, zz
				local r = Radius(z.unitID, z.ud, z.jam)
				z.on = IsWorking(z.unitID, r)
				if r <= 0 then r = z.meshR or z.radius end            -- off: keep the old radius, only fade
				if math.abs(r - (z.meshR or 0)) > 1 then
					z.radius = r
					z.dirty = true
				elseif z.mobile and z.meshX then
					local dx, dz = x - z.meshX, zz - z.meshZ
					-- the mesh reaches 12% past the radius, so the disc stays fully covered while the unit is
					-- less than 12% of the radius away from the mesh centre: rebuild well before that
					local lim = math.min(MOVE_REBUILD, 0.08 * z.radius)
					if dx * dx + dz * dz > lim * lim then z.dirty = true end
				end
			end
		end
	end

	local budget = MAX_REBUILDS
	for _, z in pairs(zones) do
		if (z.dirty or not z.list) and budget > 0 then
			BuildMesh(z)
			budget = budget - 1
		end
	end
end

-- ---------------------------------------------------------------------------------------------
function widget:DrawWorld()
	if not enabled or not shader then return end

	gl.Culling(false)
	gl.DepthTest(true)
	gl.DepthMask(false)
	gl.PolygonOffset(-2, -2)
	gl.Blending(GL.ONE, GL.ONE_MINUS_SRC_ALPHA)   -- premultiplied alpha

	gl.UseShader(shader)
	gl.Uniform(uTime, time)

	for _, z in pairs(zones) do
		if z.pow > 0.003 and z.list and z.radius > 1 and spIsSphereInView(z.x, z.y, z.z, z.radius * 1.12) then
			gl.Uniform(uCenter, z.x, z.y, z.z)
			gl.Uniform(uRadius, z.radius)
			gl.Uniform(uSel,    z.sel)
			gl.Uniform(uPow,    z.pow * z.pow * (3 - 2 * z.pow))
			gl.Uniform(uST,     time - z.selStart)
			gl.Uniform(uKind,   z.jam and 1 or 0)
			gl.Uniform(uCol,    z.col[1], z.col[2], z.col[3])
			gl.CallList(z.list)
		end
	end

	gl.UseShader(0)
	gl.PolygonOffset(false)
	gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
	gl.DepthMask(false)
	gl.DepthTest(false)
	gl.Culling(false)
	gl.Color(1, 1, 1, 1)
end
