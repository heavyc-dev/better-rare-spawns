-- World map pins.
--
-- Pins live on our own overlay frame above the map canvas instead of in the
-- game's pin system, which keeps addon code out of the secure map code path.
--
--   * pins keep a constant on-screen size and the whole visible dot is the
--     hit area
--   * pins that would overlap at the current zoom merge into one counted pin,
--     and split again when zooming in
--   * colour = state (up / window open / dead ...), so the map reads at a glance
--   * hovering a pin lights up every other spawn point of the same rare
--   * left click acts on release; right click still zooms the map out
local ADDON, ns = ...

local MapPins = {}
ns.MapPins = MapPins

local Util, Rares, Respawn, Status, Card, Style, Hunt = ns.Util, ns.Rares, ns.Respawn, ns.Status, ns.Card, ns.Style, ns.Hunt

local PIN_SIZE = 24
local FOCUS_SECONDS = 20

local overlay, canvas
local pins, active = {}, 0
local dirty = true
local scratchState = {}
local hoverID, focusID, focusUntil
-- With "one pin per rare" on, the rare whose other spawn points are shown,
-- and until when (it outlives the hover a little so the cursor can reach them).
local expandID, expandUntil
local EXPAND_LINGER = 2.5
local refreshing = false
local drawnMap -- the map the last redraw was for

local function Settings()
	return ns.db.settings.map
end

-------------------------------------------------------------------------------
-- OpenMap (optional): a seamless world map hosted in the game's own map frame.
-- While its stitched map is up, the map underneath is only the zone the view
-- is centred on, its art lies over the canvas, and it zooms the canvas itself.
-- Everything here goes through its public API (OpenMapAPI, major version 1).
-------------------------------------------------------------------------------

local toggle
local openMapHooked = false

local function OpenMap()
	local api = _G.OpenMapAPI
	if type(api) == "table" and api.major == 1 then
		return api
	end
	return nil
end

--- The API while OpenMap's stitched map is showing, else nil.
local function Stitched()
	local api = OpenMap()
	if api and type(api.IsStitched) == "function" then
		local ok, on = pcall(api.IsStitched)
		if ok and on then
			return api
		end
	end
	return nil
end

--- Keeps the overlay above whatever art is on the canvas.
local function LiftOverlay(api)
	local level = canvas:GetFrameLevel() + 10
	if api and type(api.ArtTopLevel) == "function" then
		local ok, top = pcall(api.ArtTopLevel)
		if ok and type(top) == "number" and top + 1 > level then
			-- Pins sit up to 22 levels above the overlay: stay under the cap.
			level = math.min(top + 1, 9900)
		end
	end
	if overlay.level ~= level then
		overlay.level = level
		overlay:SetFrameLevel(level)
	end
end

-- How far past the edges of the map underneath a neighbouring zone's pins
-- are still drawn, in percent of that map. The map frame clips the rest.
local NEAR_MIN, NEAR_MAX = -100, 200

--- A point of one map (0..100) on another, through OpenMap's stitched world.
local function ThroughWorld(api, fromMap, x, y, toMap)
	local ok, u, v = pcall(api.WorldFromMap, fromMap, x / 100, y / 100)
	if not ok or type(u) ~= "number" or type(v) ~= "number" then
		return nil
	end
	local ok2, hx, hy = pcall(api.MapFromWorld, toMap, u, v)
	if not ok2 or type(hx) ~= "number" or type(hy) ~= "number" then
		return nil
	end
	return hx * 100, hy * 100
end

-------------------------------------------------------------------------------
-- Pin frames
-------------------------------------------------------------------------------

--- Lights up every pin of the hovered rare, and of the rare the journal asked
-- to point out.
local function UpdateGlow()
	if focusID and GetTime() > focusUntil then
		focusID = nil
	end
	for i = 1, active do
		local pin = pins[i]
		local match = false
		if hoverID or focusID then
			for _, item in ipairs(pin.items) do
				if item.id == hoverID or item.id == focusID then
					match = true
					break
				end
			end
		end
		pin.glow:SetShown(match)
	end
end

local function PinOnEnter(self)
	Card.Show(self, self.items)
	hoverID = self.items[1].id
	if Settings().compact then
		local changed = expandID ~= hoverID
		expandID, expandUntil = hoverID, math.huge
		if changed and refreshing then
			dirty = true -- drawn again shortly, with this rare's other points
		elseif changed then
			local id = hoverID
			MapPins.Refresh() -- bring in its other spawn points
			if not hoverID then
				-- The redraw did not find the cursor on a pin. The redraw hands pool
				-- slots out again, so this frame only still has the cursor's rare
				-- when it is shown and still leads with it.
				hoverID = id
				if self:IsShown() and self.items and self.items[1] and self.items[1].id == id then
					Card.Show(self, self.items)
				end
				UpdateGlow()
			end
			return
		end
	end
	UpdateGlow()
end

local function PinOnLeave(self)
	Card.Hide(self)
	if expandID and expandID == hoverID then
		expandUntil = GetTime() + EXPAND_LINGER
	end
	hoverID = nil
	UpdateGlow()
end

local function PinOnClick(self)
	local item = self.items[1]
	if IsControlKeyDown and IsControlKeyDown() then
		ns.Fire("OPEN_JOURNAL", item.id)
	elseif IsAltKeyDown() then
		Rares.SetIgnored(item.id, true)
		ns.Print(Rares.Name(item.id) .. " hidden. Undo with /brs unhide.")
	elseif IsShiftKeyDown() then
		Status.LinkToChat(item.id, item.map, item.x, item.y)
	else
		Status.ToggleWaypoint(item.id, item.map, item.x, item.y)
	end
end

local function CreatePin(index)
	local pin = CreateFrame("Button", nil, overlay)
	Style.Medallion(pin, PIN_SIZE)
	pin:RegisterForClicks("LeftButtonUp")
	pin:SetScript("OnEnter", PinOnEnter)
	pin:SetScript("OnLeave", PinOnLeave)
	pin:SetScript("OnClick", PinOnClick)
	-- Right click keeps its map meaning (zoom out). Not allowed in combat:
	-- then it is applied by the first redraw after combat.
	pin.needsPassThrough = pin.SetPassThroughButtons and true or nil

	pin.glow = pin:CreateTexture(nil, "BACKGROUND")
	pin.glow:SetTexture("Interface\\Minimap\\UI-Minimap-Ping-Expand")
	pin.glow:SetBlendMode("ADD")
	pin.glow:SetPoint("CENTER")
	pin.glow:SetSize(PIN_SIZE * 2.2, PIN_SIZE * 2.2)
	pin.glow:Hide()

	pin.count = pin:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	pin.count:SetPoint("CENTER", 0, 0)
	pin.count:SetTextColor(0, 0, 0)
	pin.count:SetShadowColor(0, 0, 0, 0)

	pin.label = pin:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	pin.label:SetPoint("TOP", pin, "BOTTOM", 0, -1)

	-- Wanted star and "you killed this" tick, above the ring.
	local marks = CreateFrame("Frame", nil, pin)
	marks:SetAllPoints()
	marks:SetFrameLevel(pin:GetFrameLevel() + 2)
	pin.marks = marks
	pin.star = marks:CreateTexture(nil, "OVERLAY")
	pin.star:SetTexture(Style.TEX.star)
	pin.star:SetSize(PIN_SIZE * 0.6, PIN_SIZE * 0.6)
	pin.star:SetPoint("CENTER", pin, "TOPRIGHT", -3, -3)
	pin.tick = marks:CreateTexture(nil, "OVERLAY")
	pin.tick:SetTexture(Style.TEX.check)
	pin.tick:SetSize(PIN_SIZE * 0.7, PIN_SIZE * 0.7)
	pin.tick:SetPoint("CENTER", pin, "BOTTOMRIGHT", -3, 4)

	-- Slow pulse for rares that are up right now.
	local pulse = pin:CreateAnimationGroup()
	pulse:SetLooping("BOUNCE")
	local fade = pulse:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0.45)
	fade:SetDuration(0.7)
	pin.pulse = pulse

	pins[index] = pin
	return pin
end

-------------------------------------------------------------------------------
-- Collecting what to show
-------------------------------------------------------------------------------

local function Passes(entry, settings)
	if Rares.IsIgnored(entry.id) then
		return false
	end
	if settings.minLevel > 0 and entry.level and entry.level < settings.minLevel then
		return false
	end
	return true
end

local function StateOf(npcID)
	local info = Respawn.GetState(npcID, nil, scratchState)
	return info.state
end

--- True when every spawn point of this rare should be drawn although "one
-- pin per rare" is on: it is hovered, pointed out by the journal, or tracked.
local function Expanded(npcID)
	if expandID == npcID and GetTime() <= expandUntil then
		return true
	end
	if focusID == npcID and GetTime() <= focusUntil then
		return true
	end
	return ns.tracked and ns.tracked.id == npcID or false
end

--- The one spawn point that stands for a rare: the nearest to the player when
-- they are on this map, else the one closest to the middle of its points.
local function OnePoint(entry, mapID)
	local points = entry.spawns[mapID]
	local playerMap, px, py = Util.PlayerPosition()
	if playerMap ~= mapID or not px then
		px, py = 0, 0
		for i = 1, #points, 2 do
			px, py = px + points[i], py + points[i + 1]
		end
		px, py = px / (#points / 2), py / (#points / 2)
	end
	return Rares.NearestPoint(entry.id, mapID, px, py)
end

--- Items for a zone map: every spawn point, plus the live position of rares
-- that are up.
local function CollectZone(mapID, items, settings)
	local list = Rares.OnMap(mapID)
	if not list then
		return
	end
	for _, entry in ipairs(list) do
		if Passes(entry, settings) then
			local state = StateOf(entry.id)
			local liveX, liveY
			if state == "up" then
				liveX, liveY = Status.LivePoint(entry.id, mapID)
			end

			if liveX then
				-- It is up and we know where: one pin, at that spot.
				items[#items + 1] = { id = entry.id, map = mapID, x = liveX, y = liveY, px = liveX, py = liveY, state = state, rank = entry.rank }
			elseif settings.compact and #entry.spawns[mapID] > 2 and not Expanded(entry.id) then
				-- One pin per rare keeps a busy zone readable; hovering it
				-- brings in the rest.
				local x, y = OnePoint(entry, mapID)
				items[#items + 1] = { id = entry.id, map = mapID, x = x, y = y, px = x, py = y, state = state, rank = entry.rank, more = #entry.spawns[mapID] / 2 - 1 }
			else
				local points = entry.spawns[mapID]
				for i = 1, #points, 2 do
					items[#items + 1] = { id = entry.id, map = mapID, x = points[i], y = points[i + 1], px = points[i], py = points[i + 1], state = state, rank = entry.rank }
				end
			end
		end
	end
end

--- Items for the zones around the one the map is on, for a map that shows
-- them too (OpenMap's stitched map). Placed in the host map's coordinates,
-- which run past 0..100 there; each item keeps its own map and point.
local function CollectNeighbours(api, hostID, items, settings, continentType)
	local maps = Rares.Maps()
	if not maps or type(api.WorldFromMap) ~= "function" or type(api.MapFromWorld) ~= "function" then
		return
	end
	for zoneMap in pairs(maps) do
		local info = zoneMap ~= hostID and C_Map.GetMapInfo(zoneMap)
		if info and info.mapType ~= continentType then
			-- A zone whose middle is far off has nothing in reach.
			local cx, cy = ThroughWorld(api, zoneMap, 50, 50, hostID)
			if cx and cx >= NEAR_MIN - 100 and cx <= NEAR_MAX + 100 and cy >= NEAR_MIN - 100 and cy <= NEAR_MAX + 100 then
				local found = {}
				CollectZone(zoneMap, found, settings)
				for _, item in ipairs(found) do
					local px, py = ThroughWorld(api, zoneMap, item.x, item.y, hostID)
					if px and px >= NEAR_MIN and px <= NEAR_MAX and py >= NEAR_MIN and py <= NEAR_MAX then
						item.px, item.py = px, py
						items[#items + 1] = item
					end
				end
			end
		end
	end
end

local ACTIVE = { up = true, overdue = true, window = true }

--- True for a map that shows many zones at once: a continent, or the world.
local function IsOverview(mapID)
	local info = mapID and C_Map.GetMapInfo(mapID)
	if not info then
		return false
	end
	local types = Enum and Enum.UIMapType
	return info.mapType == (types and types.Continent or 2) or info.mapType == (types and types.World or 1)
end

--- Items for a continent or world map, one pin per rare: only rares worth
-- travelling for, or every rare when that is asked for.
local function CollectContinent(mapID, items, settings)
	local maps = Rares.Maps()
	if not maps then
		return
	end
	local done = {}
	for zoneMap, list in pairs(maps) do
		if Util.Translate(zoneMap, 50, 50, mapID) then
			for _, entry in ipairs(list) do
				-- A rare with spawns in several zones is listed under each: one pin.
				if not done[entry.id] and Passes(entry, settings) then
					local state = StateOf(entry.id)
					if settings.continentAll or ACTIVE[state] or Hunt.IsWanted(entry.id) then
						-- A fresh sighting comes back on its own map, which need not
						-- be zoneMap: translate from the map the point belongs to.
						local pointMap, x, y = Status.BestPoint(entry.id, zoneMap)
						local px, py
						if pointMap and x then
							px, py = Util.Translate(pointMap, x, y, mapID)
						end
						if px and px >= 0 and px <= 100 and py >= 0 and py <= 100 then
							done[entry.id] = true
							items[#items + 1] = { id = entry.id, map = pointMap, x = x, y = y, px = px, py = py, state = state, rank = entry.rank }
						end
					end
				end
			end
		end
	end
end

local function ByPriority(a, b)
	local pa, pb = Respawn.PRIORITY[a.state], Respawn.PRIORITY[b.state]
	if pa ~= pb then
		return pa < pb
	end
	if a.id ~= b.id then
		return a.id < b.id
	end
	-- A stable order keeps clusters (and pool slots) from shuffling.
	if a.px ~= b.px then
		return a.px < b.px
	end
	return a.py < b.py
end

-------------------------------------------------------------------------------
-- Refresh
-------------------------------------------------------------------------------

local function CanvasScale()
	-- OpenMap scales the canvas itself: the frame's own scale is the truth then.
	if WorldMapFrame.GetCanvasScale and not Stitched() then
		local ok, scale = pcall(WorldMapFrame.GetCanvasScale, WorldMapFrame)
		if ok and scale and scale > 0 then
			return scale
		end
	end
	local scale = canvas:GetScale()
	return (scale and scale > 0) and scale or 1
end

local Redraw

--- Hides the hover card only when one of our pins opened it: the journal,
-- tracker and minimap share the same card.
local function HideOwnCard()
	for i = 1, #pins do
		if Card.IsShownFor(pins[i]) then
			Card.Hide(pins[i])
			return
		end
	end
end

--- The frame under the cursor per the game, or nil when it cannot tell.
local function MouseFocus()
	if GetMouseFoci then
		local foci = GetMouseFoci()
		return foci and foci[1]
	end
	return GetMouseFocus and GetMouseFocus() or nil
end

local function HideAll()
	for i = 1, active do
		pins[i].pulse:Stop()
		pins[i]:Hide()
	end
	active = 0
	HideOwnCard()
end

function MapPins.Refresh()
	dirty = false
	if not overlay or refreshing then
		return
	end
	if expandID and GetTime() > expandUntil then
		expandID = nil
	end
	refreshing = true
	ns.SafeCall(Redraw)
	refreshing = false
end

Redraw = function()
	local settings = Settings()
	local mapID = WorldMapFrame:GetMapID()
	drawnMap = mapID
	local stitched = Stitched()
	LiftOverlay(stitched)
	if toggle then
		-- On OpenMap's map the switch lives in its menu and button tray.
		toggle:SetShown(not stitched)
	end
	if not settings.enabled or not mapID or not WorldMapFrame:IsShown() then
		return HideAll()
	end

	local items = {}
	local continentType = Enum and Enum.UIMapType and Enum.UIMapType.Continent or 2
	if IsOverview(mapID) then
		if settings.continent or settings.continentAll then
			CollectContinent(mapID, items, settings)
		end
	else
		CollectZone(mapID, items, settings)
		if stitched then
			CollectNeighbours(stitched, mapID, items, settings, continentType)
		end
	end
	table.sort(items, ByPriority)

	local width, height = overlay:GetWidth(), overlay:GetHeight()
	local canvasScale = CanvasScale()
	local pinScale = settings.scale / canvasScale
	-- Two pins merge when their centres are closer than ~80% of a pin.
	local reach = PIN_SIZE * pinScale * 0.8

	local clusters = {}
	for _, item in ipairs(items) do
		local cx, cy = width * item.px / 100, height * item.py / 100
		local home
		for _, cluster in ipairs(clusters) do
			if math.abs(cluster.cx - cx) < reach and math.abs(cluster.cy - cy) < reach then
				home = cluster
				break
			end
		end
		if home then
			-- The same rare twice in one cluster adds nothing.
			local duplicate = false
			for _, other in ipairs(home.items) do
				if other.id == item.id then
					duplicate = true
					break
				end
			end
			if not duplicate then
				home.items[#home.items + 1] = item
			end
		else
			clusters[#clusters + 1] = { cx = cx, cy = cy, items = { item } }
		end
	end

	local tracked = ns.tracked and ns.tracked.id
	local hovered
	local previous = active
	active = #clusters
	-- A pin under the cursor only counts as hovered when the game agrees that
	-- one of our pins has the mouse (a Blizzard pin above ours may have it).
	local focus = MouseFocus()
	local focusOurs = not focus
	if focus then
		for i = 1, #pins do
			if pins[i] == focus then
				focusOurs = true
				break
			end
		end
	end
	local combat = InCombatLockdown()

	for i, cluster in ipairs(clusters) do
		local pin = pins[i] or CreatePin(i)
		local first = cluster.items[1] -- highest priority thanks to the sort
		pin.items = cluster.items

		local color = Status.COLORS[first.state]
		pin.fill:SetVertexColor(color[1], color[2], color[3])
		-- A plain disc in the state colour with a silver ring for a rare; a
		-- rare elite adds the skull and a gold ring (as on the target frame).
		pin.icon:SetVertexColor(0.1, 0.1, 0.1)
		local elite = false
		for _, item in ipairs(cluster.items) do
			if item.rank == "rareelite" then
				elite = true
				break
			end
		end
		Style.MedallionRank(pin, elite and "rareelite" or "rare")

		local wanted, killedAll = false, true
		for _, item in ipairs(cluster.items) do
			if Hunt.IsWanted(item.id) then
				wanted = true
			end
			if Hunt.Kills(item.id) == 0 then
				killedAll = false
			end
		end
		pin.star:SetShown(wanted)
		pin.tick:SetShown(killedAll)

		local many = #cluster.items > 1
		pin.count:SetText(many and #cluster.items or "")
		pin.icon:SetShown(elite and not many)
		pin.label:SetText((settings.labels and not many) and Rares.Name(first.id) or "")

		local quiet = first.state == "unknown" or first.state == "killed" or first.state == "dead"
		pin:SetAlpha(settings.alpha * (quiet and 0.7 or 1))

		pin.cx, pin.cy = cluster.cx, cluster.cy
		pin.boost = (tracked and tracked == first.id) and 1.35 or 1
		local scale = pinScale * pin.boost
		pin:SetScale(scale)
		pin:ClearAllPoints()
		pin:SetPoint("CENTER", overlay, "TOPLEFT", cluster.cx / scale, -cluster.cy / scale)
		if pin.needsPassThrough and not combat then
			pin.needsPassThrough = nil
			pcall(pin.SetPassThroughButtons, pin, "RightButton")
		end
		-- More interesting pins sit on top of less interesting ones.
		pin:SetFrameLevel(overlay:GetFrameLevel() + 20 - (Respawn.PRIORITY[first.state] or 7))
		pin.marks:SetFrameLevel(pin:GetFrameLevel() + 2)
		pin:Show()

		if first.state == "up" then
			pin.pulse:Play()
		else
			pin.pulse:Stop()
		end

		if not hovered and focusOurs and pin:IsMouseOver() then
			hovered = pin
		end
	end

	for i = active + 1, previous do
		pins[i].pulse:Stop()
		pins[i]:Hide()
	end

	-- Pins were rebuilt under the cursor: keep the card consistent.
	if hovered then
		PinOnEnter(hovered)
	else
		hoverID = nil
		if expandID and expandUntil == math.huge then
			-- No pin has the cursor any more: let the expansion run out.
			expandUntil = GetTime() + EXPAND_LINGER
		end
		HideOwnCard()
		UpdateGlow()
	end
end

--- Keeps the drawn pins the same size on screen while the map zooms. Only
-- rescales and moves what is there; re-clustering waits for the throttled
-- refresh.
local function Rescale()
	if not overlay or active == 0 then
		return
	end
	local pinScale = Settings().scale / CanvasScale()
	for i = 1, active do
		local pin = pins[i]
		if pin.cx then
			local scale = pinScale * (pin.boost or 1)
			pin:SetScale(scale)
			pin:ClearAllPoints()
			pin:SetPoint("CENTER", overlay, "TOPLEFT", pin.cx / scale, -pin.cy / scale)
		end
	end
	dirty = true
end

--- Points a rare out on the map for a while (used by the journal).
function MapPins.Focus(npcID)
	focusID, focusUntil = npcID, GetTime() + FOCUS_SECONDS
	dirty = true
	if overlay then
		MapPins.Refresh()
	end
end

function MapPins.MarkDirty()
	dirty = true
end

-------------------------------------------------------------------------------
-- Setup
-------------------------------------------------------------------------------

--- What the world map shows of the rares on this map, for the button's
-- tooltip: a headline, and a note when that is less than every rare.
function MapPins.Describe(mapID, settings)
	if not settings.enabled then
		return "Rare pins are hidden"
	end
	if not IsOverview(mapID) then
		return "Rare pins are shown"
	end
	if settings.continentAll then
		return "Rare pins are shown"
	end
	if settings.continent then
		return "Rare pins are shown", "This map shows only rares that are up, due or wanted. Open a zone to see every rare, or turn on \"Show every rare on continent maps\" in the options."
	end
	return "Rare pins are off for this map", "Open a zone to see its rares, or turn on \"Show every rare on continent maps\" in the options."
end

local function CreateToggle()
	local parent = WorldMapFrame.ScrollContainer or WorldMapFrame
	local button = CreateFrame("Button", "BetterRareSpawnsMapToggle", parent)
	Style.Medallion(button, 31)
	button:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 8, 8)
	button:SetFrameLevel(parent:GetFrameLevel() + 50)
	button:SetHighlightTexture(Style.TEX.ringHighlight, "ADD")
	button.icon:SetVertexColor(0.1, 0.1, 0.1)

	local function Update()
		if Settings().enabled then
			button.fill:SetVertexColor(1, 0.82, 0)
			button:SetAlpha(1)
		else
			button.fill:SetVertexColor(0.45, 0.45, 0.45)
			button:SetAlpha(0.7)
		end
	end

	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:SetScript("OnClick", function(_, mouseButton)
		if mouseButton == "RightButton" then
			ns.Fire("OPEN_OPTIONS")
		elseif IsShiftKeyDown() then
			ns.Fire("OPEN_JOURNAL")
		else
			Settings().enabled = not Settings().enabled
			ns.Fire("SETTINGS_CHANGED")
		end
	end)
	local hovered = false
	local function ShowTip()
		local settings = Settings()
		GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
		GameTooltip:SetText("Better Rare Spawns")
		-- Say what the map shows now: a click that changes nothing visible
		-- (a map with no pins to show) would otherwise look broken.
		local what, note = MapPins.Describe(WorldMapFrame:GetMapID(), settings)
		GameTooltip:AddLine(what, 1, 0.82, 0)
		if note then
			GameTooltip:AddLine(note, 0.7, 0.7, 0.7, true)
		end
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("Click: show / hide rare pins", 1, 1, 1)
		GameTooltip:AddLine("Shift-click: rare journal", 1, 1, 1)
		GameTooltip:AddLine("Right-click: options", 1, 1, 1)
		GameTooltip:Show()
	end
	button:SetScript("OnEnter", function()
		hovered = true
		ShowTip()
	end)
	button:SetScript("OnLeave", function()
		hovered = false
		GameTooltip:Hide()
	end)

	ns.Listen("SETTINGS_CHANGED", function()
		Update()
		if hovered then
			ShowTip() -- the click just changed what it says
		end
	end)
	Update()
	toggle = button
end

--- Joins OpenMap when it is installed: its menu gets our switch, and its view
-- tells us when to redraw. Safe to call again; does nothing without OpenMap.
function MapPins.HookOpenMap()
	local api = OpenMap()
	if not api or openMapHooked then
		return
	end
	openMapHooked = true

	if type(api.RegisterCallback) == "function" then
		pcall(api.RegisterCallback, MapPins, "OpenMap_StitchedChanged", function()
			MapPins.Refresh()
		end)
		-- The view moved or zoomed: resize now, and let the throttled redraw
		-- bring in the zones that came into view.
		pcall(api.RegisterCallback, MapPins, "OpenMap_ViewChanged", function()
			ns.SafeCall(Rescale)
			dirty = true
		end)
	end

	if type(api.RegisterMenuToggle) == "function" then
		pcall(api.RegisterMenuToggle, "BetterRareSpawns", {
			id = "pins",
			label = "Rare spawns",
			section = "BetterRareSpawns",
			icon = "Interface\\Icons\\INV_Misc_Spyglass_02",
			get = function()
				return Settings().enabled and true or false
			end,
			set = function(on)
				Settings().enabled = on and true or false
				ns.Fire("SETTINGS_CHANGED")
			end,
			onRightClick = function()
				ns.Fire("OPEN_OPTIONS")
			end,
			rightClickTip = "BetterRareSpawns options",
		})
		-- Its buttons show our setting: tell it when that changes elsewhere.
		ns.Listen("SETTINGS_CHANGED", function()
			if type(api.RefreshMenuToggles) == "function" then
				pcall(api.RefreshMenuToggles)
			end
		end)
	end
end

local function Setup()
	if overlay or not WorldMapFrame then
		return
	end
	canvas = (WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child)
		or (WorldMapFrame.GetCanvasContainer and WorldMapFrame:GetCanvasContainer())
	if not canvas then
		return
	end

	overlay = CreateFrame("Frame", "BetterRareSpawnsMapOverlay", canvas)
	overlay:SetAllPoints(canvas)
	overlay:SetFrameLevel(canvas:GetFrameLevel() + 10)

	-- Redraw at most twice a second, and only when something changed. A slow
	-- tick also keeps colours honest as timers run out.
	local elapsed, slow = 0, 0
	overlay:SetScript("OnUpdate", function(_, delta)
		elapsed = elapsed + delta
		slow = slow + delta
		if slow >= 10 then
			slow = 0
			dirty = true
		end
		if expandID and GetTime() > expandUntil then
			dirty = true -- the hovered rare's extra pins have had their time
		end
		if dirty and elapsed >= 0.5 then
			elapsed = 0
			MapPins.Refresh()
		end
	end)
	overlay:SetScript("OnShow", MapPins.Refresh)
	overlay:SetScript("OnHide", function()
		HideOwnCard()
	end)


	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("MapCanvas.MapSet", function()
			MapPins.Refresh()
		end, MapPins)
	end
	if WorldMapFrame.OnMapChanged then
		-- Not every client announces MapCanvas.MapSet. Where both arrive, the
		-- second finds the map already drawn.
		hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
			if WorldMapFrame:GetMapID() ~= drawnMap then
				MapPins.Refresh()
			end
		end)
	end
	if WorldMapFrame.OnCanvasScaleChanged then
		-- Fires on every step of a smooth zoom: keep that cheap.
		hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", function()
			ns.SafeCall(Rescale)
		end)
	end

	CreateToggle()
	MapPins.HookOpenMap()
	MapPins.Refresh()
end

ns.Listen("READY", function()
	Setup()
	if not overlay then
		-- The map UI is not there yet on some clients: try again when it loads.
		ns.OnEvent("ADDON_LOADED", Setup)
	end
end)

ns.Listen("RARES_CHANGED", MapPins.MarkDirty)
ns.Listen("RARE_UPDATED", MapPins.MarkDirty)
ns.Listen("TRACK_CHANGED", MapPins.MarkDirty)
ns.Listen("WANTED_CHANGED", MapPins.MarkDirty)
ns.Listen("SETTINGS_CHANGED", function()
	MapPins.Refresh()
end)
