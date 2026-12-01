-- News: a small window, shown once per account, that says what a release
-- brought. Raise NEWS_ID with new text and everyone sees it once more.
-- `/brs news` shows it again.
local ADDON, ns = ...

local News = {}
ns.News = News

local Style = ns.Style

local NEWS_ID = 1 -- 1: OpenMap support (1.4.0)
local DELAY = 12 -- seconds after login, after the welcome lines

local TITLE = "BetterRareSpawns"
local HEADLINE = "Now works with OpenMap"
local BODY = "With the OpenMap addon installed, rare pins follow its seamless world map: they show for every zone in view and keep their size as you zoom. The show / hide switch is in OpenMap's menu, under \"Rare spawns\"."
local OTHER_ADDON = "BetterGearUpgrades"
local OTHER = "Like this addon? Have a look at |cffffd24aBetter Gear Upgrades|r, my other addon: it tells you whether a piece of gear is an upgrade, what to get next for each slot, and where to go for it."

local frame

local function Loaded(name)
	local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
	if not isLoaded then
		return false
	end
	local ok, loaded = pcall(isLoaded, name)
	return ok and loaded and true or false
end

local function Create()
	frame = Style.Frame("Frame", "BetterRareSpawnsNews", UIParent)
	frame:SetSize(440, 270)
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
	frame:SetFrameStrata("DIALOG")
	frame:EnableMouse(true)
	frame:Hide()
	Style.Dialog(frame, TITLE)

	frame.headline = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	frame.headline:SetPoint("TOP", 0, -34)
	frame.headline:SetText(HEADLINE)

	frame.body = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	frame.body:SetPoint("TOPLEFT", 28, -62)
	frame.body:SetPoint("RIGHT", -28, 0)
	frame.body:SetJustifyH("LEFT")
	frame.body:SetWordWrap(true)
	frame.body:SetText(BODY)

	frame.other = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	frame.other:SetPoint("TOPLEFT", frame.body, "BOTTOMLEFT", 0, -14)
	frame.other:SetPoint("RIGHT", -28, 0)
	frame.other:SetJustifyH("LEFT")
	frame.other:SetWordWrap(true)
	frame.other:SetText(OTHER)

	local ok = Style.Button(frame, OKAY or "Okay", 110, 24, function()
		frame:Hide()
	end)
	ok:SetPoint("BOTTOM", 0, 20)

	if UISpecialFrames then
		UISpecialFrames[#UISpecialFrames + 1] = "BetterRareSpawnsNews" -- Escape closes it
	end
end

--- Shows the window when this account has not seen the current news yet, or
-- when `force`. Returns true when it was shown.
function News.Show(force)
	if not force and (ns.db.newsSeen or 0) >= NEWS_ID then
		return false
	end
	ns.db.newsSeen = NEWS_ID
	if not frame then
		Create()
	end
	-- No need to recommend what is already installed.
	frame.other:SetShown(not Loaded(OTHER_ADDON))
	frame:Show()
	return true
end

ns.Listen("READY", function()
	C_Timer.After(DELAY, function()
		-- Not in the middle of a fight: it waits for the end of combat.
		ns.OutOfCombat("news", function()
			News.Show(false)
		end)
	end)
end)
