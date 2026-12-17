-- Behaviour checks, run by tests/run.py after the addon is loaded.
-- Globals provided by the runner: T (stub controls), ns (addon namespace).

local passed, failed = 0, 0
local function check(label, condition, detail)
	if condition then
		passed = passed + 1
	else
		failed = failed + 1
		print("FAIL  " .. label .. (detail and ("  -> " .. tostring(detail)) or ""))
	end
end
local function section(name)
	print("-- " .. name)
end

local function Guid(npcID, spawn, zone)
	return string.format("Creature-0-4444-0-%s-%d-%s", zone or "77", npcID, spawn or "00001A2B3C")
end

-------------------------------------------------------------------------------
section("startup")
T.unknownEvents = { NOT_AN_EVENT = true }
check("an event this client does not know is skipped", ns.OnEvent("NOT_AN_EVENT", function() end) == false)
T.Fire("ADDON_LOADED", "BetterRareSpawns")
T.Fire("PLAYER_LOGIN")
check("saved variables created", type(BetterRareSpawnsDB) == "table" and ns.db == BetterRareSpawnsDB)
check("defaults applied", ns.db.settings.alerts.cooldown == 300)
do -- older saved variables: the camp bar's old default is not kept
	local current = BetterRareSpawnsDB
	BetterRareSpawnsDB = { schema = 2, settings = { camp = { enabled = true }, scan = { range = 90 } } }
	ns.DB.Load()
	check("schema 3 turns the automatic camp bar off", ns.db.settings.camp.enabled == false and ns.db.settings.scan.range == 90)
	BetterRareSpawnsDB = current
	ns.db = current
end
check("slash command registered", type(SlashCmdList.BETTERRARESPAWNS) == "function")
T.addons = { RareScanner = true }
ns.Welcome.Show(false)
local function Said(pattern, from)
	local n = 0
	for i = (from or 0) + 1, #T.chat do
		if tostring(T.chat[i]):find(pattern) then n = n + 1 end
	end
	return n
end
check("first login greets once", Said("opens the rare journal") == 1)
check("missing database is pointed out", Said("No rare database found") == 1)
check("unbound scan key is pointed out", Said("scan key|r is not bound") == 1)
check("a second rare addon is pointed out", Said("RareScanner is also running") == 1)
T.addons = nil
local afterWelcome = #T.chat
check("problems are not repeated the same day", ns.Welcome.Show(false) == 0 and #T.chat == afterWelcome)

-------------------------------------------------------------------------------
section("QuestieDB import")
local questie = {
	[100] = { name = "Old Rare", minLevel = 11, maxLevel = 12, maxLevelHealth = 420, subName = "The Ancient", rank = 4, spawns = { [12] = { { 40, 40 }, { 40.5, 40.2 }, { 70, 20 } } } },
	[101] = { name = "Elite Rare", maxLevel = 25, rank = 2, questStarts = { 501 }, spawns = { [44] = { { 30, 30 } }, [999] = { { 1, 1 } } } },
	[102] = { name = "Plain Wolf", maxLevel = 5, spawns = { [12] = { { 10, 10 } } } },
	[103] = { name = "Dungeon Rare", maxLevel = 20, rank = 4, spawns = { [12] = { { -1, -1 } } } },
}
NpcDB = {
	GetAllIds = function() return { 100, 101, 102, 103 } end,
	Get = function(id, key) return questie[id] and questie[id][key] end,
}
LibQuestieDB = { contractVersion = 4, Support = { Get = function()
	return { private = { areaIdToUiMapId = "return { [12] = 1429, [44] = 1433 }" } }
end } }
local questieItems = {
	[9001] = { npcDrops = { 100 } },
	[9002] = { npcDrops = { 100, 101, 102 }, startQuest = 502 },
	[9003] = { npcDrops = { 102 } }, -- only a normal mob drops it
	[9004] = {}, -- no droppers
}
ItemDB = {
	GetAllIds = function() return { 9001, 9002, 9003, 9004 } end,
	Get = function(id, key) return questieItems[id] and questieItems[id][key] end,
}
QuestDB = { Get = function(id, key)
	return key == "name" and ({ [501] = "The Elite Menace", [502] = "A Worn Pelt" })[id] or nil
end }
T.items[9001] = { "Ancient Fang", 3 }
T.items[9002] = { "Worn Pelt", 1 }
T.Advance(5)
check("rares imported, normal mobs skipped", ns.Rares.Count() == 3, ns.Rares.Count())
local old = ns.Rares.Get(100)
check("area id mapped to ui map", old and old.spawns[1429] ~= nil)
check("close spawn points merged", old and #old.spawns[1429] == 4, old and #old.spawns[1429])
check("rank translated", ns.Rares.Get(101).rank == "rareelite")
check("unmappable area dropped", ns.Rares.Get(101).spawns[999] == nil)
check("instance marker coords dropped", next(ns.Rares.Get(103).spawns) == nil or #ns.Rares.Get(103).spawns[1429] == 0)
check("extra creature details imported", old.minLevel == 11 and old.health == 420 and old.sub == "The Ancient")
check("level shown as a range", ns.Rares.LevelText(100) == "11-12" and ns.Rares.LevelText(101) == "25")
local drops = ns.Rares.Drops(100)
check("drops imported per rare", #drops == 2 and drops[1].id == 9001 and drops[2].id == 9002, #drops)
check("drops of normal mobs ignored", #ns.Rares.Drops(102) == 0 and ns.db.imported.drops[102] == nil)
check("dungeon rare flagged with its instance", ns.Rares.Get(103).dungeon == "Elwynn Forest", ns.Rares.Get(103).dungeon)
check("quests started by a rare imported", ns.Rares.Get(101).quests and ns.Rares.Get(101).quests[1] == 501
	and ns.Rares.QuestName(501) == "The Elite Menace")
check("quest-starting drops imported", ns.Rares.QuestFromItem(9002) == 502 and ns.Rares.QuestName(502) == "A Worn Pelt"
	and ns.Rares.QuestFromItem(9001) == nil)
local key = ns.db.imported.key
check("second import is skipped while the cache is current", ns.Rares.ImportQuestie(false) == false and ns.db.imported.key == key)

-------------------------------------------------------------------------------
section("detection and learning")
local seen = {}
ns.Listen("RARE_SEEN", function(npcID, info) seen[#seen + 1] = { id = npcID, info = info } end)

T.units.nameplate1 = { guid = Guid(555, "AAAAAAAAA1"), name = "Brand New Rare", level = 14, class = "rare", type = "Beast" }
T.player.x, T.player.y = 0.25, 0.75
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check("unknown rare learned from classification", ns.Rares.Get(555) ~= nil)
check("learned at player position", ns.Rares.Get(555) and ns.Rares.Get(555).spawns[1429][1] == 25)
check("sighting announced", #seen == 1 and seen[1].id == 555 and seen[1].info.newSpawn == true)
check("shard tracked", ns.currentShard == "4444-0-77")
check("alert sound played", T.sound == 8959)
check("alert card targets by exact name",
	BetterRareSpawnsAlert and BetterRareSpawnsAlert:GetAttribute("macrotext") == "/cleartarget\n/targetexact Brand New Rare")
check("alert card visible", BetterRareSpawnsAlert:IsShown())
ns.Fire("RARE_DIED", 555, "4444-0-88", GetServerTime(), false, true)
check("a death on another layer leaves the card", BetterRareSpawnsAlert:IsShown())
check("sighting shared with guild", #T.sent == 0) -- queued, not sent yet
T.Advance(3)
check("sighting sent after the send delay", #T.sent == 1 and T.sent[1][3] == "GUILD" and T.sent[1][2]:find("^S:555:1429:250:750:"), T.sent[1] and T.sent[1][2])

T.units.nameplate2 = { guid = Guid(9001), name = "Boring Boar", level = 5, class = "normal" }
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate2")
check("normal creatures ignored", ns.Rares.Get(9001) == nil and #seen == 1)

T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check("repeat sighting does not re-alert", #seen == 2 and seen[2].info.newSpawn == false)

T.units.mouseover = { secret = true }
T.Fire("UPDATE_MOUSEOVER_UNIT")
check("secret values are ignored without errors", #T.errors == 0, T.errors[1])
T.units.mouseover = nil

-------------------------------------------------------------------------------
section("respawn learning")
local R = ns.Respawn
check("state up after sighting", R.GetState(555).state == "up")

T.Fire("UNIT_DIED", Guid(555, "AAAAAAAAA1"))
check("death recorded", R.GetState(555).state == "killed", R.GetState(555).state)
check("alert dismissed on death", not BetterRareSpawnsAlert:IsShown())
T.Fire("PARTY_KILL", "Player-1", Guid(555, "AAAAAAAAA1"))
check("duplicate death not double counted", R.GetRecord(555).kills == 1)

T.Advance(1200)
T.units.nameplate1.guid = Guid(555, "BBBBBBBBB2")
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
local low, high, count = R.GetWindow(555)
check("respawn sample learned from death -> new spawn", count == 1 and low and low <= 1200 and high >= 1200, tostring(low) .. "-" .. tostring(high))
check("up again", R.GetState(555).state == "up")

T.Fire("UNIT_DIED", Guid(555, "BBBBBBBBB2"))
T.Advance(600)
local state = R.GetState(555)
check("dead with countdown before the window", state.state == "dead" and state.opensIn and state.opensIn > 0, state.state)
T.Advance(600)
check("window open around the learned time", R.GetState(555).state == "window", R.GetState(555).state)
T.Advance(3000)
check("overdue past the window", R.GetState(555).state == "overdue", R.GetState(555).state)

-- A zone change in between must not produce a sample.
T.Fire("ZONE_CHANGED_NEW_AREA")
T.units.nameplate1.guid = Guid(555, "CCCCCCCCC3")
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
check("no sample when the player left the zone", select(3, R.GetWindow(555)) == 1)

-- Nor must time spent on another layer: the respawn there was not watched.
T.Fire("UNIT_DIED", Guid(555, "CCCCCCCCC3"))
T.units.nameplate2 = { guid = Guid(9001, nil, "88"), name = "Boring Boar", level = 5, class = "normal" }
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate2") -- moved to layer 88
T.Advance(7200)
T.units.nameplate1.guid = Guid(555, "DDDDDDDDD5")
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1") -- and back
check("no sample across a stay on another layer", select(3, R.GetWindow(555)) == 1, select(3, R.GetWindow(555)))
T.units.nameplate2 = nil

check("corpse counts as a death", (function()
	T.units.mouseover = { guid = Guid(100, "DDDDDDDDD4"), name = "Old Rare", class = "rare", dead = true }
	T.Fire("UPDATE_MOUSEOVER_UNIT")
	T.units.mouseover = nil
	return R.GetState(100).state == "killed"
end)())

check("outliers trimmed from the window", (function()
	for _, s in ipairs({ 1000, 1100, 1050, 1150, 1020, 5000 }) do R.AddSample(100, s) end
	local _, top = R.GetWindow(100)
	return top == 1150
end)())
check("absurd samples rejected", R.AddSample(100, 5) == false and R.AddSample(100, 9999999) == false)

-------------------------------------------------------------------------------
section("sharing")
local before = #seen
ns.Share.OnMessage("BRS1", "S:777:1433:300:300:4444-0-77:rareelite:Shared Rare", "GUILD", "Friend-Realm")
check("shared sighting learned and announced", ns.Rares.Get(777) and #seen == before + 1 and seen[#seen].info.by == "Friend")
check("shared rank kept", ns.Rares.Get(777).rank == "rareelite")
ns.Share.OnMessage("BRS1", "S:778:1433:99999:300:x:rare:Bad", "GUILD", "Friend-Realm")
check("out of range coordinates rejected", ns.Rares.Get(778) == nil)
ns.Share.OnMessage("BRS1", "S:777:1433:300:300:x:rare:Me", "GUILD", "Tester-Realm")
check("own messages ignored", #seen == before + 1)
ns.Share.OnMessage("BRS1", "D:777:4444-0-77:120", "GUILD", "Friend-Realm")
check("a death older than the last sighting does not hide it", R.GetState(777).state == "up")
T.Advance(300)
ns.Share.OnMessage("BRS1", "D:777:4444-0-77:120", "GUILD", "Friend-Realm")
check("shared death updates the timer", R.GetState(777).state == "killed" and R.GetRecord(777).kills == 0)
ns.Share.OnMessage("BRS1", "garbage", "GUILD", "Friend-Realm")
ns.Share.OnMessage("BRS1", T.SECRET, "GUILD", "Friend-Realm")
ns.db.settings.share.receive = false
ns.Share.OnMessage("BRS1", "S:779:1433:300:300:x:rare:Off", "GUILD", "Friend-Realm")
check("receive switch respected", ns.Rares.Get(779) == nil)
ns.db.settings.share.receive = true

ns.Share.OnMessage("BRS1", "S:1e999:1433:300:300:?:rare:Inf", "GUILD", "Friend-Realm")
ns.Share.OnMessage("BRS1", "S:780.5:1433:300:300:?:rare:Frac", "GUILD", "Friend-Realm")
check("non-integer npc ids rejected", ns.Rares.Get(math.huge) == nil and ns.Rares.Get(780.5) == nil and ns.db.timers[math.huge] == nil)
ns.Share.OnMessage("BRS1", "S:781:1433:300:300:?:rare:Whispered", "WHISPER", "Stranger-Realm")
check("whispers ignored", ns.Rares.Get(781) == nil)
ns.Share.OnMessage("BRS1", "S:782:1433:300:300:?:rare:|TInterface\\Big:9999|t", "GUILD", "Friend-Realm")
check("names with UI escapes rejected", ns.Rares.Get(782) == nil)
ns.Share.OnMessage("BRS1", "S:784:1433:300:300:?:rare:Foo\n/run Evil()", "GUILD", "Friend-Realm")
check("names with a line break (a second macro command) rejected", ns.Rares.Get(784) == nil)
ns.Share.OnMessage("BRS1", "D:777:junk-shard:10", "GUILD", "Friend-Realm")
check("malformed shard rejected", R.GetRecord(777).deaths["junk-shard"] == nil)
ns.db.settings.detect.learn = false
ns.Share.OnMessage("BRS1", "S:783:1433:300:300:?:rare:NoLearn", "GUILD", "Friend-Realm")
check("learn switch covers shared rares", ns.Rares.Get(783) == nil)
ns.db.settings.detect.learn = true
ns.Share.OnMessage("BRS1", "W:777:1200:1800", "GUILD", "Friend-Realm")
check("shared window used while nothing is measured", select(3, R.GetWindow(777)) == 0
	and ns.Status.WindowText(777):find("from guild"))
R.AddSample(777, 1500)
check("own sample replaces a shared window", select(3, R.GetWindow(777)) == 1)
-- Someone else's sample may refine a measured window, not move it far.
ns.Share.OnMessage("BRS1", "R:777:60", "GUILD", "Stranger-Realm")
check("a peer sample far from the measured window is dropped", select(3, R.GetWindow(777)) == 1 and R.GetWindow(777) > 1000)
ns.Share.OnMessage("BRS1", "R:777:1600", "GUILD", "Ally-Realm")
check("a peer sample near it is taken", select(3, R.GetWindow(777)) == 2)
ns.Share.OnMessage("BRS1", "R:101:900", "GUILD", "Stranger-Realm")
check("with nothing measured here it only stands in as a shared window",
	select(3, R.GetWindow(101)) == 0 and #R.GetRecord(101).samples == 0, select(3, R.GetWindow(101)))
-- A share about the living rare that arrives just after its death is stale.
T.Advance(60)
ns.Share.OnMessage("BRS1", "D:777:4444-0-77:0", "GUILD", "Friend-Realm")
local seenLate = #seen
ns.Share.OnMessage("BRS1", "S:777:1433:300:300:4444-0-77:rareelite:Shared Rare", "GUILD", "Ally-Realm")
check("late sighting does not undo a fresh death", R.GetState(777, "4444-0-77").state ~= "up", R.GetState(777, "4444-0-77").state)
check("and raises no alert", #seen == seenLate)
-- A sighting on another layer leaves this layer's timer alone.
T.Advance(60)
ns.Share.OnMessage("BRS1", "S:777:1433:300:300:4444-0-88:rareelite:Shared Rare", "GUILD", "Ally-Realm")
check("other layer sighting keeps this layer's timer", R.GetState(777, "4444-0-77").state ~= "up", R.GetState(777, "4444-0-77").state)

-------------------------------------------------------------------------------
section("scan key")
T.player.x, T.player.y = 0.40, 0.40
local text, covered = ns.Scan.BuildMacro()
check("scan macro targets nearby rares", text:find("/targetexact Old Rare", 1, true) ~= nil, text)
check("far rares left out", text:find("Brand New Rare", 1, true) == nil, text)
check("scan macro within the length limit", #text <= 255 and covered >= 1)
T.Advance(3)
check("secure button carries the macro", BetterRareSpawnsScan:GetAttribute("macrotext") == text)

check("scan macro is made at first login", #T.macros == 1 and T.macros[1].name == "BRS Scan"
	and ns.db.scanMacroMade == true and Said("Made a macro called") == 1)
T.macros = {}
check("a deleted macro is not made again by itself", ns.Scan.AutoMacro() == false and #T.macros == 0)
ns.db.scanMacroMade = nil
T.macrosFull = true
check("no macro by itself when the list is full", ns.Scan.AutoMacro() == false and #T.macros == 0
	and ns.db.scanMacroMade == nil)
T.macrosFull = nil
T.combat = true
check("no macro by itself in combat", ns.Scan.AutoMacro() == false and #T.macros == 0)
T.combat = false
SlashCmdList.BETTERRARESPAWNS("macro")
check("scan macro is made and picked up", #T.macros == 1 and T.cursorMacro == 1
	and T.macros[1].body:find("/click BetterRareSpawnsScan", 1, true) ~= nil)
T.cursorMacro = nil
SlashCmdList.BETTERRARESPAWNS("macro")
check("asking again reuses the macro", #T.macros == 1 and T.cursorMacro == 1)
T.combat = true
T.cursorMacro = nil
check("no macro in combat", ns.Scan.PickupMacro() == false and T.cursorMacro == nil)
T.combat = false
T.macros, T.macrosFull = {}, true
check("full macro list is reported", ns.Scan.PickupMacro() == false and #T.macros == 0)
T.macrosFull = nil

for i = 1, 40 do
	ns.Rares.Learn(2000 + i, { name = "Crowded Rare Number " .. i, rank = "rare", map = 1429, x = 40 + (i % 5), y = 40 + i })
end
ns.db.settings.scan.range = 400
text = ns.Scan.BuildMacro()
check("long lists are cut at a line boundary", #text <= 255 and not text:find("\n$") and text:find("^/targetexact "), #text)

-------------------------------------------------------------------------------
section("map pins")
T.mapShown = 1429
ns.db.settings.map.compact = false
ns.MapPins.Refresh()
local function VisiblePins()
	local n = 0
	for _, frame in ipairs(T.frames) do
		if frame.items and frame.__parent == BetterRareSpawnsMapOverlay and frame:IsShown() then n = n + 1 end
	end
	return n
end
local zoomedOut = VisiblePins()
check("pins drawn on the zone map", zoomedOut > 0, zoomedOut)
T.canvasScale = 6
ns.MapPins.Refresh()
check("zooming in splits clustered pins", VisiblePins() >= zoomedOut, VisiblePins() .. " vs " .. zoomedOut)
T.canvasScale = 1

T.mapShown = 1415
ns.MapPins.Refresh()
check("continent map shows only active rares", VisiblePins() >= 1 and VisiblePins() < zoomedOut, VisiblePins())

ns.db.settings.map.enabled = false
ns.Fire("SETTINGS_CHANGED")
check("map toggle hides every pin", VisiblePins() == 0)
ns.db.settings.map.enabled = true
T.mapShown = 1429
ns.Fire("SETTINGS_CHANGED")

-- Hover and click a pin.
local pin
for _, frame in ipairs(T.frames) do
	if frame.items and frame.__parent == BetterRareSpawnsMapOverlay and frame:IsShown() then pin = frame break end
end
pin.__scripts.OnEnter(pin)
check("hover card opens", BetterRareSpawnsCard:IsShown())
T.Update(1.1)
pin.__scripts.OnLeave(pin)
check("hover card closes on leave", not BetterRareSpawnsCard:IsShown())
pin.__scripts.OnClick(pin)
check("click sets a waypoint and tracks", T.waypoint ~= nil and ns.tracked and ns.tracked.id == pin.items[1].id)
pin.__scripts.OnClick(pin)
check("clicking the tracked pin again stops tracking", T.waypoint == nil and ns.tracked == nil)
pin.__scripts.OnClick(pin)
T.alt = true
local hiddenID = pin.items[1].id
pin.__scripts.OnClick(pin)
T.alt = false
check("alt-click hides the rare", ns.Rares.IsIgnored(hiddenID))
ns.Rares.SetIgnored(hiddenID, false)
ns.Status.ClearWaypoint()

-- One pin per rare: a rare with several spawn points shows one until hovered.
local function PinsOf(npcID)
	local n = 0
	for _, frame in ipairs(T.frames) do
		if frame.items and frame.__parent == BetterRareSpawnsMapOverlay and frame:IsShown() then
			for _, item in ipairs(frame.items) do
				if item.id == npcID then n = n + 1 end
			end
		end
	end
	return n
end
local function PinOf(npcID)
	for _, frame in ipairs(T.frames) do
		if frame.items and frame.__parent == BetterRareSpawnsMapOverlay and frame:IsShown() and frame.items[1].id == npcID then
			return frame
		end
	end
end
ns.Rares.Learn(777, { name = "Wide Roamer", level = 20, rank = "rare", map = 1429, x = 10, y = 10 })
ns.Rares.Learn(777, { map = 1429, x = 80, y = 15 })
ns.Rares.Learn(777, { map = 1429, x = 20, y = 85 })
T.canvasScale = 6
ns.MapPins.Refresh()
check("every spawn point drawn when the option is off", PinsOf(777) == 3, PinsOf(777))
ns.db.settings.map.compact = true
ns.MapPins.Refresh()
check("one pin per rare when it is on", PinsOf(777) == 1, PinsOf(777))
local roamer = PinOf(777)
roamer.__scripts.OnEnter(roamer)
check("hovering brings in the other spawn points", PinsOf(777) == 3 and BetterRareSpawnsCard:IsShown(), PinsOf(777))
roamer = PinOf(777)
roamer.__scripts.OnLeave(roamer)
T.Advance(1)
T.Update(0.6)
check("they stay a moment after the cursor leaves", PinsOf(777) == 3, PinsOf(777))
T.Advance(4)
T.Update(0.6)
check("then fold back to one", PinsOf(777) == 1, PinsOf(777))
local plain, skull = PinOf(777), PinOf(101)
check("a rare is a plain disc", plain and not plain.icon:IsShown())
T.canvasScale = 1
ns.db.settings.map.compact = false
ns.MapPins.Refresh()

-------------------------------------------------------------------------------
section("minimap across a zone border")
local function MinimapDots()
	local ids = {}
	for _, frame in ipairs(T.frames) do
		if frame.item and frame.__parent == BetterRareSpawnsMinimap and frame:IsShown() then
			ids[frame.item.id] = (ids[frame.item.id] or 0) + 1
		end
	end
	return ids
end
-- 778 lives 60 yards inside Redridge; the player stands 60 yards short of
-- the border in Elwynn. Elwynn and Redridge are 3000 yards wide.
ns.Rares.Learn(778, { name = "Border Lurker", level = 22, rank = "rare", map = 1433, x = 2, y = 50 })
check("zone maps are related through world coordinates", math.abs((ns.Util.ToMap(1433, 2, 50, 1429)) - 102) < 0.01, ns.Util.ToMap(1433, 2, 50, 1429))
T.player.map, T.player.x, T.player.y = 1429, 0.98, 0.50
T.Update(6)
T.Update(0.2)
check("a rare just across the border is on the minimap", MinimapDots()[778] == 1, MinimapDots()[778])
T.player.x = 0.50
T.Update(6)
T.Update(0.2)
check("and gone when it is far away", MinimapDots()[778] == nil, MinimapDots()[778])
ns.Rares.Forget(778)
ns.Rares.Forget(777)
check("test rares forgotten", ns.Rares.Get(777) == nil and ns.Rares.Get(778) == nil)

-------------------------------------------------------------------------------
section("commands and windows")
SlashCmdList.BETTERRARESPAWNS("list")
check("list opens", BetterRareSpawnsTracker and BetterRareSpawnsTracker:IsShown())
SlashCmdList.BETTERRARESPAWNS("config")
check("options open", BetterRareSpawnsOptions and BetterRareSpawnsOptions:IsShown())
SlashCmdList.BETTERRARESPAWNS("unhide")
check("unhide restores rares", not ns.Rares.IsIgnored(hiddenID))
SlashCmdList.BETTERRARESPAWNS("find old")
check("find tracks by partial name", ns.tracked and ns.tracked.id == 100)
SlashCmdList.BETTERRARESPAWNS("stats")
SlashCmdList.BETTERRARESPAWNS("test")
SlashCmdList.BETTERRARESPAWNS("help")
SlashCmdList.BETTERRARESPAWNS("nonsense")

-- Click through every option once.
for _, frame in ipairs(T.frames) do
	if frame.__parent == BetterRareSpawnsOptions and frame.Update and frame.__scripts.OnClick then
		frame.__scripts.OnClick(frame, "LeftButton")
		frame.__scripts.OnClick(frame, "RightButton")
	end
end
ns.DB.ResetSettings()
check("settings reset", ns.db.settings.alerts.enabled == true and ns.db.settings.map.scale == 1.0)

-------------------------------------------------------------------------------
section("journal")
local Journal = ns.Journal
Journal.Toggle(false) -- the options test above pressed its "Rare Journal" button
SlashCmdList.BETTERRARESPAWNS("")
check("journal opens", BetterRareSpawnsJournal and BetterRareSpawnsJournal:IsShown())
local function Ids()
	local ids = {}
	for _, item in ipairs(Journal.GetList()) do ids[#ids + 1] = item.id end
	return table.concat(ids, ",")
end
local total = #Journal.GetList()
check("journal lists every rare", total == ns.Rares.Count(), total)
check("sorted by level", Journal.GetList()[1].level <= Journal.GetList()[total].level, Ids())

Journal.SetSearch("old")
check("search by name", Ids() == "100", Ids())
Journal.SetSearch("redridge")
local function AllIn(mapID)
	if #Journal.GetList() == 0 then return false end
	for _, item in ipairs(Journal.GetList()) do
		if not ns.Rares.Get(item.id).spawns[mapID] then return false end
	end
	return true
end
check("search by zone", AllIn(1433) and Ids():find("101"), Ids())
Journal.SetSearch("25")
check("search by level", Ids():find("101") and #Journal.GetList() < total, Ids())
Journal.SetSearch("ancient fang")
check("search by drop", Ids() == "100", Ids())
Journal.SetSearch("")

Journal.SetFilter("zone", 1433)
check("zone filter", AllIn(1433) and Ids():find("101"), Ids())
Journal.SetFilter("zone", false)
Journal.SetFilter("level", "21-30")
check("level filter", Ids() == "101", Ids())
Journal.SetFilter("level", "any")

Journal.SetFilter("tab", "mine")
local mine = true
for _, item in ipairs(Journal.GetList()) do
	if not ns.Rares.Get(item.id).learned then mine = false end
end
check("seen-by-you tab", mine and #Journal.GetList() >= 1, Ids())
Journal.SetFilter("tab", "zone")
local here = true
for _, item in ipairs(Journal.GetList()) do
	if not ns.Rares.Get(item.id).spawns[1429] then here = false end
end
check("this-zone tab", here and #Journal.GetList() >= 1, Ids())
ns.Rares.SetIgnored(103, true)
Journal.SetFilter("tab", "hidden")
check("hidden tab", Ids() == "103", Ids())
ns.Rares.SetIgnored(103, false)
Journal.SetFilter("tab", "all")
Journal.SetFilter("sort", "name")
check("sort by name", Journal.GetList()[1].name <= Journal.GetList()[2].name, Ids())
Journal.SetFilter("sort", "status")
Journal.SetFilter("sort", "level")

Journal.Select(100)
check("detail page opens", Journal.Selected() == 100)
T.Update(1.1)
T.Fire("GET_ITEM_INFO_RECEIVED", 9001, true)
T.Advance(1)
-- Use every button on the detail page.
for _, frame in ipairs(T.frames) do
	if frame.__template == "UIPanelButtonTemplate" and frame.__scripts.OnClick and frame.__text
		and (frame.__text == "Show on Map" or frame.__text == "Waypoint" or frame.__text == "Link") then
		frame.__scripts.OnClick(frame, "LeftButton")
	end
end
check("journal waypoint tracks the rare", ns.tracked and ns.tracked.id == 100)
BetterRareSpawnsJournal.__scripts.OnMouseWheel(BetterRareSpawnsJournal, -1)
check("wheel steps to the next rare", Journal.Selected() ~= 100 and Journal.Selected() ~= nil, Journal.Selected())
Journal.Select(nil)
check("back returns to the list", Journal.Selected() == nil)
BetterRareSpawnsJournal.__scripts.OnMouseWheel(BetterRareSpawnsJournal, -1)
BetterRareSpawnsJournal.__scripts.OnMouseWheel(BetterRareSpawnsJournal, 1)

Journal.SetFilter("level", "61+")
check("empty result is fine", #Journal.GetList() == 0)
Journal.Open(101)
check("opening a rare clears filters that hide it", Journal.Selected() == 101 and Journal.GetFilter().level == "any")
T.ctrl = true
pin.__scripts.OnClick(pin)
T.ctrl = false
check("ctrl-click on a pin opens its page", Journal.Selected() == pin.items[1].id, Journal.Selected())
ns.MapPins.Focus(100)
Journal.Toggle(false)
check("journal closes", not BetterRareSpawnsJournal:IsShown())
check("no Lua errors in the journal", #T.errors == 0, T.errors[1])

-------------------------------------------------------------------------------
section("kill log")
local Hunt = ns.Hunt
local killsBefore = Hunt.Kills(100)
T.Fire("PARTY_KILL", "Player-1-0001", Guid(100, "KILL000001"))
check("group kill counts once", Hunt.Kills(100) == killsBefore + 1, Hunt.Kills(100))
T.Fire("PARTY_KILL", "Player-1-0001", Guid(100, "KILL000001"))
check("same creature is not counted twice", Hunt.Kills(100) == killsBefore + 1)
T.Fire("UNIT_DIED", Guid(101, "KILL000002"))
check("a death merely witnessed is not a kill", Hunt.Kills(101) == 0)
local killed, known = Hunt.Progress()
check("progress counts rares, not kills", killed >= 1 and killed < known and known == ns.Rares.Count(), killed .. "/" .. known)
Journal.Toggle(true)
Journal.SetFilter("level", "any")
Journal.SetFilter("tab", "todo")
check("not-killed tab leaves out killed rares", not Ids():find("100") and Ids():find("101"), Ids())

local zoneKilled, zoneTotal = Hunt.Progress(1429)
local expectKilled, expectTotal = 0, 0
for npcID, entry in pairs(ns.Rares.All()) do
	if entry.spawns[1429] then
		expectTotal = expectTotal + 1
		if Hunt.IsKilled(npcID) then expectKilled = expectKilled + 1 end
	end
end
check("zone progress counts the zone's rares", zoneTotal == expectTotal and zoneKilled == expectKilled and zoneTotal < known,
	zoneKilled .. "/" .. zoneTotal)
check("zone progress includes its killed rare", zoneKilled >= 1)

local allKilled, allTotal, allPercent = Journal.Progress()
check("not-killed tab still counts killed rares in its progress",
	allKilled >= 1 and allTotal == #Journal.GetList() + allKilled and allPercent == math.floor(allKilled / allTotal * 100),
	allKilled .. "/" .. allTotal .. " " .. allPercent .. "%")
Journal.SetFilter("tab", "all")
Journal.SetFilter("zone", 1429)
local fKilled, fTotal = Journal.Progress()
check("journal progress follows the zone filter", fKilled == zoneKilled and fTotal == zoneTotal, fKilled .. "/" .. fTotal)
Journal.SetFilter("zone", false)
Journal.SetFilter("level", "21-30")
fKilled, fTotal = Journal.Progress()
check("journal progress follows the level filter", fTotal == #Journal.GetList() and fTotal < allTotal and fKilled <= fTotal, fKilled .. "/" .. fTotal)
Journal.SetFilter("level", "any")
Journal.SetFilter("tab", "todo")

check("a rare can be marked as killed", Hunt.SetMarked(101, true) and Hunt.IsKilled(101) and Hunt.IsMarked(101) and Hunt.Kills(101) == 0)
check("a mark counts toward progress", (Hunt.Progress()) == killed + 1)
Journal.Refresh()
check("not-killed tab leaves out marked rares", not Ids():find("101"), Ids())
Journal.Select(101)
Journal.Select(nil)
check("marking twice changes nothing", not Hunt.SetMarked(101, true))
check("a logged kill cannot be unmarked", not Hunt.SetMarked(100, false) and Hunt.Kills(100) == killsBefore + 1)
check("a mark can be taken off", Hunt.SetMarked(101, false) and not Hunt.IsKilled(101) and (Hunt.Progress()) == killed)
Hunt.SetMarked(101, true)
T.Fire("PARTY_KILL", "Player-1-0001", Guid(101, "KILL000003"))
local markedKills, markedFirst = Hunt.Kills(101)
check("a real kill on a marked rare is logged", markedKills == 1 and markedFirst ~= nil and not Hunt.IsMarked(101))
check("a logged kill on a once-marked rare stays", not Hunt.SetMarked(101, false) and Hunt.IsKilled(101))
ns.db.kills[101] = nil
Journal.Refresh()

-------------------------------------------------------------------------------
section("wanted list")
check("nothing wanted at first", not Hunt.IsWanted(101))
Hunt.SetWanted(101, true)
Journal.SetFilter("tab", "wanted")
check("starred rare is wanted", Hunt.IsWanted(101) and Ids() == "101", Ids())
Hunt.SetWantedItem(9001, true)
Journal.Refresh()
check("a wanted drop makes its rare wanted", Hunt.IsWanted(100) and not Hunt.IsStarred(100) and Ids():find("100"), Ids())
Hunt.SetWantedItem(9001, false)
check("un-starring the drop releases the rare", not Hunt.IsWanted(100))
T.mapShown = 1415
ns.MapPins.Refresh()
local wantedOnContinent = false
for _, frame in ipairs(T.frames) do
	if frame.items and frame.__parent == BetterRareSpawnsMapOverlay and frame:IsShown() then
		for _, item in ipairs(frame.items) do
			if item.id == 101 then wantedOnContinent = true end
		end
	end
end
check("wanted rare stays on the continent map", wantedOnContinent)
T.mapShown = 1429

T.sound = nil
T.units.nameplate7 = { guid = Guid(101, "WANT000001"), name = "Elite Rare", level = 25, class = "rareelite" }
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate7")
T.Advance(1)
check("wanted rare plays the second alert sound", T.sound == 12889, T.sound)

-- Window watch: kill it, learn a 300 s respawn, wait for the window.
local R2 = ns.Respawn
R2.AddSample(101, 300)
T.Fire("UNIT_DIED", Guid(101, "WANT000001"))
T.Advance(10)
check("wanted rare is on its timer", R2.GetState(101).state == "dead", R2.GetState(101).state)
local chatBefore = #T.chat
T.sound = nil
T.Advance(400)
local opened = false
for i = chatBefore + 1, #T.chat do
	if tostring(T.chat[i]):find("spawn window just opened") then opened = true end
end
check("window opening is announced to the player", opened and T.sound == 12889, T.sound)
local repeats = 0
chatBefore = #T.chat
T.Advance(60)
for i = chatBefore + 1, #T.chat do
	if tostring(T.chat[i]):find("spawn window just opened") then repeats = repeats + 1 end
end
check("and only once", repeats == 0, repeats)

-------------------------------------------------------------------------------
section("announce")
local text = Hunt.AnnounceText(100)
check("announce line has name, level and place", text:find("^Rare: Old Rare %(11%-12%)") and text:find("Elwynn Forest"), text)
T.said = {}
check("goes to the guild when not grouped", Hunt.Announce(100) == "GUILD" and #T.said == 1 and T.said[1][2] == "GUILD")
check("no repeat within the gap", Hunt.Announce(100) == nil and #T.said == 1)
T.grouped = true
check("goes to the party when grouped", Hunt.Announce(101) == "PARTY" and T.said[2][2] == "PARTY")
T.grouped = false
check("general channel found by name", Hunt.Announce(555, "general") == "CHANNEL" and T.said[3][3] == 1, T.said[3] and T.said[3][3])

-------------------------------------------------------------------------------
section("guild sync")
T.sent = {}
T.Advance(3)
T.sent = {}
ns.Share.OnMessage("BRS1", "Q:1", "GUILD", "Newcomer-Realm")
T.Advance(60)
local sawZ, sawD, sawR = false, false, false
for _, message in ipairs(T.sent) do
	if message[3] == "GUILD" then
		if message[2] == "Z:1:Newcomer-Realm" then sawZ = true end
		if message[2]:find("^D:101:") then sawD = true end
		if message[2]:find("^W:101:%d+:%d+$") then sawR = true end
	end
end
check("a request is answered with recent deaths and windows", sawZ and sawD and sawR, #T.sent)
T.sent = {}
ns.Share.OnMessage("BRS1", "Q:1", "GUILD", "Other-Realm")
ns.Share.OnMessage("BRS1", "Z:1:Other", "GUILD", "Friend-Realm")
T.Advance(60)
check("stays quiet when someone else answers", #T.sent == 0, #T.sent)
ns.db.settings.share.sync = false
ns.Share.OnMessage("BRS1", "Q:1", "GUILD", "Third-Realm")
T.Advance(200)
check("sync can be turned off", #T.sent == 0, #T.sent)
ns.db.settings.share.sync = true
check("request goes out on demand", ns.Share.RequestSync() == true)
T.Advance(5)
check("request sent to the guild", T.sent[1] and T.sent[1][2] == "Q:1" and T.sent[1][3] == "GUILD")

-------------------------------------------------------------------------------
section("throttled and refused sends")
T.sent = {}
local attempts, results = 0, {}
T.sendResult = function(message)
	if message:find("^D:77%d:") then
		attempts = attempts + 1
		return table.remove(results, 1) or 0
	end
end
results = { 3, 8 } -- throttled twice, then accepted
ns.Fire("RARE_DIED", 771, "4444-0-77", GetServerTime(), false, false)
T.Advance(15)
check("a throttled message is sent again", attempts == 3 and #T.sent == 1 and T.sent[1][2]:find("^D:771:"), attempts)
attempts, results, T.sent = 0, { 10 }, {}
ns.Fire("RARE_DIED", 772, "4444-0-77", GetServerTime(), false, false)
T.Advance(15)
check("a refused message is dropped", attempts == 1 and #T.sent == 0, attempts)
attempts, results, T.sent = 0, { 3, 3, 3, 3, 3, 3, 3, 3 }, {}
ns.Fire("RARE_DIED", 773, "4444-0-77", GetServerTime(), false, false)
T.Advance(45)
check("retries give up", attempts == 5 and #T.sent == 0, attempts)
attempts, results = 0, {}
ns.Fire("RARE_DIED", 774, "4444-0-77", GetServerTime(), false, false)
T.Advance(5)
check("and the queue moves on", #T.sent == 1 and T.sent[1][2]:find("^D:774:"), #T.sent)
T.sendResult = nil

-------------------------------------------------------------------------------
section("creature details learned on sight")
T.units.mouseover = { guid = Guid(100, "FAM0000001"), name = "Old Rare", level = 12, class = "rare", type = "Beast", family = "Wolf" }
T.Fire("UPDATE_MOUSEOVER_UNIT")
check("pet family learned from the living creature", ns.Rares.Get(100).family == "Wolf", ns.Rares.Get(100).family)
T.units.mouseover = { guid = Guid(100, "FAM0000001"), name = "Old Rare", dead = true, tooltip = "Skinnable" }
T.Fire("UPDATE_MOUSEOVER_UNIT")
check("skinnable learned from the corpse tooltip", ns.Rares.Get(100).skin == "Skinning", ns.Rares.Get(100).skin)
T.units.mouseover = nil
Journal.SetFilter("tab", "pets")
check("beast family tab", Ids() == "100", Ids())
Journal.SetFilter("tab", "dungeon")
check("dungeon tab", Ids() == "103", Ids())
Journal.SetFilter("tab", "all")
Journal.SetSearch("wolf")
check("a search set from outside shows in the search box", BetterRareSpawnsJournal.search:GetText() == "wolf")
check("search by pet family", Ids() == "100", Ids())
Journal.SetSearch("")
Journal.Select(100)
Journal.Select(101)
Journal.Select(103)
Journal.Toggle(false)

-------------------------------------------------------------------------------
section("camp bar")
local Camp = ns.Camp
check("automatic camp bar is off by default", ns.db.settings.camp.enabled == false)
ns.db.settings.camp.enabled = true
Camp.Stop(false) -- earlier sections stood on spawn points long enough to raise it
local campChat = #T.chat
T.Advance(700) -- let earlier notices expire
T.player.map, T.player.x, T.player.y = 1433, 0.30, 0.30 -- on Elite Rare's spawn point
T.Advance(5)
local nearNotices, plateHint = 0, false
for i = campChat + 1, #T.chat do
	local line = tostring(T.chat[i])
	if line:find("Elite Rare") and line:find("spawns near here %-") then nearNotices = nearNotices + 1 end
end
local plateHints = 0
for i = 1, #T.chat do -- once per session, so it may have come earlier in the run
	if tostring(T.chat[i]):find("Enemy nameplates are off") then plateHints = plateHints + 1 end
end
plateHint = plateHints == 1
check("walking into a spawn area is announced once", nearNotices == 1, nearNotices)
check("nameplates being off is pointed out", plateHint)
Camp.Stop(false)
T.player.x, T.player.y = 0.90, 0.90
T.Advance(20)
T.player.x, T.player.y = 0.30, 0.30
T.Advance(5)
check("no bar for someone passing through", Camp.Current() == nil)
T.Advance(15)
check("bar appears after standing at a spawn point", Camp.Current() ~= nil and BetterRareSpawnsCamp:IsShown(), Camp.Current())
check("wanted rare is preferred", Camp.Current() == 101, Camp.Current())
Camp.Stop(true)
T.Advance(30)
check("closing it dismisses that rare", Camp.Current() == nil)
T.player.x, T.player.y = 0.90, 0.90
T.Advance(5)
T.player.x, T.player.y = 0.30, 0.30
T.Advance(20)
check("coming back offers it again", Camp.Current() == 101)
T.player.x, T.player.y = 0.90, 0.90
T.Advance(15)
check("walking away takes the bar down", Camp.Current() == nil and not BetterRareSpawnsCamp:IsShown())
T.player.x, T.player.y = 0.30 + 200 / 3000, 0.30 -- 200 yards out
Camp.Toggle()
T.Advance(15)
check("a camp started by hand from afar stays up", Camp.Current() == 101, Camp.Current())
T.player.x, T.player.y = 0.90, 0.90
T.Advance(15)
check("and goes when walking further away", Camp.Current() == nil)
ns.db.settings.camp.enabled = false
T.player.x, T.player.y = 0.30, 0.30
T.Advance(20)
check("automatic bar can be turned off", Camp.Current() == nil)
SlashCmdList.BETTERRARESPAWNS("camp")
check("/brs camp still works by hand", Camp.Current() == 101)
SlashCmdList.BETTERRARESPAWNS("camp")
T.player.map, T.player.x, T.player.y = 1429, 0.5, 0.5

-------------------------------------------------------------------------------
section("minimap button")
check("button exists", BetterRareSpawnsMinimapButton and BetterRareSpawnsMinimapButton:IsShown())
local up, open = ns.MinimapButton.Refresh()
check("summary counts are numbers", type(up) == "number" and type(open) == "number")
BetterRareSpawnsMinimapButton.__scripts.OnEnter(BetterRareSpawnsMinimapButton)
BetterRareSpawnsMinimapButton.__scripts.OnClick(BetterRareSpawnsMinimapButton, "LeftButton")
check("click opens the journal", BetterRareSpawnsJournal:IsShown())
Journal.Toggle(false)
ns.db.settings.minimap.button = false
ns.Fire("SETTINGS_CHANGED")
check("button can be hidden", not BetterRareSpawnsMinimapButton:IsShown())
ns.db.settings.minimap.button = true
ns.Fire("SETTINGS_CHANGED")
SlashCmdList.BETTERRARESPAWNS("kills")
SlashCmdList.BETTERRARESPAWNS("sync")
SlashCmdList.BETTERRARESPAWNS("want old")
check("/brs want stars a rare", Hunt.IsStarred(100))
SlashCmdList.BETTERRARESPAWNS("want old")
check("no Lua errors in the new features", #T.errors == 0, T.errors[1])

-------------------------------------------------------------------------------
section("scan key binder")
ns.Options.Toggle()
if not BetterRareSpawnsOptions:IsShown() then ns.Options.Toggle() end
T.bindings["F8"] = "TOGGLEWORLDMAP"
local bindChat = #T.chat
check("a key gets bound to the scan button", ns.Options.BindScanKey("F8") == true
	and GetBindingKey("CLICK BetterRareSpawnsScan:LeftButton") == "F8" and T.bindingsSaved)
check("taking a key from another action is said", Said("F8 was bound to", bindChat) == 1)
ns.Options.BindScanKey("SHIFT-G")
check("rebinding frees the old key", T.bindings["F8"] == nil and T.bindings["SHIFT-G"] ~= nil)
T.combat = true
check("no binding in combat", ns.Options.BindScanKey("F9") == false and T.bindings["F9"] == nil)
T.combat = false
ns.Options.UnbindScanKey()
check("right-click clears it", GetBindingKey("CLICK BetterRareSpawnsScan:LeftButton") == nil)
ns.Options.Toggle()
SlashCmdList.BETTERRARESPAWNS("setup")

-------------------------------------------------------------------------------
section("combat and instances")
T.combat = true
T.units.nameplate3 = { guid = Guid(100, "EEEEEEEEE5"), name = "Old Rare", level = 12, class = "rare" }
BetterRareSpawnsAlert:Hide()
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
check("card waits for combat to end", not BetterRareSpawnsAlert:IsShown())
T.combat = false
T.Fire("PLAYER_REGEN_ENABLED")
check("card appears after combat", BetterRareSpawnsAlert:IsShown()
	and BetterRareSpawnsAlert:GetAttribute("macrotext") == "/cleartarget\n/targetexact Old Rare")

-- The card is protected: in combat only a secure handler can hide it.
local alertClose
for _, made in ipairs(T.frames) do
	if made.__parent == BetterRareSpawnsAlert and tostring(made.__template):find("SecureHandlerClickTemplate", 1, true) then
		alertClose = made
	end
end
check("the card's X hides it through a secure handler",
	alertClose ~= nil and alertClose:GetAttribute("_onclick") == "self:GetParent():Hide()")
T.combat = true
alertClose:GetScript("OnClick")(alertClose)
check("a card dismissed in combat is out of sight at once", BetterRareSpawnsAlert:GetAlpha() == 0)
T.combat = false
T.Fire("PLAYER_REGEN_ENABLED")
check("and is hidden for good after combat",
	not BetterRareSpawnsAlert:IsShown() and BetterRareSpawnsAlert:GetAlpha() == 1)

check("dungeon and raid alerts are on by default", ns.DB.defaults.alerts.instances == true)
T.instance = true
T.units.nameplate4 = { guid = Guid(101, "INST000001"), name = "Elite Rare", level = 25, class = "rareelite" }
ns.db.timers[101] = nil
BetterRareSpawnsAlert:Hide()
T.Advance(400)
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
T.Advance(1)
check("card appears inside an instance", BetterRareSpawnsAlert:IsShown())
T.instance = false
T.units.nameplate4 = nil

T.player.x, T.player.y = nil, nil
T.Update(1.1)
T.Update(11)
check("no position (instances) is handled", #T.errors == 0, T.errors[1])
T.player.x, T.player.y = 0.5, 0.5

T.Advance(120)
T.Update(1.1)
T.Update(11)

-------------------------------------------------------------------------------
section("detection review fixes")
T.units.nameplate5 = { guid = Guid(5600, "FAR0000001"), name = "Distant Rare", level = 30, class = "rare", far = true }
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate5")
check("far sighting learns the rare but no spawn point", ns.Rares.Get(5600) and next(ns.Rares.Get(5600).spawns) == nil)
T.units.nameplate5 = nil

-- Loot: a corpse counts, a harvest cast just before the window does not.
local lootGUID = Guid(5600, "LOOT000001")
local lootSlots = { { link = "item:7001", quality = 3 } }
function GetNumLootItems() return #lootSlots end
function GetLootSourceInfo() return lootGUID end
function GetLootSlotLink(slot) return "|Hitem:" .. lootSlots[slot].link:match("%d+") .. "|h" end
function GetLootSlotInfo(slot) return nil, nil, 1, nil, lootSlots[slot].quality end
local killsBefore = ns.Hunt.Kills(5600)
T.Fire("LOOT_OPENED")
check("corpse loot counts a drop and credit", ns.db.loot[5600] and ns.db.loot[5600][7001] == 1 and ns.Hunt.Kills(5600) == killsBefore + 1)
T.Fire("LOOT_OPENED")
check("reopening a corpse does not count again", ns.db.loot[5600][7001] == 1)
lootGUID = Guid(5600, "LOOT000002")
lootSlots = { { link = "item:7002", quality = 2 } }
T.units.target = { guid = lootGUID, name = "Distant Rare", class = "rare" } -- alive: pick pocket
T.Fire("LOOT_OPENED")
check("loot from a living rare is not a kill", ns.db.loot[5600][7002] == nil and ns.Hunt.Kills(5600) == killsBefore + 1)
T.units.target = nil
lootGUID = Guid(5600, "LOOT000003")
lootSlots = { { link = "item:7003", quality = 2 } }
T.Fire("UNIT_SPELLCAST_START", "player", "Cast-3-skinning", 8613)
T.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3-skinning", 8613)
T.Fire("LOOT_OPENED")
check("loot from a harvest cast is not corpse loot", ns.db.loot[5600][7003] == nil and ns.Hunt.Kills(5600) == killsBefore + 1)
T.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", T.SECRET, T.SECRET)
check("a restricted cast is ignored without errors", #T.errors == 0, T.errors[1])
T.Advance(5)

-- Yell from a creature that just died is not a sighting.
local yellGUID = Guid(5600, "YELL000001")
T.Fire("UNIT_DIED", yellGUID)
T.Advance(20)
local seenBefore = #seen
T.Fire("CHAT_MSG_MONSTER_YELL", "Avenge me!", "Distant Rare", nil, nil, nil, nil, nil, nil, nil, nil, nil, yellGUID)
check("death yell does not bring the rare back", #seen == seenBefore and ns.Respawn.GetState(5600, "4444-0-77").state ~= "up")

ns.Tracker.Toggle(true)
ns.DB.ResetSettings()
check("restoring defaults hides the tracker", not BetterRareSpawnsTracker:IsShown() and ns.db.settings.tracker.shown == false)

-------------------------------------------------------------------------------
section("waypoints")
local live = {}
local function Live()
	local n = 0
	for _ in pairs(live) do n = n + 1 end
	return n
end
TomTom = {
	AddWaypoint = function(_, mapID, x, y)
		local uid = { mapID, x, y }
		live[uid] = true
		return uid
	end,
	RemoveWaypoint = function(_, uid) live[uid] = nil end,
}
T.waypoint = "set by hand"
ns.Status.SetWaypoint(100)
ns.Status.SetWaypoint(5600, 1429, 30, 30)
check("a new TomTom waypoint replaces the last one", Live() == 1, Live())
SlashCmdList.BETTERRARESPAWNS("untrack")
check("untrack removes the TomTom waypoint", Live() == 0 and ns.tracked == nil)
check("the player's own map pin is left alone", T.waypoint == "set by hand")
TomTom = nil
T.waypoint = nil

ns.Status.SetWaypoint(100)
check("without TomTom the map pin is used", T.waypoint ~= nil)
T.waypoint = { uiMapID = 1433, position = CreateVector2D(0.1, 0.1) } -- the player moved it
ns.Status.ClearWaypoint()
check("a pin the player moved is not removed", T.waypoint ~= nil and ns.tracked == nil)
T.waypoint = nil

ns.Status.SetWaypoint(100)
T.Fire("ZONE_CHANGED_NEW_AREA") -- the layer is unknown: any death could be this one
ns.Share.OnMessage("BRS1", "D:100:4444-0-99:3600", "GUILD", "Friend-Realm")
check("an hour-old death heard from the guild does not stop tracking", ns.tracked ~= nil and ns.tracked.id == 100)
ns.Status.ClearWaypoint()

ns.Status.SetWaypoint(100)
T.Advance(60)
T.Fire("UNIT_DIED", Guid(100, "TRK0000001"))
check("the tracked rare dying stops tracking", ns.tracked == nil and T.waypoint == nil)

-------------------------------------------------------------------------------
section("review fixes: import, sharing, saved variables")
-- An import that hits an error must not block the next one.
local goodSpawns = questie[100].spawns
questie[100].spawns = { [12] = { 5 } } -- a point that is not a table
check("import starts", ns.Rares.ImportQuestie(true) == true)
T.Advance(1)
check("the broken import reported its error", #T.errors == 1 and Said("import stopped on an error") == 1, #T.errors)
T.errors = {}
questie[100].spawns = goodSpawns
check("a new import can start after a failed one", ns.Rares.ImportQuestie(true) == true)
T.Advance(1)
check("and it finishes", ns.Rares.Get(100) and ns.Rares.Get(100).spawns[1429] ~= nil and ns.Rares.Get(100).imported)

-- A rare only another player told us about is a guess until seen here.
ns.Share.OnMessage("BRS1", "S:790:1429:500:500:?:rare:Planted Boar", "GUILD", "Planter-Realm")
ns.Share.OnMessage("BRS1", "S:791:1429:600:600:?:rare:Honest Rare", "GUILD", "Planter-Realm")
check("a shared unknown rare is unconfirmed", ns.Rares.Get(790) and ns.Rares.Get(790).unconfirmed == true)
local seenPlanted = #seen
T.units.nameplate6 = { guid = Guid(790, "PLANT00001"), name = "Planted Boar", level = 5, class = "normal" }
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate6")
check("a normal creature shared as a rare is forgotten, not announced", ns.Rares.Get(790) == nil and #seen == seenPlanted)
ns.Share.OnMessage("BRS1", "S:790:1429:500:500:?:rare:Planted Boar", "GUILD", "Ally-Realm")
check("and is not learned again from the next report", ns.Rares.Get(790) == nil and #seen == seenPlanted and ns.db.timers[790] == nil)
T.units.nameplate6 = { guid = Guid(791, "HONEST0001"), name = "Honest Rare", level = 9, class = "rare" }
T.Fire("NAME_PLATE_UNIT_ADDED", "nameplate6")
check("a real one is confirmed on sight", ns.Rares.Get(791) and ns.Rares.Get(791).unconfirmed == nil)
T.units.nameplate6 = nil

-- Players are told apart by realm.
local seenRealm = #seen
ns.Share.OnMessage("BRS1", "S:791:1429:600:600:?:rare:Honest Rare", "GUILD", "Tester-Elsewhere")
check("a namesake on another realm is not mistaken for the player",
	#seen == seenRealm + 1 and seen[#seen].info.by == "Tester-Elsewhere", seen[#seen].info.by)

T.Advance(300)
T.sent = {}
ns.Share.OnMessage("BRS1", "Q:1", "GUILD", "Asker-Realm")
ns.Share.OnMessage("BRS1", "Z:1:Asker-Realm", "GUILD", "Friend-Realm")
T.Advance(60)
check("an answer naming the requester in full is recognised", #T.sent == 0, #T.sent)
ns.Share.OnMessage("BRS1", "Q:1", "GUILD", "Asker-Realm")
T.Advance(60)
check("and without one the request is answered", T.sent[1] and T.sent[1][2] == "Z:1:Asker-Realm", T.sent[1] and T.sent[1][2])

ns.db.settings.share.guild = false
local sent, why = ns.Share.RequestSync()
check("no sync request with guild sharing off", sent == false and why == "off")
ns.db.settings.share.guild = true

-- A sighting reported from the next zone keeps its own map in the zone list.
ns.Share.OnMessage("BRS1", "S:100:1433:300:300:?:rare:Old Rare", "GUILD", "Friend-Realm")
ns.Tracker.Toggle(true)
local listed
for _, frame in ipairs(T.frames) do
	if frame.__parent == BetterRareSpawnsTracker and frame.item and frame.item.id == 100 then listed = frame.item end
end
check("a list row keeps the map its coordinates belong to", listed and listed.map == 1433 and listed.x == 30, listed and listed.map)
check("and measures the distance across the zone border", listed and listed.distance > 1500 and listed.distance < 99999, listed and listed.distance)
ns.Tracker.Toggle(false)

-- Flying over a spawn area on a flight path is not walking into it.
local spot = { T.player.x, T.player.y }
T.player.x, T.player.y = 0.60, 0.60
function UnitOnTaxi() return true end
local chatBefore = #T.chat
ns.Camp.Tick()
check("no spawn area notice on a flight path", Said("Honest Rare|r spawns near here", chatBefore) == 0)
function UnitOnTaxi() return false end
ns.Camp.Tick()
check("the notice comes on foot", Said("Honest Rare|r spawns near here", chatBefore) == 1)

ns.Rares.Learn(792, { name = "Wrong Guess", rank = "rare", map = 1429, x = 60, y = 60 })
ns.Camp.Start(792, true)
ns.Rares.Forget(792)
ns.Camp.Tick()
check("the camp bar closes when its rare is forgotten", ns.Camp.Current() == nil)
T.player.x, T.player.y = spot[1], spot[2]

do -- saved variables from before the schema number
	local current = BetterRareSpawnsDB
	BetterRareSpawnsDB = { settings = { camp = { enabled = true }, alerts = { instances = false } } }
	ns.DB.Load()
	check("saved variables without a schema get every migration",
		ns.db.settings.camp.enabled == false and ns.db.settings.alerts.instances == true)
	BetterRareSpawnsDB = current
	ns.db = current
end

-------------------------------------------------------------------------------
section("OpenMap")
do
	local mapSettings = ns.db.settings.map
	local wasEnabled, wasCompact = mapSettings.enabled, mapSettings.compact
	mapSettings.enabled, mapSettings.compact = true, false
	T.mapShown = 1429
	ns.Rares.Learn(3001, { name = "Neighbour Rare", rank = "rare", map = 1433, x = 20, y = 50 })

	local function NeighbourPin()
		for _, frame in ipairs(T.frames) do
			if frame.items and frame.__parent == BetterRareSpawnsMapOverlay and frame:IsShown() then
				for _, item in ipairs(frame.items) do
					if item.id == 3001 then return item end
				end
			end
		end
	end
	local level
	BetterRareSpawnsMapOverlay.SetFrameLevel = function(_, value) level = value end

	ns.MapPins.Refresh()
	check("without OpenMap a zone map shows only its own rares", NeighbourPin() == nil)

	-- A client that never announces MapCanvas.MapSet still redraws at once.
	T.mapShown = 1433
	WorldMapFrame:OnMapChanged()
	check("changing the map redraws without the MapSet callback", NeighbourPin() ~= nil)
	T.mapShown = 1429
	WorldMapFrame:OnMapChanged()
	check("and again on the way back", NeighbourPin() == nil)

	-- Redridge lies one map width east of Elwynn on this stitched world.
	local stitched, callbacks, menu, refreshed = true, {}, nil, 0
	OpenMapAPI = {
		major = 1, version = 5,
		IsStitched = function() return stitched end,
		ArtTopLevel = function() return 3000 end,
		WorldFromMap = function(mapID, x, y)
			if mapID == 1429 then return x, y end
			if mapID == 1433 then return x + 1, y end
		end,
		MapFromWorld = function(mapID, u, v)
			if mapID == 1429 then return u, v end
		end,
		RegisterCallback = function(_, event, fn) callbacks[event] = fn end,
		RegisterMenuToggle = function(owner, spec) menu = spec end,
		RefreshMenuToggles = function() refreshed = refreshed + 1 end,
	}
	ns.MapPins.HookOpenMap()
	ns.MapPins.Refresh()
	local item = NeighbourPin()
	check("stitched map shows the neighbouring zone's rares", item ~= nil and item.map == 1433 and item.x == 20
		and math.abs(item.px - 120) < 0.001, item and item.px)
	check("pins are lifted above OpenMap's art", level == 3001, level)
	check("our map button gives way to OpenMap's tray", not BetterRareSpawnsMapToggle:IsShown())
	check("OpenMap's callbacks are taken", callbacks.OpenMap_ViewChanged ~= nil and callbacks.OpenMap_StitchedChanged ~= nil)
	callbacks.OpenMap_ViewChanged("OpenMap_ViewChanged", 0.5, 0.5, 2)

	check("OpenMap's menu gets our switch", menu ~= nil and menu.id == "pins" and menu.get() == true)
	menu.set(false)
	check("the switch turns the pins off", mapSettings.enabled == false and NeighbourPin() == nil and refreshed >= 1)
	menu.set(true)

	stitched = false
	callbacks.OpenMap_StitchedChanged("OpenMap_StitchedChanged", false)
	check("back on the game's own map: one zone, our button, the usual level",
		NeighbourPin() == nil and BetterRareSpawnsMapToggle:IsShown() and level == 11, level)

	OpenMapAPI.major = 2
	stitched = true
	ns.MapPins.Refresh()
	check("an OpenMap API we do not know is left alone", NeighbourPin() == nil)

	OpenMapAPI = nil
	BetterRareSpawnsMapOverlay.SetFrameLevel = nil
	ns.Rares.Forget(3001)
	mapSettings.enabled, mapSettings.compact = wasEnabled, wasCompact
	ns.MapPins.Refresh()
end

-------------------------------------------------------------------------------
section("dropdown")
do
	-- The list is our own frames: the game's menu system must not be involved.
	local options, value = {}, 3
	for i = 1, 20 do options[i] = { value = i, text = "Option " .. i } end
	local before = #T.frames
	local dropdown = ns.Style.Dropdown(UIParent, 120, function() return options end,
		function() return value end, function(chosen) value = chosen end)
	dropdown.Update()
	check("dropdown shows the current option", dropdown:GetText() == "Option 3", dropdown:GetText())
	check("dropdown is not a game menu", dropdown.__kind == "Button" and dropdown.__template ~= "WowStyle1DropdownTemplate")

	local function Rows()
		local rows = {}
		for i = before + 1, #T.frames do
			local frame = T.frames[i]
			if frame.option and frame:IsShown() then rows[#rows + 1] = frame end
		end
		return rows
	end
	dropdown:GetScript("OnClick")(dropdown)
	local rows = Rows()
	check("a click opens a list, a page of a long one", #rows == 14 and rows[1].option.value == 1, #rows)
	local wheel
	for i = before + 1, #T.frames do
		wheel = wheel or T.frames[i]:GetScript("OnMouseWheel")
	end
	wheel(nil, -1)
	wheel(nil, -1)
	wheel(nil, -1)
	rows = Rows()
	check("the wheel scrolls to the end and no further", rows[#rows].option.value == 20 and rows[1].option.value == 7,
		rows[1].option.value)
	rows[2]:GetScript("OnClick")(rows[2])
	-- (the stub does not hide children with their parent: ask the list's own parent)
	check("picking a row chooses it and closes the list", value == 8 and not rows[2].__parent.__parent:IsShown(), value)
	dropdown:Hide()
end

-------------------------------------------------------------------------------
section("skull marker")
do
	-- Setting a raid marker is protected: addon code must never do it, not
	-- even for players who still have the removed option saved as on.
	local alerts = ns.db.settings.alerts
	local wasEnabled = alerts.enabled
	alerts.mark, alerts.enabled = true, true
	T.marked = nil
	T.units.target = { guid = Guid(100, "MARK000001"), name = "Old Rare", level = 10, class = "rare" }
	T.Fire("PLAYER_TARGET_CHANGED")
	check("targeting a rare sets no marker", T.marked == nil, T.marked)
	check("the alert card only targets",
		BetterRareSpawnsAlert:GetAttribute("macrotext") == "/cleartarget\n/targetexact Old Rare",
		BetterRareSpawnsAlert:GetAttribute("macrotext"))
	T.units.target = nil
	alerts.mark, alerts.enabled = nil, wasEnabled
	ns.Alerts.Dismiss()
end

-------------------------------------------------------------------------------
section("news window")
ns.db.newsSeen = nil
check("news is shown once", ns.News.Show(false) == true and BetterRareSpawnsNews:IsShown())
BetterRareSpawnsNews:Hide()
check("and not again", ns.News.Show(false) == false and not BetterRareSpawnsNews:IsShown())
SlashCmdList.BETTERRARESPAWNS("news")
check("/brs news brings it back", BetterRareSpawnsNews:IsShown())
BetterRareSpawnsNews:Hide()

-------------------------------------------------------------------------------
check("no Lua errors anywhere", #T.errors == 0, table.concat(T.errors, "\n"))
print(string.format("%d passed, %d failed", passed, failed))
return failed
