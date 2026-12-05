function widget:GetInfo()
	return { name = "Voidborn Chat", desc = "Chat messages from players and spectators in larger text, in different colours, with a sound. /vbchat",
		author = "Voidborn", date = "2026", license = "GPL", layer = 40, enabled = true }
end

-- WHAT IT DOES
--   Chat messages are drawn as a larger, coloured overlay:
--     * a message from a PLAYER   : the name in the player's team colour, the text in warm white, large;
--                                   sound "sonar_ping"
--     * a message from a SPECTATOR: "[spec]" and the name in teal, the text in pale teal, large, a little transparent;
--                                   sound "radar_ping"
--     * every other console line (system messages, [VB] notes ...):
--         keep on  (default): left to the engine console, which stays visible
--         keep off          : drawn by this widget, small and grey, gone after a few seconds, no sound
--   Your own messages are shown the same way but make no sound.
--   The text input box and the "enter" key are still the engine's.
--
--   /vbchat                     show the settings
--   /vbchat size 1.4            text size, 0.6 .. 3 (1 = 22 pixels at 1080p)
--   /vbchat sound on|off        message sounds        /vbchat volume 0-100
--   /vbchat pos map|engine|top|bottom
--                               map (default): top, central, starting where the minimap ends (just under the menu bar)
--                               engine: where the engine console sits     top: top left     bottom: bottom right of the HUD column
--   /vbchat nudge 0 0.05        move the "map" / "engine" position: x y as fractions of the screen (0.05 up, 0.03 right)
--   Tags: "ALLY" (green) and "SPEC" (teal) are drawn as highlighted badges in front of the name.
--   /vbchat keep on|off         on: the engine console stays visible, only chat messages are overlaid (default)
--                               off: the widget replaces the console
--   /vbchat time 30             seconds a message stays on screen (5 .. 300)
--   /vbchat engine              give the console back to the engine (/vbchat on takes it again)
--
--   game/LuaUI/Widgets/vb_chat.lua

local okF, VBFont = pcall(VFS.Include, "LuaUI/Headers/vb_font.h.lua")
if not okF or type(VBFont) ~= "table" or not VBFont.Text or not VBFont.Width then VBFont = nil end

local glColor, glRect, glText = gl.Color, gl.Rect, gl.Text
local min, max, floor = math.min, math.max, math.floor

-- sounds (game/sounds/*.wav)
local SND_PLAYER, SND_SPEC = "sonar_ping", "radar_ping"
local SND_GAP = 0.15                          -- seconds: a burst of messages does not become a machine gun

-- colours
local PLAYER_TEXT   = { 1.00, 0.96, 0.86 }
local SPEC_COL      = { 0.55, 0.90, 0.95 }
local SPEC_TEXT     = { 0.75, 0.95, 0.98 }
local SYS_TEXT      = { 0.66, 0.66, 0.72 }

local MAX_ENTRIES = 60
local SYS_LIFE = 8

local cfg = { size = 1.0, sound = true, volume = 0.7, life = 30, engine = false, pos = "map", ox = 0, oy = 0, keep = true, v = 2 }
local entries = {}                            -- oldest first: { kind = "player"|"spec"|"sys", name, text, nameCol, t, mine, cache }
local vsx, vsy = Spring.GetViewGeometry()
local now = 0
local lastSnd = { player = -1, spec = -1 }   -- per sender type, so a spectator ping is not lost behind a player ping

function widget:GetConfigData() return cfg end
function widget:SetConfigData(d)
	if type(d) ~= "table" then return end
	cfg.size = max(0.6, min(3, tonumber(d.size) or cfg.size))
	if d.sound ~= nil then cfg.sound = d.sound and true or false end
	cfg.volume = max(0, min(1, tonumber(d.volume) or cfg.volume))
	cfg.life = max(5, min(300, tonumber(d.life) or cfg.life))
	if d.engine ~= nil then cfg.engine = d.engine and true or false end
	if d.keep ~= nil then cfg.keep = d.keep and true or false end
	if d.v == 2 then                                    -- older saved positions are dropped: the new default "map" applies
		if d.pos == "top" or d.pos == "bottom" or d.pos == "engine" or d.pos == "map" then cfg.pos = d.pos end
		cfg.ox = max(-0.5, min(0.5, tonumber(d.ox) or cfg.ox))
		cfg.oy = max(-0.5, min(0.5, tonumber(d.oy) or cfg.oy))
	end
end

--------------------------------------------------------------------------------
local function Scale() return max(0.75, min(1.6, vsy / 1080)) end
local function W(str, size)
	if VBFont then return VBFont.Width(str, size) end
	return #str * size * 0.55
end
local function T(str, x, y, size, r, g, b, a)
	if VBFont then VBFont.Text(str, x, y, size, "o", r, g, b, a)
	else glColor(r, g, b, a); glText(str, x, y, size, "o") end
end

-- the engine console's own rectangle (fractions of the screen): x, y(bottom), width, height
local function EngineGeom()
	local s = Spring.GetConfigString and Spring.GetConfigString("InfoConsoleGeometry", "") or ""
	local x, y, w, h = s:match("([%d%.%-]+)%s+([%d%.%-]+)%s+([%d%.%-]+)%s+([%d%.%-]+)")
	x, y, w, h = tonumber(x), tonumber(y), tonumber(w), tonumber(h)
	if x and y and w and h then return x, y, w, h end
	return 0.26, 0.01, 0.45, 0.20          -- fallback guess for the engine default
end

-- right edge of the minimap in pixels (the chat starts after it)
local function MapRight()
	local ok, mx, _, mw = pcall(Spring.GetMiniMapGeometry)
	if ok and mx and mw and mw > 0 then return mx + mw end
	return vsx * 0.27
end

-- who wrote it?  name -> { spec, team colour }
local function FindPlayer(name)
	for _, pid in ipairs(Spring.GetPlayerList() or {}) do
		local pname, _, spec, teamID = Spring.GetPlayerInfo(pid, false)
		if pname == name then
			local col
			if not spec and teamID then
				local r, g, b = Spring.GetTeamColor(teamID)
				if r then col = { r, g, b } end
			end
			return { spec = spec and true or false, col = col, pid = pid }
		end
	end
end

-- "<name> text" (players) or "[name] text" (spectators)
local function Parse(line)
	local name, text = line:match("^<([^>]+)>%s?(.*)$")
	if not name then name, text = line:match("^%[([^%]]+)%]%s?(.*)$") end
	if not name then return nil end
	local who = FindPlayer(name)
	if not who then return nil end                        -- not a player of this match (e.g. "[VB] ..." notes): a system line
	local tag
	local rest = text:match("^Allies:%s*(.*)$")
	if rest then text, tag = rest, "ally" else
		rest = text:match("^Spectators:%s*(.*)$")
		if rest then text, tag = rest, "spec" end
	end
	return name, text, who, tag
end

--------------------------------------------------------------------------------
function widget:AddConsoleLine(line, priority)
	if type(line) ~= "string" or line == "" then return end
	local name, text, who, tag = Parse(line)
	local e
	if name then
		local myName = Spring.GetPlayerInfo(Spring.GetMyPlayerID(), false)
		e = { kind = who.spec and "spec" or "player", name = name, text = text, nameCol = who.col, tag = tag, t = now, mine = (name == myName) }
		if cfg.sound and not e.mine and now - lastSnd[e.kind] >= SND_GAP then
			lastSnd[e.kind] = now
			Spring.PlaySoundFile("sounds/" .. (e.kind == "spec" and SND_SPEC or SND_PLAYER) .. ".wav", cfg.volume, "ui")
		end
	else
		if cfg.keep then return end                    -- the engine console already shows system lines
		e = { kind = "sys", text = (line:gsub("\n", " ")), t = now }
	end
	entries[#entries + 1] = e
	if #entries > MAX_ENTRIES then table.remove(entries, 1) end
end

local consoleSet = false
function widget:Update(dt)
	now = now + (dt or 0)
	if not consoleSet then                             -- after the saved settings are in, whichever order the engine loads them
		consoleSet = true
		Spring.SendCommands((cfg.engine or cfg.keep) and "console 1" or "console 0")
	end
end

--------------------------------------------------------------------------------
-- layout: wrap an entry for a text size and width (cached)
local TAG_ALLY = { 0.25, 0.85, 0.40 }
local TAG_SPEC = { 0.30, 0.85, 0.90 }
local function TagOf(e)                                  -- badge text and colour, or nil
	if e.kind == "spec" then return "SPEC", TAG_SPEC end
	if e.kind == "player" and e.tag == "ally" then return "ALLY", TAG_ALLY end
end
local function PrefixOf(e) return e.name and (e.name .. ": ") or "" end

local function Lines(e, size, width)
	local key = size .. ":" .. width
	if e.cacheKey == key then return e.cache end
	local prefix = PrefixOf(e)
	local tagText = TagOf(e)
	local tagW = tagText and (W(tagText, size * 0.72) + size * 0.5) or 0       -- badge width
	local tagGap = tagText and size * 0.3 or 0
	local pw = tagW + tagGap + W(prefix, size)
	local lines, cur, avail = {}, "", width - pw
	for word in e.text:gmatch("%S+") do
		local try = cur == "" and word or (cur .. " " .. word)
		if W(try, size) > avail and cur ~= "" then
			lines[#lines + 1] = cur; cur = word; avail = width
		else cur = try end
	end
	lines[#lines + 1] = cur
	e.cache, e.cacheKey, e.prefix, e.prefixW = lines, key, prefix, pw
	e.tagW, e.tagGap = tagW, tagGap
	return lines
end

--------------------------------------------------------------------------------
function widget:DrawScreen()
	if Spring.IsGUIHidden and Spring.IsGUIHidden() then return end
	if cfg.engine or #entries == 0 then return end
	local sc = Scale()
	local size = 22 * sc * cfg.size
	local sysSize = 15 * sc
	local top = cfg.pos == "top"
	local engineMode = cfg.pos == "engine"
	local width = min(vsx * 0.46, 760 * sc * max(1, cfg.size * 0.8))
	local x0 = (top and 30 or 430) * sc                 -- top: left edge; bottom: right of the HUD column (about 400 px wide)
	local budget = vsy * (top and 0.40 or 0.50)        -- how much height the chat may use
	local baseY
	if cfg.pos == "map" then
		x0     = MapRight() + 24 * sc + vsx * cfg.ox
		width  = min(vsx - x0 - 40 * sc, vsx * 0.46, 900 * sc * max(1, cfg.size * 0.8))
		budget = vsy * 0.40
	elseif engineMode then
		local gx, gy, gw, gh = EngineGeom()
		x0     = vsx * (gx + cfg.ox) + 6 * sc
		width  = vsx * gw - 12 * sc
		budget = vsy * max(gh, 0.25)                   -- bigger text needs a bit more height than the engine box
		baseY  = vsy * (gy + cfg.oy)
	end

	-- newest first, as many as fit
	local items, used = {}, 0
	for i = #entries, 1, -1 do
		local e = entries[i]
		local life = e.kind == "sys" and SYS_LIFE or cfg.life
		local age = now - e.t
		if age < life then
			local h, lines
			if e.kind == "sys" then h = sysSize * 1.25
			else lines = Lines(e, size, width); h = #lines * size * 1.22 + 5 * sc end
			if used + h > budget and #items > 0 then break end
			items[#items + 1] = { e = e, h = h, lines = lines, a = min(1, (life - age) / 2) }
			used = used + h
		end
	end
	if #items == 0 then return end

	-- where the block starts: engine = at the engine console's bottom edge, growing up; top = under the menu bar, flowing down;
	-- bottom = above the screen edge, growing up
	local y
	if cfg.pos == "map" then y = vsy * (0.940 + cfg.oy) - used                 -- block top just under the menu bar, centrally
	else y = baseY or (top and (vsy - max(vsy * 0.09, 70 * sc) - used) or (26 * sc)) end    -- y of the lowest line's baseline
	local bg = (cfg.keep and (engineMode or cfg.pos == "map")) and 0.92 or 0.45     -- nearly opaque when it has to hide the engine's small text
	for k = 1, #items do                               -- newest first at the lowest line, older ones stacked above it
		local it = items[k]
		local e, a = it.e, it.a
		if e.kind == "sys" then
			T(e.text, x0, y, sysSize, SYS_TEXT[1], SYS_TEXT[2], SYS_TEXT[3], a * 0.9)
		else
			local lines = it.lines
			local lh = size * 1.22
			local spec = e.kind == "spec"
			local nc = spec and SPEC_COL or (e.nameCol or PLAYER_TEXT)
			local tc = spec and SPEC_TEXT or PLAYER_TEXT
			local ta = spec and 0.85 or 1
			local h = #lines * lh
			glColor(0.02, 0.02, 0.06, bg * a); glRect(x0 - 6 * sc, y - 4 * sc, x0 + width + 6 * sc, y + h - 2 * sc)
			glColor(nc[1], nc[2], nc[3], a); glRect(x0 - 6 * sc, y - 4 * sc, x0 - 3 * sc, y + h - 2 * sc)   -- stripe in the sender's colour
			for li = #lines, 1, -1 do
				local ly = y + (#lines - li) * lh
				if li == 1 then
					local tagText, tagCol = TagOf(e)
					local nx = x0
					if tagText then                                  -- highlighted badge: filled box, bright border, bold-looking text
						local bx2, by1, by2 = x0 + e.tagW, ly - 1 * sc, ly + size * 0.98
						glColor(tagCol[1] * 0.35, tagCol[2] * 0.35, tagCol[3] * 0.35, 0.95 * a); glRect(x0, by1, bx2, by2)
						glColor(tagCol[1], tagCol[2], tagCol[3], a)
						glRect(x0, by1, bx2, by1 + 2 * sc); glRect(x0, by2 - 2 * sc, bx2, by2)
						glRect(x0, by1, x0 + 2 * sc, by2); glRect(bx2 - 2 * sc, by1, bx2, by2)
						T(tagText, x0 + size * 0.25, ly + size * 0.12, size * 0.72, 1, 1, 1, a)
						nx = x0 + e.tagW + e.tagGap
					end
					T(e.prefix, nx, ly, size, nc[1], nc[2], nc[3], a)
					T(lines[li], x0 + e.prefixW, ly, size, tc[1], tc[2], tc[3], a * ta)
				else
					T(lines[li], x0, ly, size, tc[1], tc[2], tc[3], a * ta)
				end
			end
		end
		y = y + it.h
	end
	glColor(1, 1, 1, 1)
end

--------------------------------------------------------------------------------
local function TakeConsole(on)
	cfg.engine = not on
	if Spring.SendCommands then Spring.SendCommands((on and not cfg.keep) and "console 0" or "console 1") end
end

function widget:Initialize()
	vsx, vsy = Spring.GetViewGeometry()
	widget.vbEntries = function() return entries end       -- for the smoke test
end
function widget:Shutdown() Spring.SendCommands("console 1") end
function widget:ViewResize(x, y) vsx, vsy = x, y; for _, e in ipairs(entries) do e.cacheKey = nil end end

function widget:TextCommand(cmd)
	local rest = cmd:match("^vbchat%s*(.*)$")
	if not rest then return end
	local a, b = rest:match("^(%a+)%s*(%S*)")
	local n = tonumber(b)
	if a == "size" and n then cfg.size = max(0.6, min(3, n)); for _, e in ipairs(entries) do e.cacheKey = nil end
	elseif a == "sound" then cfg.sound = (b == "on" or b == "1") or (b == "" and not cfg.sound)
	elseif a == "volume" and n then cfg.volume = max(0, min(1, n / 100))
	elseif a == "time" and n then cfg.life = max(5, min(300, n))
	elseif a == "pos" and (b == "top" or b == "bottom" or b == "engine" or b == "map") then cfg.pos = b
	elseif a == "nudge" then
		local nx, ny = rest:match("^nudge%s+(%-?[%d%.]+)%s+(%-?[%d%.]+)")
		cfg.ox, cfg.oy = max(-0.5, min(0.5, tonumber(nx) or 0)), max(-0.5, min(0.5, tonumber(ny) or 0))
	elseif a == "keep" then
		cfg.keep = (b == "on" or b == "1") or (b == "" and not cfg.keep)
		Spring.SendCommands((cfg.engine or cfg.keep) and "console 1" or "console 0")
	elseif a == "engine" then TakeConsole(false)
	elseif a == "on" then TakeConsole(true)
	elseif rest ~= "" then Spring.Echo("[VB] /vbchat  size <0.6-3> | pos map|top|bottom|engine | nudge <x> <y> | keep on|off | sound on|off | volume <0-100> | time <seconds> | engine | on") return true end
	Spring.Echo(("[VB] chat: size %.1f, sound %s, volume %d, stays %d s, at the %s (nudge %.2f %.2f), engine console %s%s"):format(
		cfg.size, cfg.sound and "on" or "off", floor(cfg.volume * 100 + 0.5), cfg.life, cfg.pos, cfg.ox, cfg.oy,
		cfg.keep and "kept" or "replaced", cfg.engine and ", given back to the engine" or ""))
	return true
end
