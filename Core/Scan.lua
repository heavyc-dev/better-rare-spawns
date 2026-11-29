-- Scan key: one bindable key that tries to target every rare that could be
-- near the player. Targeting needs a key press (the game forbids addons from
-- doing it on their own), but it needs no macro slot and no action bar space:
-- the "macro" lives on an invisible secure button.
--
-- The list is rebuilt as the player moves and is ordered so the rares most
-- likely to be up come first when the 255 character limit cuts it short.
local ADDON, ns = ...

local Scan = {}
ns.Scan = Scan

local Util, Rares, Respawn = ns.Util, ns.Rares, ns.Respawn

local MAX_LENGTH = 255
local MOVE_YARDS = 40

local button
local dirty = true
local lastMap, lastX, lastY
local scratchState = {}

BINDING_HEADER_BETTERRARESPAWNS = "BetterRareSpawns"
_G["BINDING_NAME_CLICK BetterRareSpawnsScan:LeftButton"] = "Scan for nearby rares"
BINDING_NAME_BETTERRARESPAWNS_TRACKER = "Show / hide zone list"
BINDING_NAME_BETTERRARESPAWNS_JOURNAL = "Show / hide rare journal"

local function Settings()
	return ns.db.settings.scan
end

--- Names to try, best candidates first.
function Scan.Candidates()
	local mapID, px, py = Util.PlayerPosition()
	local list = mapID and Rares.OnMap(mapID)
	local found = {}
	if not list then
		return found, mapID, px, py
	end

	local range = Settings().range
	for _, entry in ipairs(list) do
		if not Rares.IsIgnored(entry.id) then
			local points = entry.spawns[mapID]
			local nearest
			if px then
				for i = 1, #points, 2 do
					local distance = Util.Distance(mapID, px, py, mapID, points[i], points[i + 1])
					if distance and (not nearest or distance < nearest) then
						nearest = distance
					end
				end
			end
			-- Without a usable position, every rare of the zone is a candidate.
			-- /targetexact only matches the name as this client spells it.
			local localName = Rares.LocalName(entry.id)
			if localName and (not px or (nearest and nearest <= range)) then
				local state = Respawn.GetState(entry.id, nil, scratchState).state
				found[#found + 1] = {
					name = localName,

					distance = nearest or 0,
					-- Known-dead rares go last: they are the least likely hit.
					rank = (state == "dead" or state == "killed") and 2 or 1,
				}
			end
		end
	end

	table.sort(found, function(a, b)
		if a.rank ~= b.rank then
			return a.rank < b.rank
		end
		return a.distance < b.distance
	end)
	return found, mapID, px, py
end

function Scan.BuildMacro()
	local candidates = Scan.Candidates()
	local text, count = "", 0
	for _, candidate in ipairs(candidates) do
		local line = "/targetexact " .. candidate.name
		local joined = text == "" and line or (text .. "\n" .. line)
		if #joined > MAX_LENGTH then
			break
		end
		text = joined
		count = count + 1
	end
	return text, count, #candidates
end

function Scan.Update(force)
	if not button or InCombatLockdown() then
		return
	end
	local mapID, px, py = Util.PlayerPosition()
	if not force and not dirty and mapID == lastMap then
		local moved = px and lastX and Util.Distance(mapID, px, py, mapID, lastX, lastY)
		if not moved or moved < MOVE_YARDS then
			return
		end
	end
	dirty = false
	lastMap, lastX, lastY = mapID, px, py

	local text, count, total = Scan.BuildMacro()
	if not Settings().enabled then
		text, count = "", 0
	end
	if button.text ~= text then
		button.text = text
		button:SetAttribute("macrotext", text)
	end
	Scan.count, Scan.total = count, total
end

--------------------------------------------------------------------------------
-- Action bar macro: for players who would rather have the scan on a bar
-- button than on a key of its own. The macro only clicks the secure button,
-- so its text never changes and the list still follows the player.
--------------------------------------------------------------------------------

local MACRO_NAME = "BRS Scan"
local MACRO_ICON = "INV_Misc_Spyglass_02"
-- Which of the two lines the secure button accepts depends on whether the
-- client casts on key down. The other one is ignored; on clients that accept
-- both, targeting twice does no harm.
local MACRO_BODY = "/click BetterRareSpawnsScan LeftButton 1\n/click BetterRareSpawnsScan"

--- True when the general macro tab has room, or when the client cannot say.
local function HasFreeSlot()
	if not GetNumMacros then
		return true
	end
	local used = GetNumMacros()
	return not used or used < (MAX_ACCOUNT_MACROS or 120)
end

--- Makes sure the macro exists. Returns its index, or nil and the reason.
local function EnsureMacro()
	if not (CreateMacro and GetMacroIndexByName) then
		return nil, "This client does not let addons create macros."
	end
	if InCombatLockdown() then
		return nil, "Macros cannot be changed in combat."
	end
	local index = GetMacroIndexByName(MACRO_NAME)
	if index and index ~= 0 then
		if EditMacro and GetMacroBody and GetMacroBody(index) ~= MACRO_BODY then
			EditMacro(index, nil, nil, MACRO_BODY)
		end
		return index
	end
	if HasFreeSlot() then
		local ok, created = pcall(CreateMacro, MACRO_NAME, MACRO_ICON, MACRO_BODY)
		if ok and created and created ~= 0 then
			ns.db.scanMacroMade = true
			return created
		end
	end
	return nil, "No free macro slot. Delete a macro and try again."
end

--- Puts the macro on the cursor, ready to be dropped on an action bar.
--- Returns true, or false and the reason.
function Scan.PickupMacro()
	if not PickupMacro then
		return false, "This client does not let addons create macros."
	end
	local index, reason = EnsureMacro()
	if not index then
		return false, reason
	end
	PickupMacro(index)
	return true
end

--- Makes the macro once per account without being asked, when a slot is free.
--- A player who deletes it afterwards does not get it back at the next login:
--- `/brs macro` is there for that. Returns true when a macro was made.
function Scan.AutoMacro()
	if ns.db.scanMacroMade or not Settings().enabled or InCombatLockdown() then
		return false
	end
	if not (GetMacroIndexByName and HasFreeSlot()) then
		return false
	end
	local existing = GetMacroIndexByName(MACRO_NAME)
	if existing and existing ~= 0 then
		ns.db.scanMacroMade = true
		return false
	end
	if not EnsureMacro() then
		return false
	end
	ns.Print("Made a macro called \"" .. MACRO_NAME .. "\" (in /macro) that targets rares near you. Drop it on an action bar, or delete it if you use the scan key.")
	return true
end

ns.Listen("READY", function()
	Scan.AutoMacro()
	button = CreateFrame("Button", "BetterRareSpawnsScan", UIParent, "SecureActionButtonTemplate")
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetAttribute("type", "macro")
	button:SetAttribute("macrotext", "")

	C_Timer.NewTicker(2, function()
		Scan.Update(false)
	end)
	Scan.Update(true)
end)

local function MarkDirty()
	dirty = true
end
ns.Listen("RARES_CHANGED", MarkDirty)
ns.Listen("SETTINGS_CHANGED", MarkDirty)
ns.Listen("RARE_UPDATED", MarkDirty)
ns.OnEvent("ZONE_CHANGED_NEW_AREA", MarkDirty)
ns.OnEvent("PLAYER_REGEN_ENABLED", function()
	dirty = true
	Scan.AutoMacro() -- a login in combat could not make it
end)
