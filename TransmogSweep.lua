-- TransmogSweep
-- Copyright (c) 2026 Bencepo. All rights reserved. See LICENSE.
--
-- Lists the transmog appearances on the auction house you have not collected yet, as a
-- tab of the auction house window. It asks the auction house only for weapons and armor
-- (one search, grouped by item), so a scan takes seconds and can run any time.
-- Collected is account-wide: a look learned on any character counts.
-- A second mode lists the recipes for this character's professions it has not learned yet.
-- Every purchase needs a click of its own.

local ADDON, ns = ...
local L = ns.L

local AH = C_AuctionHouse
local TC = C_TransmogCollection
local GetItemInfo = C_Item.GetItemInfo
local GetItemInfoInstant = C_Item.GetItemInfoInstant
local GetMetadata = C_AddOns and C_AddOns.GetAddOnMetadata
-- a global by name (game strings and frames that may not exist on every client)
local function Global(name) return _G[name] end
local floor, min, max = math.floor, math.min, math.max
local format = string.format
local tconcat, tremove, tsort = table.concat, table.remove, table.sort
-- ipairs, pairs, pcall, tostring, type, unpack and wipe stay globals: the main chunk is near Lua's 200-locals limit
local GetTime = GetTime

local VERSION = GetMetadata and GetMetadata(ADDON, "Version") or ""
if VERSION == "" or VERSION:find("^@") then VERSION = "dev" end

local PREFIX = "|cffa335eeTransmogSweep:|r "
local BUG_URL = "https://github.com/Bencepo/TransmogSweep/issues/new/choose"
local SCAN_WAIT = 20            -- seconds a scan waits for an answer of the auction house
local INFO_WAIT = 15            -- seconds a scan waits for item data still loading
local KEEP_SCAN = 60 * 60       -- a saved scan is shown again for an hour
local KEEP_BOUGHT = 14 * 86400  -- bought appearances stay hidden this long (or until learned)
local ROW_HEIGHT = 22
local MAX_ROWS = 30
local BUY_WAIT = 6              -- seconds a price check waits for the auction house
local SKIP_LIMIT = 3            -- items found gone in a row before the price check stops
local SORTS = { { sortOrder = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }

local defaults = {
	unique = true,       -- one row per appearance (cheapest item that has it)
	classOnly = false,   -- only items your class can wear
	aboveLevel = false,  -- hide items above your level
	hideBought = true,   -- hide appearances bought until they are learned
	showMinimap = true,
	slot = "all",
	color = "any",
	maxGold = 0,         -- 0: no price limit
	search = "",
	mode = "mog",        -- "mog": appearances, "recipe": recipes for this character's professions, "pet": collectibles
	petKind = "all",     -- collectibles list: "all", "pet", "mount" or "toy"
	recipeProf = "all",  -- recipe subclass shown, or "all" professions of the character
	learnableOnly = true, -- recipes: only those the character can learn right now
	recipeAlts = false,  -- recipes: for all my characters (AltView.lua), off: this character
	showVendor = false,  -- vendor price column (off: of little use for most players)
	showDE = true,       -- appearances: the disenchant value (needs VendorFloor's API)
	gallery = true,      -- the list as a gallery of large icons (off: rows with columns)
	maxNet = "off",      -- appearances: most an item may cost after selling it to a vendor (copper), "off": no limit
	setsView = false,    -- the Sets view instead of the appearances (it uses the appearance scan)
	setsAllClasses = false, -- Sets: also the sets of other classes
	setsNoAH = false,    -- Sets: also sets with no missing piece on the auction house
	setSort = "near",    -- Sets: the column sorted by: "near" (Missing), "cost" (To complete), "name", "slot" (Collected), "type" (Auction house)
	setDesc = false,     -- Sets: that column in descending order
	setToast = true,     -- a toast when a set becomes complete
	setSound = "kit:LEVEL_UP", -- its sound (a BencepoUI sound pick)
	knownOn = true,      -- tint known items at merchants, in bags, bank, mail and guild bank
	knownTick = true,    -- a tick on known items as well
}

local db
local items = {}        -- sourceID -> entry of the last scan
local view = {}         -- entries listed after filters and sorting
local listed = 0        -- transmog items in the last scan
local dataAt            -- time() the auctions were read
local scan = { active = false }
local buy = {}
local keyStyle = {}     -- itemID -> "plain": found with the plain item key
local selected
local offset = 0
local ahOpen = false
local dirty = true
local ui, settingsWin
local events
local known = { src = {}, vis = {} } -- collected status, cleared when the collection changes
local statusText = ""
local mode = "mog"      -- the list shown: "mog" appearances, "recipe" recipes
-- per list: its last scan, saveKey, where the saved variables keep it, and its texts
local store = {
	mog = { items = {}, listed = 0, saveKey = "last",
		scanning = L["Scanning weapons and armor …"],
		done = L["Scan done: %d uncollected appearances among %d items of gear."],
		noScan = L["No scan yet. Click Scan: it reads weapons and armor only and takes about a minute."],
		info = L["%d appearances listed · %d items of gear in the scan · scanned %s"] },
	recipe = { items = {}, listed = 0, saveKey = "lastRecipe",
		scanning = L["Scanning recipes …"],
		done = L["Scan done: %d recipes to learn among %d recipes listed."],
		noScan = L["No scan yet. Click Scan: it reads the recipes of your professions only and takes a few seconds."],
		info = L["%d recipes listed · %d recipes in the scan · scanned %s"] },
	pet = { items = {}, listed = 0, saveKey = "lastPet",
		scanning = L["Scanning pets, mounts and toys …"],
		done = L["Scan done: %d collectibles to get among %d listed."],
		noScan = L["No scan yet. Click Scan: it reads pets, mounts and toys only and takes a few seconds."],
		info = L["%d collectibles listed · %d items in the scan · scanned %s"] },
}
local ERR_DB_ERROR = Global("ERR_AUCTION_DATABASE_ERROR")

local function SyncTicker()
	local active = ahOpen and (scan.active or (buy.state ~= nil and buy.state ~= "ready"))
	if events then events:SetShown(active) end
	return active
end

local function Print(msg) print(PREFIX .. tostring(msg)) end

-- What happened during the last purchases, for the diagnosis and bug reports.
local log = {}
local function Log(fmt, ...)
	local ok, text = pcall(format, fmt, ...)
	log[#log + 1] = ("%.2f  %s"):format(GetTime(), ok and text or fmt)
	if #log > 60 then tremove(log, 1) end
end

local function Money(copper)
	copper = floor((copper or 0) + 0.5)
	if GetMoneyString then return GetMoneyString(copper, true) end
	local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
	return (g > 0 and (g .. "g ") or "") .. ((g > 0 or s > 0) and (s .. "s ") or "") .. c .. "c"
end

-- What a vendor pays for the item (0: cannot be sold). Entries from older scans get it on demand.
local function VendorOf(e)
	if e.vendor == nil then
		local sell = select(11, GetItemInfo(e.id))
		if sell == nil then return 0 end -- item data still loading
		e.vendor = sell
	end
	return e.vendor
end

-- What the item costs after selling it to a vendor (negative: profit).
local function NetCost(e)
	return (e.price or 0) - VendorOf(e)
end

local function Ago(t)
	local s = time() - (t or 0)
	if s < 60 then return L["just now"] end
	if s < 3600 then return L["%d min ago"]:format(floor(s / 60)) end
	return L["%d h ago"]:format(floor(s / 3600))
end

local Redraw, UpdateBuyButton
local function SetStatus(msg)
	statusText = msg or ""
	if ui then
		ui.status:SetText(statusText)
		ns.FitLine(ui.status)
	end
end

-- A one-line text that must not be cut: back to its own font size, then one point smaller at a
-- time (not under 8) while it is wider than its room. The text itself is never shortened.
function ns.FitLine(fs)
	local font, size, flags = fs:GetFont()
	if not font then return end
	fs.fitBase = fs.fitBase or size
	size = fs.fitBase
	fs:SetFont(font, size, flags)
	local room = fs:GetWidth()
	if not room or room <= 0 then return end
	-- the unbounded width: GetStringWidth of a cut line can stop at the room's edge
	while size > 8 and ((fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()) or fs:GetStringWidth()) > room do
		size = size - 1
		fs:SetFont(font, size, flags)
	end
end

---------------------------------------------------------------------------
-- Slots, armor and weapon types
---------------------------------------------------------------------------

local SLOT_OF = {
	INVTYPE_HEAD = "head", INVTYPE_SHOULDER = "shoulder", INVTYPE_CLOAK = "back",
	INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_BODY = "shirt", INVTYPE_TABARD = "tabard",
	INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands", INVTYPE_WAIST = "waist", INVTYPE_LEGS = "legs",
	INVTYPE_FEET = "feet",
	INVTYPE_WEAPON = "weapon", INVTYPE_2HWEAPON = "weapon", INVTYPE_WEAPONMAINHAND = "weapon",
	INVTYPE_RANGED = "weapon", INVTYPE_RANGEDRIGHT = "weapon", INVTYPE_THROWN = "weapon",
	INVTYPE_WEAPONOFFHAND = "offhand", INVTYPE_SHIELD = "offhand", INVTYPE_HOLDABLE = "offhand",
}
local SLOTS = {
	{ "all", L["All slots"] }, { "head", L["Head"] }, { "shoulder", L["Shoulder"] }, { "back", L["Back"] },
	{ "chest", L["Chest"] }, { "shirt", L["Shirt"] }, { "tabard", L["Tabard"] }, { "wrist", L["Wrist"] },
	{ "hands", L["Hands"] }, { "waist", L["Waist"] }, { "legs", L["Legs"] }, { "feet", L["Feet"] },
	{ "weapon", L["Weapons"] }, { "offhand", L["Off-hands & shields"] },
}
local SLOT_NAMES = {}
for _, s in ipairs(SLOTS) do SLOT_NAMES[s[1]] = s[2] end

-- Armor types a class wears (1 cloth, 2 leather, 3 mail, 4 plate): the classes that
-- change at level 40 keep both, so you can collect for later.
local ARMOR = {
	WARRIOR = { [3] = true, [4] = true }, PALADIN = { [3] = true, [4] = true },
	HUNTER = { [2] = true, [3] = true }, SHAMAN = { [2] = true, [3] = true },
	ROGUE = { [2] = true }, DRUID = { [2] = true },
	PRIEST = { [1] = true }, MAGE = { [1] = true }, WARLOCK = { [1] = true },
}
local SHIELD = { WARRIOR = true, PALADIN = true, SHAMAN = true }
-- Weapon subclasses: 0 1h axe, 1 2h axe, 2 bow, 3 gun, 4 1h mace, 5 2h mace, 6 polearm,
-- 7 1h sword, 8 2h sword, 10 staff, 13 fist, 15 dagger, 16 thrown, 18 crossbow, 19 wand
local WEAPONS
do
	local function set(...)
		local t = {}
		for i = 1, select("#", ...) do t[select(i, ...)] = true end
		return t
	end
	WEAPONS = {
		WARRIOR = set(0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18),
		PALADIN = set(0, 1, 4, 5, 6, 7, 8),
		HUNTER = set(0, 1, 2, 3, 6, 7, 8, 10, 13, 15, 16, 18),
		ROGUE = set(2, 3, 4, 7, 13, 15, 16, 18),
		PRIEST = set(4, 10, 15, 19),
		SHAMAN = set(0, 1, 4, 5, 10, 13, 15),
		MAGE = set(7, 10, 15, 19),
		WARLOCK = set(7, 10, 15, 19),
		DRUID = set(4, 5, 10, 13, 15),
	}
end

local classCache = { class = select(2, UnitClass("player")), can = {} }

local function ClassFits(e)
	local class = classCache.class
	if not class then
		class = select(2, UnitClass("player"))
		classCache.class = class
	end
	local can = classCache.can[e.source]
	if can == nil and TC.PlayerCanCollectSource then
		local ok, hasData, okCan = pcall(TC.PlayerCanCollectSource, e.source)
		if ok and hasData then
			can = okCan and true or false
			classCache.can[e.source] = can
		end
	end
	if can == false then return false end
	if e.class == 4 then
		-- cloaks, shirts, tabards, off-hand frills and cosmetics fit everyone
		if e.inv == "INVTYPE_CLOAK" or e.sub == 0 or e.sub == 5 then return true end
		if not ARMOR[class] then return true end -- a class this table does not know
		if e.sub == 6 then return SHIELD[class] or false end
		return ARMOR[class][e.sub] or false
	elseif e.class == 2 then
		local w = WEAPONS[class]
		if not w then return true end
		return w[e.sub] or e.sub == 20 or false -- fishing poles fit everyone
	end
	return true
end

---------------------------------------------------------------------------
-- Collected or not
---------------------------------------------------------------------------

-- Can your account collect this source at all? The game says no for looks that are
-- already settled for you (the tooltip then shows no collection line). nil: data not loaded.
-- Forever also says no for gear the current character cannot wear (mail on a cloth wearer),
-- even when the item is not collected: then "api", the collection API decides, not the tooltip.
local collectable = {}
local function Collectable(source)
	local c = collectable[source]
	if c ~= nil then return c end
	if not TC.AccountCanCollectSource then return true end
	local ok, hasData, can = pcall(TC.AccountCanCollectSource, source)
	if not ok then return true end
	if not hasData then return nil end
	---@type boolean|string
	local verdict = can and true or false
	if not can and TC.PlayerCanCollectSource then
		local okP, pData, pCan = pcall(TC.PlayerCanCollectSource, source)
		local okI, info = pcall(TC.GetSourceInfo, source)
		if okP and pData and not pCan and okI and type(info) == "table" and info.isCollected == false then
			verdict = "api"
		end
	end
	collectable[source] = verdict
	return collectable[source]
end

local function SourceKnown(source)
	local c = known.src[source]
	if c ~= nil then return c end
	local k = false
	local ok, info = pcall(TC.GetSourceInfo, source)
	if ok and type(info) == "table" and info.isCollected then k = true end
	if not k and TC.PlayerHasTransmogItemModifiedAppearance then
		local ok2, has = pcall(TC.PlayerHasTransmogItemModifiedAppearance, source)
		if ok2 and has then k = true end
	end
	if not k and type(info) == "table" and info.itemID then
		if TC.PlayerHasTransmog then
			local ok3, has = pcall(TC.PlayerHasTransmog, info.itemID, info.itemModID or 0)
			if ok3 and has then k = true end
		end
		if not k and TC.PlayerHasTransmogByItemInfo then
			local ok4, has = pcall(TC.PlayerHasTransmogByItemInfo, info.itemID)
			if ok4 and has then k = true end
		end
	end
	known.src[source] = k
	return k
end

-- Is the look known through any item that has it?
local function VisualKnown(e)
	local v = e.visual
	if not v then return SourceKnown(e.source) end
	local c = known.vis[v]
	if c ~= nil then return c end
	local k = SourceKnown(e.source)
	if not k and TC.GetAppearanceInfoBySource then
		local ok, a = pcall(TC.GetAppearanceInfoBySource, e.source)
		if ok and type(a) == "table" and a.appearanceIsCollected then k = true end
	end
	if not k then
		local ok, sources = pcall(TC.GetAllAppearanceSources, v)
		if ok and type(sources) == "table" then
			for _, s in ipairs(sources) do
				if SourceKnown(s) then
					k = true
					break
				end
			end
		end
	end
	known.vis[v] = k
	return k
end

-- The game's own verdict, read from the item tooltip (the lines every player sees):
-- "unknown" look not collected, "other" look known through another item, "known".
-- nil: the tooltip had no say (data not loaded), the collection API decides.
local TIP_UNKNOWN = Global("TRANSMOGRIFY_TOOLTIP_APPEARANCE_UNKNOWN") or "You haven't collected this appearance"
local TIP_OTHER = Global("TRANSMOGRIFY_TOOLTIP_ITEM_UNKNOWN_APPEARANCE_KNOWN") or "You've collected this appearance, but not from this item"
local TIP_KNOWN = Global("TRANSMOGRIFY_TOOLTIP_APPEARANCE_KNOWN")
local OpenScanTip, GetScanTipLeft
do
	---@type GameTooltip
	local scanTip
	local scanTipLeft = {}

	-- item: an item ID, or an item link (random suffix items: "item:ID::::::suffix")
	OpenScanTip = function(item)
		if not scanTip then
			scanTip = CreateFrame("GameTooltip", "TransmogSweepScanTip", nil, "GameTooltipTemplate") --[[@as GameTooltip]]
		end
		scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
		scanTip:ClearLines()
		if type(item) == "string" then scanTip:SetHyperlink(item) else scanTip:SetItemByID(item) end
		return scanTip
	end

	GetScanTipLeft = function(i)
		local fs = scanTipLeft[i]
		if not fs then
			fs = _G["TransmogSweepScanTipTextLeft" .. i]
			scanTipLeft[i] = fs
		end
		return fs
	end
end

local function IsRed(r, g, b) return (r and r > 0.9 and g < 0.25 and b < 0.25) and true or false end

local function LineIsRed(c)
	if type(c) ~= "table" then return false end
	if c.GetRGB then return IsRed(c:GetRGB()) end
	return IsRed(c.r, c.g, c.b)
end

-- Walks the left lines of an item's tooltip (item ID, or an item link for random suffix items) in
-- order: from C_TooltipInfo, else from the hidden scan tooltip. fn(text, red, i) runs for each line
-- with text (red only with wantRed) until it returns a value, which is returned with the number of
-- lines read. Callers check line 1 for a tooltip still loading.
local function TipScan(item, fn, wantRed)
	local get = C_TooltipInfo and (type(item) == "string" and C_TooltipInfo.GetHyperlink or C_TooltipInfo.GetItemByID)
	local n = 0
	if get then
		local ok, data = pcall(get, item)
		local raw = ok and data and data.lines
		if raw then
			local surface = TooltipUtil and TooltipUtil.SurfaceArgs
			for i = 1, #raw do
				local line = raw[i]
				if surface and not line.leftText then pcall(surface, line) end
				local text = line.leftText
				if text then
					n = n + 1
					local r = fn(text, wantRed and LineIsRed(line.leftColor), n)
					if r ~= nil then return r, n end
				end
			end
			if n > 0 then return nil, n end
		end
	end
	local tip = OpenScanTip(item)
	local r
	for i = 1, tip:NumLines() do
		local fs = GetScanTipLeft(i)
		local text = fs and fs:GetText()
		if text then
			n = n + 1
			r = fn(text, wantRed and IsRed(fs:GetTextColor()), n)
			if r ~= nil then break end
		end
	end
	tip:Hide()
	return r, n
end

-- "loading" for the first line of a tooltip whose item data has not arrived yet
local function TipLoading(text, i)
	if i == 1 and (text == "" or text == RETRIEVING_ITEM_INFO) then return "loading" end
end

-- The tooltip verdict of an appearance: "unknown", "other" or "known" (a loaded tooltip without a
-- "not collected" line). nil: not loaded yet.
local TipState
do
	local function line(text, _, i)
		local r = TipLoading(text, i)
		if r then return r end
		if text == TIP_UNKNOWN then return "unknown" end
		if text == TIP_OTHER then return "other" end
		if TIP_KNOWN and text == TIP_KNOWN then return "known" end
	end

	TipState = function(item)
		local r, n = TipScan(item, line)
		if r == "loading" or (not r and n == 0) then return nil end
		return r or "known"
	end
end

local function LookMissing(e)
	if Collectable(e.source) == false then return false end
	if e.tip and e.tip ~= "api" then return e.tip == "unknown" end
	return not VisualKnown(e)
end

local function SourceMissing(e)
	if Collectable(e.source) == false then return false end
	if e.tip and e.tip ~= "api" then return e.tip ~= "known" end
	return not SourceKnown(e.source)
end

local function HideKey(e) return e.visual and ("v" .. e.visual) or ("s" .. e.source) end

local charKey
local function CharKey()
	if not charKey then
		local name = UnitName("player")
		if not name or name == UNKNOWNOBJECT then return "?" end
		charKey = name .. "-" .. (GetRealmName() or "")
	end
	return charKey
end

-- recipes are learned per character, appearances per account
local function BoughtKey(e)
	if e.kind == "recipe" then return e.source .. "@" .. CharKey() end
	return e.source
end

local function Bought(e)
	if not db.hideBought then return false end
	if e.kind == "recipe" then return db.bought[BoughtKey(e)] or false end
	return db.bought[e.source] or (db.unique and e.visual and db.bought["v" .. e.visual]) or false
end

---------------------------------------------------------------------------
-- Recipes: the professions of this character, and what a recipe's tooltip says
---------------------------------------------------------------------------

local RECIPE_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Recipe or 9
local profCache -- recipe subclass -> { name, rank, max }
local MyProfessions
do
	-- recipe subclass (item class 9) of a profession skill line
	local SUB_OF_SKILL = { [165] = 1, [197] = 2, [202] = 3, [164] = 4, [185] = 5, [171] = 6, [129] = 7,
		[333] = 8, [356] = 9, [755] = 10, [773] = 11 }

	local function AddProfessions(mine, byName, ...)
		for i = 1, select("#", ...) do
			local idx = select(i, ...)
			if idx ~= nil then
				local ok, name, _, rank, maxRank, _, _, skillLine = pcall(GetProfessionInfo, idx)
				local sub = ok and (SUB_OF_SKILL[skillLine] or byName[name])
				if sub then mine[sub] = { name = name, rank = rank or 0, max = maxRank or 0 } end
			end
		end
	end

	MyProfessions = function()
		if profCache then return profCache end
		local mine = {}
		local byName = {}
		local getSub = (C_Item and C_Item.GetItemSubClassInfo) or Global("GetItemSubClassInfo")
		if getSub then
			for sub = 1, 11 do
				local name = getSub(RECIPE_CLASS, sub)
				if name then byName[name] = sub end
			end
		end
		if GetProfessions and GetProfessionInfo then
			AddProfessions(mine, byName, GetProfessions())
		end
		if not next(mine) and GetNumSkillLines and GetSkillLineInfo then
			-- the skill line's name, by the profession's spell: the subclass name can differ from it
			-- outside English
			local spellName = (C_Spell and C_Spell.GetSpellName) or Global("GetSpellInfo")
			if not ns.english and spellName then
				for spell, sub in pairs({ [2108] = 1, [3908] = 2, [4036] = 3, [2018] = 4, [2550] = 5, [2259] = 6,
					[3273] = 7, [7411] = 8, [7620] = 9 }) do
					local name = spellName(spell)
					if name then byName[name] = sub end
				end
			end
			for i = 1, GetNumSkillLines() do
				local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
				local sub = name and not isHeader and byName[name]
				if sub then mine[sub] = { name = name, rank = rank or 0, max = maxRank or 0 } end
			end
		end
		profCache = mine
		-- remembered for the other characters (AltRecipes.lua)
		if db then pcall(ns.Alts.Snapshot, db, CharKey(), mine) end
		return mine
	end
end

-- A pattern for a whole line made from one of the game's format strings ("Requires %s (%d)"):
-- positions ("%1$s") dropped, magic characters escaped, %s and %d replaced by s and d (gsub
-- replacements, so "%%d+" for "%d+"). nil when the game has no such string.
local function LinePattern(fmt, s, d)
	if not fmt then return nil end
	fmt = fmt:gsub("%%%d%$", "%%"):gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
	if s then fmt = fmt:gsub("%%s", s) end
	if d then fmt = fmt:gsub("%%d", d) end
	return "^" .. fmt .. "$"
end

local KNOWN_TEXT = Global("ITEM_SPELL_KNOWN") or "Already known"
local SKILL_PATTERN = LinePattern(Global("ITEM_MIN_SKILL") or "Requires %s (%d)", "(.+)", "(%%d+)")

-- "Requires " in the client's language, for lines the full pattern misses
local SKILL_PREFIX = ((Global("ITEM_MIN_SKILL") or "Requires %s (%d)"):match("^(.-)%%") or "Requires ")

-- What a recipe's tooltip says for this character. nil: data not loaded.
-- known: "Already known". skill: required skill. canLearn: its requirements are not red.
-- Recipes that make an item show that item's tooltip in between (with its own "Requires
-- Level"), so only requirement lines count: the last "Requires <profession> (n)" is the
-- recipe's own; specialisation and reputation lines count when red.
local REQ_PATTERNS = {}
for _, name in ipairs({ "ITEM_REQ_SKILL", "ITEM_REQ_REPUTATION" }) do
	REQ_PATTERNS[#REQ_PATTERNS + 1] = LinePattern(Global(name), ".+")
end
local LEVEL_PATTERN = LinePattern(Global("ITEM_MIN_LEVEL") or "Requires Level %d", nil, "%%d+")

local function ParseRecipeLine(rawText, red, lineIdx, st)
	local text = rawText
	if text:find("|", 1, true) then
		text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	end
	if text:find("^%s") or text:find("%s$") then
		text = text:gsub("^%s+", ""):gsub("%s+$", "")
	end
	if text == KNOWN_TEXT then
		st.known = true
	elseif lineIdx > 1 and not text:find(LEVEL_PATTERN) then
		local _, skill = text:match(SKILL_PATTERN)
		if not skill and text:find(SKILL_PREFIX, 1, true) == 1 then skill = text:match("%((%d+)%)$") end
		if not skill and not text:find("[,(]") then
			-- specialisation or reputation: kept for other characters, whatever its colour here
			for j = 1, #REQ_PATTERNS do
				if text:find(REQ_PATTERNS[j]) then st.req = text end
			end
		end
		if skill then
			st.skill = tonumber(skill)
			return red, nil -- the last one wins: the recipe's own
		elseif red then
			for j = 1, #REQ_PATTERNS do
				if text:find(REQ_PATTERNS[j]) then return nil, true end
			end
		end
	end
	return nil, nil
end

local RecipeState
do
	local st, skillRed, otherRed -- the tooltip being read
	local function line(text, red, i)
		if TipLoading(text, i) then return "loading" end
		if i == 1 then st = { known = false, canLearn = true } end
		local sr, orr = ParseRecipeLine(text, i > 1 and red or false, i, st)
		if sr ~= nil then skillRed = sr end
		if orr then otherRed = true end
	end

	RecipeState = function(itemID)
		st, skillRed, otherRed = nil, false, false
		local r = TipScan(itemID, line, true)
		local out = st
		st = nil
		if r == "loading" or not out then return nil end
		out.canLearn = not skillRed and not otherRed
		if db then pcall(ns.Alts.Checked, db, CharKey(), itemID, out.known) end
		return out
	end
end

local function RecipeKnownCache()
	local key = CharKey()
	db.recipeKnown[key] = db.recipeKnown[key] or {}
	return db.recipeKnown[key]
end

---------------------------------------------------------------------------
-- Pets and mounts (item class 15: subclass 2 companion pets, 5 mounts), account-wide
---------------------------------------------------------------------------

local Pet = {} -- collectibles (pets, mounts, toys): constants and checks, one local for the main chunk
do
Pet.MISC_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Miscellaneous or 15
Pet.SUBS = { [2] = "pet", [5] = "mount" }
-- toys have no subclass of their own: most are Miscellaneous > Other, some Holiday
Pet.TOY_SUBS = { [3] = true, [4] = true }
Pet.KINDS = { { "all", L["All collectibles"] }, { "pet", L["Pets"] }, { "mount", L["Mounts"] }, { "toy", L["Toys"] } }
Pet.KIND_LABELS = {} -- filter key -> menu label
for _, k in ipairs(Pet.KINDS) do Pet.KIND_LABELS[k[1]] = k[2] end
Pet.KIND_NAMES = { pet = L["Pet"], mount = L["Mount"], toy = L["Toy"] }
Pet.TOY_TEXT = Global("TOY") or "Toy"
Pet.toy = {} -- itemID -> settled IsToy answer, asked once per session

-- Is this item a toy? true, false, or nil while its tooltip is loading. The toy line is among the
-- first four.
function Pet.ToyLine(text, _, i)
	if TipLoading(text, i) then return "loading" end
	if i > 4 then return false end
	if text == Pet.TOY_TEXT then return true end
end

function Pet.IsToy(itemID)
	local cached = Pet.toy[itemID]
	if cached ~= nil then return cached end
	if C_ToyBox and C_ToyBox.GetToyInfo then
		local ok, id = pcall(C_ToyBox.GetToyInfo, itemID)
		if ok and id then
			Pet.toy[itemID] = true
			return true
		end
	end
	local r, n = TipScan(itemID, Pet.ToyLine)
	local result
	if r == true or r == false then result = r elseif r == nil and n > 0 then result = false end
	Pet.toy[itemID] = result
	return result
end

-- Collectible kind of an item: "pet", "mount", "toy"; nil: not a collectible; false: tooltip still loading.
function Pet.KindOf(itemID, classID, subID)
	if classID ~= Pet.MISC_CLASS then return nil end
	if Pet.SUBS[subID] then return Pet.SUBS[subID] end
	if not Pet.TOY_SUBS[subID] then return nil end
	local toy = Pet.IsToy(itemID)
	if toy == nil then return false end
	return toy and "toy" or nil
end
Pet.KNOWN_PATTERN = LinePattern(Global("ITEM_PET_KNOWN") or "Collected (%d/%d)", nil, "%%d+")

-- What the pet and mount journals say about an entry: true collected, false not, nil no answer.
-- Caged battle pets (e.species) are asked by species: their item is the same cage for all.
function Pet.Journal(e)
	local itemID, kind = e.id, e.petKind
	if e.species then
		if C_PetJournal and C_PetJournal.GetNumCollectedInfo then
			local ok, num = pcall(C_PetJournal.GetNumCollectedInfo, e.species)
			if ok and num then return num > 0 end
		end
		return nil
	end
	if kind == "pet" and C_PetJournal and C_PetJournal.GetPetInfoByItemID then
		-- 13th return of GetPetInfoByItemID, shifted by pcall's ok (nil when the call fails)
		local species = select(14, pcall(C_PetJournal.GetPetInfoByItemID, itemID))
		if species and C_PetJournal.GetNumCollectedInfo then
			local ok2, num = pcall(C_PetJournal.GetNumCollectedInfo, species)
			if ok2 and num then return num > 0 end
		end
	elseif kind == "mount" and C_MountJournal and C_MountJournal.GetMountFromItem then
		local ok, mountID = pcall(C_MountJournal.GetMountFromItem, itemID)
		if ok and mountID and C_MountJournal.GetMountInfoByID then
			-- 11th return of GetMountInfoByID, shifted by pcall's ok (nil when the call fails)
			local collected = select(12, pcall(C_MountJournal.GetMountInfoByID, mountID))
			if collected ~= nil then return collected and true or false end
		end
	elseif kind == "toy" and PlayerHasToy then
		local ok, has = pcall(PlayerHasToy, itemID)
		if ok and has ~= nil then return has and true or false end
	end
	return nil
end

local function LineKnown(text)
	if text:find("|", 1, true) then text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
	return text == KNOWN_TEXT or text:find(Pet.KNOWN_PATTERN) ~= nil
end

-- Collected or not: the tooltip ("Collected (1/1)", "Already known") or the journal.
-- Known when either says so. nil: the tooltip is still loading.
-- The journal is asked first: it is cheap and settles owned items without a tooltip.
-- A caged pet's tooltip is the cage's, so for those only the journal counts (no answer: listed).
function Pet.KnownLine(text, _, i)
	if TipLoading(text, i) then return "loading" end
	if LineKnown(text) then return true end
end

function Pet.Known(e)
	local journal = Pet.Journal(e)
	if journal or e.species then return journal or false end
	local r, n = TipScan(e.id, Pet.KnownLine)
	if r == true then return true end
	if r == "loading" or n == 0 then return nil end
	return false
end
end

---------------------------------------------------------------------------
-- Known items outside the auction house: a tint on the game's item buttons at merchants, in the
-- bags, bank, mail and guild bank. Only textures of our own on those buttons, made once per button
-- and shown or hidden; the game's frames and functions are hooked with hooksecurefunc only.
---------------------------------------------------------------------------

local Known = { cache = {}, tries = {}, cls = {}, pending = {}, pendingBag = {},
	tint = setmetatable({}, { __mode = "k" }),  -- button -> { tex, tick }
	args = setmetatable({}, { __mode = "k" }),  -- button -> { item, place } of its last update
	placeOf = setmetatable({}, { __mode = "k" }), -- button -> place, or false
	noTick = setmetatable({}, { __mode = "k" }),  -- Baganator: button -> true (its corner widget is the tick), widget -> button
	ICONS = "Interface\\AddOns\\TransmogSweep\\Icons\\",
	PLACES = { "merchant", "bags", "bank", "mail", "guildbank" },
	-- frames whose item buttons are tinted, by name, for the place switches
	FRAMES = { { "^ContainerFrame", "bags" }, { "^BankFrame", "bank" }, { "^AccountBank", "bank" },
		{ "^GuildBankFrame", "guildbank" }, { "^InboxFrame", "mail" }, { "^OpenMailFrame", "mail" },
		{ "^SendMailFrame", "mail" }, { "^MailFrame", "mail" }, { "^MerchantFrame", "merchant" } },
	COLORS = { known = { 0.25, 0.75, 0.42, 0.5 }, later = { 0.88, 0.63, 0.25, 0.5 }, unusable = { 0.82, 0.28, 0.28, 0.5 } },
}
do
-- What an item is for this character: "known", "later" (skill or level too low), "unusable" (wrong
-- class, armour type or profession), false: none of these (new, or nothing to collect), nil: the
-- item's data is still loading. item: an item link or an item ID.
function Known.Of(item)
	local id, _, _, inv, _, classID, subID = GetItemInfoInstant(item)
	if type(item) == "string" then
		local species = tonumber(item:match("battlepet:(%d+)"))
		if species then return Pet.Journal({ species = species }) and "known" or false end
	end
	if not id then return nil end
	if classID == RECIPE_CLASS then
		local cache = RecipeKnownCache()
		if cache[id] then return "known" end
		local rs = RecipeState(id)
		if not rs then return nil end
		if rs.known then
			cache[id] = true
			return "known"
		end
		if not subID or subID < 1 or subID > 11 then return false end -- books and others: no profession
		local prof = MyProfessions()[subID]
		if not prof then return "unusable" end
		if not rs.canLearn or (rs.skill or 0) > (prof.rank or 0) then return "later" end
		return false
	end
	local kind = Pet.KindOf(id, classID, subID)
	if kind == false then return nil end
	if kind then
		local k = Pet.Known({ id = id, petKind = kind })
		if k == nil then return nil end
		return k and "known" or false
	end
	if classID ~= 2 and classID ~= 4 then return false end
	local visual, source = TC.GetItemInfo(item)
	if not source then return false end -- rings, trinkets and other gear without a look
	local can = Collectable(source)
	if can == nil then return nil end
	local e = { source = source, visual = visual, class = classID, sub = subID, inv = inv }
	local isKnown
	if can == "api" then
		isKnown = VisualKnown(e)
	else
		local tip = TipState(item)
		if not tip then return nil end
		isKnown = tip ~= "unknown" -- "other": the look is known through another item (Ben, #30 2a)
	end
	if isKnown then return "known" end
	if not ClassFits(e) then return "unusable" end
	local req = select(5, GetItemInfo(item))
	if req and req > (UnitLevel("player") or 0) then return "later" end
	return false
end

-- What a cached item is, so a change empties only its part of the cache: "recipe", "pet", "gear".
function Known.ClassOf(item)
	local id, _, _, _, _, classID, subID = GetItemInfoInstant(item)
	if type(item) == "string" and item:find("battlepet:", 1, true) then return "pet" end
	if not id then return "gear" end
	if classID == RECIPE_CLASS then return "recipe" end
	local kind = Pet.KindOf(id, classID, subID)
	if kind then return "pet" end
	return "gear"
end

-- Known.Of with a cache per item; nil (still loading) is not kept.
function Known.State(item)
	local s = Known.cache[item]
	if s ~= nil then return s end
	s = Known.Of(item)
	if s ~= nil then
		Known.cache[item] = s
		Known.cls[item] = Known.ClassOf(item)
	end
	return s
end

-- An item still loading: asked again a little later, at most 10 times (Known.Retry).
function Known.Wait(item, bag)
	local n = (Known.tries[item] or 0) + 1
	Known.tries[item] = n
	if n > 10 then
		Known.pending[item], Known.pendingBag[item] = nil, nil
		return
	end
	Known.pending[item] = true
	if bag then Known.pendingBag[item] = true end
	Known.Later()
end

-- The place a button belongs to: "bags", "bank", "mail", "guildbank", "merchant"; false: none of ours.
function Known.Place(button)
	local p = Known.placeOf[button]
	if p ~= nil then return p end
	p = false
	local f, depth = button, 0
	while f and depth < 6 and not p do
		local name = f.GetName and f:GetName()
		if name then
			for _, m in ipairs(Known.FRAMES) do
				if name:find(m[1]) then
					p = m[2]
					break
				end
			end
		end
		f = f.GetParent and f:GetParent()
		depth = depth + 1
	end
	Known.placeOf[button] = p
	return p
end

function Known.Hide(button)
	local t = Known.tint[button]
	if t then
		t.tex:Hide()
		t.dot:Hide()
		t.tick:Hide()
	end
end

-- Recipes get the tint over the whole icon; gear, pets and the rest only a small dot in the corner
-- (Ben, Dec 2026), plus the tick for known ones.
function Known.Full(item)
	local _, _, _, _, _, classID = GetItemInfoInstant(item)
	return classID == RECIPE_CLASS
end

-- A small round dot in the top left corner of an icon.
function Known.Dot(parent, anchor)
	local dot = parent:CreateTexture(nil, "OVERLAY", nil, 6)
	dot:SetSize(9, 9)
	dot:SetPoint("TOPLEFT", anchor, "TOPLEFT", 2, -2)
	dot:SetColorTexture(1, 1, 1, 1)
	if parent.CreateMaskTexture then
		local mask = parent:CreateMaskTexture()
		mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(dot)
		dot:AddMaskTexture(mask)
	end
	return dot
end

-- Shows a state on a button: the tint (recipes) or the dot (the rest); made on first use.
function Known.Paint(button, state, full)
	local t = Known.tint[button]
	if not t then
		local icon = button.icon or button.Icon or (button.GetName and button:GetName() and _G[button:GetName() .. "IconTexture"])
		local anchor = icon and icon.GetObjectType and icon or button
		local tex = button:CreateTexture(nil, "ARTWORK", nil, 7)
		tex:SetAllPoints(anchor)
		tex:SetColorTexture(1, 1, 1, 1)
		local tick = button:CreateTexture(nil, "OVERLAY", nil, 7)
		tick:SetTexture(Known.ICONS .. "tick")
		tick:SetSize(12, 12)
		tick:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -1, -1)
		t = { tex = tex, tick = tick, dot = Known.Dot(button, anchor) }
		Known.tint[button] = t
	end
	local c = db.knownColors[state] or Known.COLORS[state]
	t.tex:SetVertexColor(c[1], c[2], c[3], c[4] or 0.5)
	t.tex:SetShown(full and true or false)
	t.dot:SetVertexColor(c[1], c[2], c[3], 1)
	t.dot:SetShown(not full and state ~= "known")
	t.tick:SetShown(state == "known" and db.knownTick and not Known.noTick[button])
end

-- Tints one button for an item at a place, or takes the tint off. Items still loading are asked
-- again a little later (Known.Retry).
function Known.Apply(button, item, place)
	if not button then return end
	if not item or not place or not db then
		Known.args[button] = nil
		return Known.Hide(button)
	end
	local args = Known.args[button]
	if args then args[1], args[2] = item, place else Known.args[button] = { item, place } end
	if not db.knownOn or not db.knownPlaces[place] then return Known.Hide(button) end
	local state = Known.State(item)
	if state == nil then
		Known.Hide(button)
		Known.Wait(item)
		return
	end
	Known.tries[item], Known.pending[item] = nil, nil
	-- merchants show what you cannot use in red already (Ben, #30 4a)
	if not state or (state == "unusable" and place == "merchant") then return Known.Hide(button) end
	Known.Paint(button, state, Known.Full(item))
end

-- Every button tinted before, again (settings changed, something learned). Asks Baganator to redraw
-- all its buttons, so only for such a change, never for item data arriving (Known.Retry).
function Known.RefreshAll()
	Known.waiting, Known.full = false, false
	wipe(Known.pending)
	wipe(Known.pendingBag)
	for button, args in pairs(Known.args) do
		if button:IsVisible() then Known.Apply(button, args[1], args[2]) end
	end
	if not (db and db.knownOn) then
		for button in pairs(Known.tint) do Known.Hide(button) end
	end
	local bag = Global("Baganator")
	if Known.bagOn and bag and bag.API and bag.API.RequestItemButtonsRefresh then pcall(bag.API.RequestItemButtonsRefresh) end
end

-- Item data arrived for some of the items that were loading (Dec 25, SpikeSpotter: every retry redrew
-- every button and made Baganator redraw all of its own, 16 + 33 ms): only the buttons showing one of
-- those items are tinted again, and Baganator is asked only when one of its items has an answer now.
function Known.Retry()
	Known.waiting = false
	if Known.full then return Known.RefreshAll() end
	local done, bagDone, left = {}, false, false
	for item in pairs(Known.pending) do
		if Known.State(item) ~= nil then
			done[item] = true
			if Known.pendingBag[item] then bagDone = true end
			Known.pending[item], Known.pendingBag[item], Known.tries[item] = nil, nil, nil
		else
			left = true
		end
	end
	for button, args in pairs(Known.args) do
		if done[args[1]] and button:IsVisible() then Known.Apply(button, args[1], args[2]) end
	end
	local bag = Global("Baganator")
	if bagDone and Known.bagOn and bag and bag.API and bag.API.RequestItemButtonsRefresh then
		pcall(bag.API.RequestItemButtonsRefresh)
	end
	-- the rest once more, each item up to its 10 tries
	if left then
		for item in pairs(Known.pending) do
			local n = (Known.tries[item] or 0) + 1
			Known.tries[item] = n
			if n > 10 then Known.pending[item], Known.pendingBag[item] = nil, nil end
		end
		if next(Known.pending) then Known.Later() end
	end
end

-- full: every button again (Known.RefreshAll), else only the items still loading (Known.Retry).
function Known.Later(full)
	if full then Known.full = true end
	if Known.waiting then return end
	Known.waiting = true
	C_Timer.After(0.5, Known.Retry)
end

-- Something learned (or a level gained): the states are worked out again. kind ("recipe", "pet",
-- "gear"): only the items of that kind; nil: all of them.
function Known.Reset(kind)
	if kind then
		for item, c in pairs(Known.cls) do
			if c == kind then Known.cache[item], Known.cls[item] = nil, nil end
		end
	else
		wipe(Known.cache)
		wipe(Known.cls)
	end
	wipe(Known.tries)
	Known.Later(true)
end

-- The link an item button shows: from the game's call, else from the button (bank) or the open mail.
function Known.LinkOf(button, item, place)
	if type(item) == "string" then return item end
	local info = button.itemInfo
	if type(info) == "table" and info.hyperlink then return info.hyperlink end
	if place == "mail" and item then
		local open = Global("OpenMailFrame")
		local inbox = Global("InboxFrame")
		local list = open and open.OpenMailAttachments
		if list and inbox and inbox.openMailID and GetInboxItemLink then
			for i, b in ipairs(list) do
				if b == button then return GetInboxItemLink(inbox.openMailID, i) or item end
			end
		end
	end
	return item
end

-- The game's item buttons in bags, bank, mail and guild bank all go through SetItemButtonQuality.
function Known.OnQuality(button, _, item)
	if not db or not button or Known.noTick[button] then return end -- Baganator buttons: its widget
	local place = Known.Place(button)
	if not place or place == "merchant" then return end
	Known.Apply(button, item and Known.LinkOf(button, item, place), place)
end

-- The merchant's page (or the buyback page) after the game filled it.
function Known.OnMerchant()
	if not db then return end
	local frame = Global("MerchantFrame")
	if not frame then return end
	local buyback = frame.selectedTab ~= 1
	local perPage = buyback and (Global("BUYBACK_ITEMS_PER_PAGE") or 12) or (Global("MERCHANT_ITEMS_PER_PAGE") or 10)
	local count = buyback and GetNumBuybackItems() or GetMerchantNumItems()
	for i = 1, 12 do
		local button = _G["MerchantItem" .. i .. "ItemButton"]
		if button then
			local index = buyback and i or ((frame.page or 1) - 1) * perPage + i
			local link
			if i <= perPage and index <= count then
				link = buyback and GetBuybackItemLink(index) or GetMerchantItemLink(index)
			end
			Known.Apply(button, link, "merchant")
		end
	end
end

-- Baganator (optional, only when it is loaded): a corner widget through its public plugin API. The
-- widget is the tick; the tint is our texture on Baganator's button, as on the game's.
function Known.BagUpdate(widget, details)
	local button = Known.noTick[widget]
	local link = type(details) == "table" and details.itemLink or nil
	if not button or not db then return false end
	-- the tint lives on the widget (anchored over the button), so Baganator hides it with the widget
	-- when the slot changes or empties, e.g. after sorting (Ben, Dec 2026)
	Known.Hide(button)
	local place = "bags"
	local f, depth = button, 0
	while f and depth < 8 do
		local name = f.GetName and f:GetName()
		if name and name:find("[Bb]ank") then
			place = name:find("[Gg]uild") and "guildbank" or "bank"
			break
		end
		f = f.GetParent and f:GetParent()
		depth = depth + 1
	end
	if not (link and db.knownOn and db.knownPlaces[place]) then return false end
	local state = Known.State(link)
	if state == nil then
		Known.Wait(link, true)
		return nil
	end
	Known.tries[link], Known.pending[link] = nil, nil
	if not state then return false end
	local c = db.knownColors[state] or Known.COLORS[state]
	local full = Known.Full(link)
	widget.tint:SetVertexColor(c[1], c[2], c[3], c[4] or 0.5)
	widget.tint:SetShown(full)
	widget.dot:SetVertexColor(c[1], c[2], c[3], 1)
	widget.dot:SetShown(not full and state ~= "known")
	widget.tick:SetShown(state == "known" and db.knownTick and true or false)
	return true
end

function Known.Baganator()
	local bag = Global("Baganator")
	local api = bag and bag.API
	if Known.bagOn or not (api and api.RegisterCornerWidget) then return end
	Known.bagOn = true
	pcall(api.RegisterCornerWidget, "TransmogSweep: " .. L["known items"], "transmogsweep_known", function(widget, details)
		local ok, r = pcall(Known.BagUpdate, widget, details)
		if ok then return r end
		return false
	end, function(button)
		local widget = CreateFrame("Frame", nil, button)
		widget:SetSize(12, 12)
		local icon = button.icon or button.Icon
		local tint = widget:CreateTexture(nil, "ARTWORK")
		if icon and icon.GetObjectType then tint:SetAllPoints(icon) else tint:SetAllPoints(button) end
		tint:SetColorTexture(1, 1, 1, 1)
		widget.tint = tint
		widget.dot = Known.Dot(widget, icon and icon.GetObjectType and icon or button)
		local tex = widget:CreateTexture(nil, "OVERLAY")
		tex:SetAllPoints()
		tex:SetTexture(Known.ICONS .. "tick")
		widget.tick = tex
		Known.noTick[widget] = button -- widget -> its button
		Known.noTick[button] = true
		return widget
	end, { corner = "top_right", priority = 1 })
end

-- A hook must never stop the game's own code: errors are caught and shown once.
function Known.Safe(fn)
	return function(...)
		local ok, err = pcall(fn, ...)
		if not ok and not Known.failed then
			Known.failed = true
			Print(err)
		end
	end
end

function Known.Hook()
	if Known.hooked then return end
	Known.hooked = true
	if type(Global("SetItemButtonQuality")) == "function" then hooksecurefunc("SetItemButtonQuality", Known.Safe(Known.OnQuality)) end
	local merchant = Known.Safe(Known.OnMerchant)
	for _, name in ipairs({ "MerchantFrame_UpdateMerchantInfo", "MerchantFrame_UpdateBuybackInfo", "MerchantFrame_UpdateItemQualityBorders" }) do
		if type(_G[name]) == "function" then hooksecurefunc(name, merchant) end
	end
end
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------

local SortView
do
	local SORT_FIELDS = {
		name = function(e) return e.nameLower or (e.name or ""):lower() end,
		slot = function(e) return e.inv or e.profName or e.petKind or "" end,
		type = function(e)
			if e.kind == "recipe" then return e.rs and e.rs.skill or 0 end
			return e.subName or ""
		end,
		-- recipes for all characters show "For" here instead of the level
		level = function(e)
			if e.kind == "recipe" and ns.AltView.On() then return ns.AltView.SortValue(e) end
			return e.req or 0
		end,
		count = function(e) return e.n or 0 end,
		price = function(e) return e.price or 0 end,
		vendor = function(e) return VendorOf(e) - (e.price or 0) end, -- profit when sold to a vendor
		-- profit when disenchanted; without a value behind every other
		de = function(e)
			local v = ns.VF.sortValues[e]
			if v == nil then
				local value = ns.VF.DEValue(e)
				v = value and value - (e.price or 0) or -math.huge
				ns.VF.sortValues[e] = v
			end
			return v
		end,
	}
	local sortGet = SORT_FIELDS.price
	local sortDesc = false

	local function CompareView(a, b)
		local x, y = sortGet(a), sortGet(b)
		-- no disenchant value (-math.huge): behind every other, ascending and descending
		if x ~= y and (x == -math.huge or y == -math.huge) then return y == -math.huge end
		if x == y then
			-- a fixed order for ties (same price, same slot …): the list must not reshuffle
			-- between two builds, or "the next row" changes under the cursor
			if (a.price or 0) ~= (b.price or 0) then return (a.price or 0) < (b.price or 0) end
			if (a.name or "") ~= (b.name or "") then return (a.name or "") < (b.name or "") end
			return a.source < b.source
		end
		if sortDesc then return x > y end
		return x < y
	end

	SortView = function()
		local s = db.sort
		local sKey = s and s.key or (not s and "price")
		sortDesc = (s and s.desc) and true or false
		-- sorted by a column that is not there now (recipes, no VendorFloor): by price
		if sKey == "de" and not ns.VF.DEOn() then sKey, sortDesc = "price", false end
		sortGet = SORT_FIELDS[sKey] or SORT_FIELDS.price
		if sKey == "de" then wipe(ns.VF.sortValues) end
		tsort(view, CompareView)
	end
end

-- WoW gives addons no colour of an item. The names do: "Crimson Silk Robe", "Black Mageweave
-- Leggings". A colour matches when the name of the item, or of any item with the same look,
-- holds one of its words.
local COLORS = {
	{ "any", L["Any colour"] },
	{ "red", L["Red"], { "red", "crimson", "scarlet", "blood", "ruby", "flame", "fire", "burning", "cardinal" } },
	{ "blue", L["Blue"], { "blue", "azure", "sapphire", "frost", "ice", "sky", "tide", "cobalt", "ocean" } },
	{ "green", L["Green"], { "green", "emerald", "jade", "verdant", "forest", "moss", "nature" } },
	{ "black", L["Black"], { "black", "shadow", "dark", "ebon", "night", "obsidian", "midnight", "onyx" } },
	{ "white", L["White"], { "white", "silver", "pale", "frost", "moonlight", "ivory", "snow", "holy" } },
	{ "gold", L["Gold & yellow"], { "gold", "golden", "yellow", "sun", "amber", "bronze", "brass" } },
	{ "purple", L["Purple"], { "purple", "violet", "amethyst", "arcane", "twilight", "royal", "felcloth" } },
	{ "brown", L["Brown"], { "brown", "leather", "hide", "earth", "russet", "tanned", "bark" } },
	{ "gray", L["Gray"], { "gray", "grey", "iron", "steel", "stone", "ashen", "silver" } },
}
local COLORS_BY_KEY = {}
local COLOR_NAMES = {}
for _, c in ipairs(COLORS) do
	COLOR_NAMES[c[1]] = c[2]
	if c[3] then
		local padded = {}
		for i, w in ipairs(c[3]) do padded[i] = " " .. w .. " " end
		COLORS_BY_KEY[c[1]] = padded
	end
end
local lookNames = {} -- look -> normalized " word1 word2 " of all items sharing the look

local function LookText(e)
	local key = e.visual or e.source
	local t = lookNames[key]
	if t then return t end
	local parts = { e.nameLower or (e.name or ""):lower() }
	if e.visual then
		local ok, sources = pcall(TC.GetAllAppearanceSources, e.visual)
		if ok and type(sources) == "table" then
			for i, src in ipairs(sources) do
				if i > 30 then break end
				local ok2, info = pcall(TC.GetSourceInfo, src)
				if ok2 and type(info) == "table" and info.name then parts[#parts + 1] = info.name:lower() end
			end
		end
	end
	-- outside English only punctuation goes: %a would cut letters like umlauts out of the names
	t = " " .. tconcat(parts, " "):gsub(ns.english and "[^%a]" or "%p", " ") .. " "
	lookNames[key] = t
	return t
end

-- the words are English: off on other clients (db.color is left as it is)
local function ColorFits(e)
	local words = ns.english and db.color and COLORS_BY_KEY[db.color]
	if not words then return true end
	local text = LookText(e)
	for i = 1, #words do
		if text:find(words[i], 1, true) then return true end
	end
	return false
end

-- Frame-budgeted async verification for entries missing tooltip verdicts (e.g. recipes after
-- login/skill gain, or items whose tooltip was still loading during the scan).
local asyncVerify = { active = false, mode = nil, list = {}, failed = {}, i = 0, lastRedraw = 0, hadNil = false, retryAfter = 0, setStatus = false }

function asyncVerify.Cancel()
	asyncVerify.active = false
	asyncVerify.mode = nil
	asyncVerify.i = 0
	asyncVerify.hadNil = false
	asyncVerify.setStatus = false
	wipe(asyncVerify.list)
end

-- Tooltip verdict of an appearance entry: random suffix items are read from their suffix link,
-- and gear this character cannot wear shows no collection line, so the API decides ("api").
function asyncVerify.EntryTip(e)
	local tip = TipState(e.suffixLink or e.id)
	if tip == "known" and e.api then return "api" end
	return tip
end

function asyncVerify.Tick()
	if not asyncVerify.active then return end
	if scan.active or not ahOpen or asyncVerify.mode ~= mode or not (ui and ui:IsShown()) then
		asyncVerify.Cancel()
		dirty = true
		return
	end
	local list = asyncVerify.list
	local failed = asyncVerify.failed
	local isRecipe = asyncVerify.mode == "recipe"
	local isPet = asyncVerify.mode == "pet"
	local knownCache = isRecipe and RecipeKnownCache() or nil
	local stop = debugprofilestop() + 3.5
	local reqLoad = C_Item and C_Item.RequestLoadItemDataByID
	while asyncVerify.i < #list and debugprofilestop() < stop do
		asyncVerify.i = asyncVerify.i + 1
		local e = list[asyncVerify.i]
		local answered -- nil: nothing to ask; false: no answer yet (data still loading)
		if isPet then
			if e.ps == nil then
				local ps = Pet.Known(e)
				answered = ps ~= nil
				if answered then
					e.ps = ps
					if ps then items[e.source] = nil end
				end
			end
		elseif isRecipe then
			if e.rs == nil then
				local rs = RecipeState(e.id)
				answered = rs and true or false
				if rs then
					e.rs = rs
					-- kept in items: another character may still need it (the view leaves it out)
					if rs.known and knownCache then knownCache[e.id] = true end
				end
			end
		elseif e.tip == nil and not db.tipFallback then
			local tip = asyncVerify.EntryTip(e)
			answered = tip and true or false
			if tip then
				e.tip = tip
				if tip == "known" then
					db.tipCache[e.id] = "known"
					items[e.source] = nil
				end
			end
		end
		if answered then
			failed[e.id] = nil
		elseif answered == false then
			failed[e.id] = (failed[e.id] or 0) + 1
			asyncVerify.hadNil = true
			if reqLoad then reqLoad(e.id) end
		end
	end
	local now = GetTime()
	if asyncVerify.i < #list then
		if not buy.state then
			asyncVerify.setStatus = true
			SetStatus((isRecipe and L["Checking your recipes (%d of %d) …"]
				or L["Checking your collection (%d of %d) …"]):format(asyncVerify.i, #list))
		end
		if now - asyncVerify.lastRedraw > 0.35 then
			asyncVerify.lastRedraw = now
			dirty = true
			if not buy.state and Redraw then Redraw() end
		end
		C_Timer.After(0, asyncVerify.Tick)
	else
		local hadNil = asyncVerify.hadNil
		local clearStatus = asyncVerify.setStatus
		asyncVerify.Cancel()
		asyncVerify.retryAfter = hadNil and (now + 0.35) or 0
		dirty = true
		if clearStatus and not buy.state then SetStatus("") end
		if not buy.state and Redraw then Redraw() end
	end
end

function asyncVerify.Start()
	if asyncVerify.active or not asyncVerify.list[1] or scan.active or not ahOpen then return end
	asyncVerify.active = true
	asyncVerify.mode = mode
	asyncVerify.i = 0
	asyncVerify.lastRedraw = GetTime()
	asyncVerify.hadNil = false
	asyncVerify.setStatus = false
	local delay = max(0, (asyncVerify.retryAfter or 0) - GetTime())
	C_Timer.After(delay, asyncVerify.Tick)
end

local function BuildRecipeView(queue)
	local mine = MyProfessions()
	local search = (db.search or ""):lower()
	local maxPrice = (db.maxGold or 0) * 10000
	local knownCache = RecipeKnownCache()
	local failed = asyncVerify.failed
	-- all my characters: listed while at least one of them still needs it
	local alts = ns.AltView.On()
	local subs = alts and ns.AltView.Subs() or mine
	-- a profession that left the list (a character forgotten): all, as the button then says
	local only = subs[db.recipeProf] and db.recipeProf or "all"
	for _, e in pairs(items) do
		local prof = mine[e.sub]
		ns.AltView.of[e] = nil
		if subs[e.sub] and not e.pending
			and (only == "all" or only == e.sub)
			and (maxPrice <= 0 or e.price <= maxPrice)
			and not db.hidden[HideKey(e)]
			and (alts or not knownCache[e.id])
			and (search == "" or (e.nameLower or (e.name or ""):lower()):find(search, 1, true))
			and (alts or not Bought(e)) then
			e.profName = prof and prof.name or ns.AltView.ProfName(e.sub)
			local rs = e.rs
			if rs == nil then
				if queue and (failed[e.id] or 0) < 3 then queue[#queue + 1] = e end
			else
				-- the tooltip's red colour, and the skill compared with your own rank
				e.learnable = prof ~= nil and rs.canLearn and not (rs.skill and (prof.rank or 0) < rs.skill) or false
				if rs.known then knownCache[e.id] = true end
				if alts then
					local who = ns.AltView.Who(e)
					if who.lacking[1] and (who.now[1] or not db.learnableOnly) then view[#view + 1] = e end
				elseif not rs.known and (e.learnable or not db.learnableOnly) then
					view[#view + 1] = e
				end
			end
		end
	end
end

function Pet.BuildView(queue)
	local search = (db.search or ""):lower()
	local maxPrice = (db.maxGold or 0) * 10000
	local failed = asyncVerify.failed
	for _, e in pairs(items) do
		if not e.pending
			and (db.petKind == "all" or db.petKind == e.petKind)
			and (maxPrice <= 0 or e.price <= maxPrice)
			and not db.hidden[HideKey(e)]
			and (search == "" or (e.nameLower or (e.name or ""):lower()):find(search, 1, true))
			and not Bought(e) then
			if e.ps == nil then
				if queue and (failed[e.id] or 0) < 3 then queue[#queue + 1] = e end
			elseif e.ps == false then
				view[#view + 1] = e
			end
		end
	end
end

local viewScratch = { best = {}, same = {} }

-- The item a look is shown with (Unique appearances): with a net cost limit the one that costs
-- least after selling it to a vendor, else the cheapest. Ties go by price, name and source, the
-- list's own tie order, so the same item stays the look's row however the scan is stored.
function viewScratch.Better(e, b, maxNet)
	if maxNet then
		local x, y = NetCost(e), NetCost(b)
		if x ~= y then return x < y end
	end
	if e.price ~= b.price then return e.price < b.price end
	if (e.name or "") ~= (b.name or "") then return (e.name or "") < (b.name or "") end
	return e.source < b.source
end

---------------------------------------------------------------------------
-- Sets: transmog sets, how much of each is collected and what completing it costs.
-- One local for the main chunk. The view (Sets.on) shows sets instead of single appearances; it
-- uses the appearance scan, so the list underneath stays "mog". Sets are the game's item sets and
-- name sets, read from the collection (see Sets.Group); C_TransmogSets only counts with real data.
-- Sets.partial: no collection data, the sets come from the scanned items only.
local Sets = { on = false, pieces = {}, offers = {}, summaries = {}, open = {}, shown = {}, count = 0, none = {},
	coll = {}, info = {}, tried = {}, words = {}, made = {}, itemSets = {}, nameSets = {}, combined = {}, withSet = 0,
	load = { visuals = {}, vi = 0, queue = {}, qi = 0, retry = {}, round = 0, total = 0, failed = 0 } }

-- All sets of the game, read once per session. nil: this client has none.
-- An empty answer is asked again after a while: the client may load its set data late.
-- Sets.apiCount: what GetAllSets returned last (nil: no such call).
function Sets.List()
	if Sets.all then return Sets.all end
	if Sets.all == false and GetTime() - (Sets.allAt or 0) < 30 then return nil end
	local TS = C_TransmogSets
	local ok, all = false, nil
	if TS and TS.GetAllSets then ok, all = pcall(TS.GetAllSets) end
	Sets.apiCount = ok and type(all) == "table" and #all or nil
	Sets.all = (ok and type(all) == "table" and all[1]) and all or false
	Sets.allAt = GetTime()
	return Sets.all or nil
end

-- The pieces of a set: { source, visual, itemID } per primary appearance. The game names the
-- field appearanceID, but it holds a source ID; the look comes from that source.
function Sets.Pieces(setID)
	local p = Sets.pieces[setID]
	if p then return p end
	local ok, list = pcall(C_TransmogSets.GetSetPrimaryAppearances, setID)
	-- nothing cached for an empty answer: the set's data may still be loading
	if not ok or type(list) ~= "table" or not list[1] then return nil end
	p = {}
	for _, a in ipairs(list) do
		local source = a.appearanceID
		local okI, info = pcall(TC.GetSourceInfo, source)
		local ok2 = okI and type(info) == "table"
		p[#p + 1] = { source = source, visual = ok2 and info.visualID or nil, itemID = ok2 and info.itemID or nil }
	end
	Sets.pieces[setID] = p
	return p
end

-- Is the set for this character's class? classMask 0: any class. Item sets (fallback): when
-- one of its items fits the class.
function Sets.ForMyClass(set)
	if set.fits ~= nil then return set.fits end
	local mask = set.classMask or 0
	if mask == 0 then return true end
	local classID = select(3, UnitClass("player"))
	if not classID or not bit then return true end
	return bit.band(mask, bit.lshift(1, classID - 1)) ~= 0
end

-- The cheapest item per look in the last appearance scan, hidden looks left out.
function Sets.Offers()
	local offers = Sets.offers
	wipe(offers)
	local mogItems = mode == "mog" and items or store.mog.items
	for _, e in pairs(mogItems or {}) do
		if e.visual and not e.pending and not db.hidden[HideKey(e)] then
			local o = offers[e.visual]
			if not o or viewScratch.Better(e, o) then offers[e.visual] = e end
		end
	end
	return offers
end

-- A piece is collected when its look is known through any item (as the game's set list counts).
-- A slot of a name set can hold several items (piece.alts): collected when any of them is.
function Sets.PieceKnown(piece)
	if SourceKnown(piece.source) then return true end
	if piece.visual and VisualKnown({ source = piece.source, visual = piece.visual }) then return true end
	for _, a in ipairs(piece.alts or Sets.none) do
		if Sets.PieceKnown(a) then return true end
	end
	return false
end

-- Bought and not learned yet (Hide what I bought keeps the same marks).
function Sets.PieceBought(piece)
	if db.bought[piece.source] or (piece.visual and db.bought["v" .. piece.visual]) then return true end
	for _, a in ipairs(piece.alts or Sets.none) do
		if Sets.PieceBought(a) then return true end
	end
	return false
end

-- The cheapest offer for a piece (of any of its items in a name set).
function Sets.PieceOffer(piece)
	local best = piece.visual and Sets.offers[piece.visual] or nil
	for _, a in ipairs(piece.alts or Sets.none) do
		local o = a.visual and Sets.offers[a.visual]
		if o and (not best or viewScratch.Better(o, best)) then best = o end
	end
	return best
end

---------------------------------------------------------------------------
-- Item sets and name sets from the collection (#26). Forever's C_TransmogSets lists next to no
-- sets (one cosmetic set, Dec 2026), so the sets are built in game: every armour appearance of
-- the collection plus the scanned items, each item's set ID (16th return of GetItemInfo) groups
-- the game's item sets; gear without a set ID groups by name stem ("Hero's Helm", "Hero's Boots").
-- Item names load in the background in small chunks and are kept across sessions (db.setItems).

Sets.MIN_API = 10 -- game sets (GetAllSets) count only from this many with pieces
Sets.MIN_SLOTS = 3 -- armour slots (cloak not counted) a name set needs
Sets.CATS = { 1, 2, 3, 4, 7, 8, 9, 10, 11 } -- Enum.TransmogCollectionType head .. feet, no shirt or tabard
Sets.SLOT = { INVTYPE_HEAD = "head", INVTYPE_SHOULDER = "shoulder", INVTYPE_CLOAK = "back", INVTYPE_CHEST = "chest",
	INVTYPE_ROBE = "chest", INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands", INVTYPE_WAIST = "waist",
	INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet" }
Sets.ORDER = { head = 1, shoulder = 2, back = 3, chest = 4, wrist = 5, hands = 6, waist = 7, legs = 8, feet = 9 }
Sets.TYPE = { "cloth", "leather", "mail", "plate" } -- armour subclass 1-4
Sets.WORDS = {
	head = "helm,helmet,greathelm,cap,hood,cowl,coif,crown,circlet,diadem,tiara,mask,facemask,faceguard,visor,headband,headpiece,headdress,headguard,hat,eyepatch,skullcap,bandana,barbute,coronet,cover,headwrap,headgear,turban,halo,wreath",
	shoulder = "shoulders,shoulderpads,shoulder pads,shoulderguards,spaulders,pauldrons,mantle,amice,epaulets,monnion,pads",
	back = "cloak,cape,drape,drapes,cover,shroud,mantle",
	chest = "chestpiece,chestguard,chestplate,breastplate,tunic,vest,robe,robes,jerkin,hauberk,cuirass,harness,raiment,vestments,garb,jacket,doublet,coat,armor,chain mail,chainmail,mail,brigandine,wraps,wrap,surcoat,chain,blouse,gown,dress,rags",
	wrist = "bracers,bracelets,bindings,wristguards,wristbands,wristwraps,cuffs,vambraces,armguards,armsplints,bands",
	hands = "gloves,gauntlets,handguards,handwraps,grips,mitts,fists,hands,gauntlet,handgrips,wraps",
	waist = "belt,girdle,cord,sash,waistband,waistguard,cinch,band,strap",
	legs = "pants,leggings,legguards,legplates,greaves,breeches,britches,trousers,kilt,skirt,leg plates,legwraps,woolies,woollies,sarong,loincloth,pantaloons",
	feet = "boots,sabatons,treads,sandals,shoes,slippers,footpads,footguards,footwraps,walkers,stompers,warboots,ankleguards,anklewraps,moccasins,hooves,wraps",
}
Sets.MATERIAL = { cloth = true, silk = true, leather = true, mail = true, chain = true, scale = true, plate = true }
Sets.GENERIC = { heavy = true, light = true, fine = true, sturdy = true, rough = true, simple = true, thick = true,
	worn = true, old = true, of = true, the = true }
-- random suffixes ("of the Bear"): cut before the stem is read
Sets.SUFFIX = { "bear", "boar", "eagle", "falcon", "gorilla", "monkey", "owl", "tiger", "whale", "wolf", "sorcerer",
	"soldier", "elder", "invoker", "physician", "knight", "champion", "beast", "wild", "vision", "moon", "sun" }
Sets.SUFFIX_OF = { "agility", "intellect", "spirit", "stamina", "strength", "power", "healing", "defense", "blocking",
	"concentration", "eluding", "marksmanship", "regeneration", "sorcery", "striking", "shadow resistance",
	"fire resistance", "frost resistance", "nature resistance", "arcane resistance", "shadow wrath", "fiery wrath",
	"frozen wrath", "nature's wrath", "arcane wrath", "holy wrath" }

-- The slot words of a slot, longest first, read once.
function Sets.Words(slot)
	local w = Sets.words[slot]
	if w then return w end
	w = {}
	for word in Sets.WORDS[slot]:gmatch("[^,]+") do w[#w + 1] = word end
	tsort(w, function(a, b) return #a > #b end)
	Sets.words[slot] = w
	return w
end

-- The name stem of an item: lower-case key and the stem as written; nil when the name has no slot
-- word, or the stem is too short or only generic words ("Heavy", "Fine").
function Sets.Stem(name, slot)
	-- the slot words are English: no name sets on other clients (item sets go by their ID)
	if not ns.english then return nil end
	local low = name:lower()
	local cut = #low
	for _, s in ipairs(Sets.SUFFIX) do
		local suf = " of the " .. s
		if low:sub(-#suf) == suf then cut = #low - #suf break end
	end
	if cut == #low then
		for _, s in ipairs(Sets.SUFFIX_OF) do
			local suf = " of " .. s
			if low:sub(-#suf) == suf then cut = #low - #suf break end
		end
	end
	low, name = low:sub(1, cut), name:sub(1, cut)
	local a, b
	for _, w in ipairs(Sets.Words(slot)) do
		if #low > #w + 1 and low:sub(-#w - 1) == " " .. w then
			a, b = 1, #low - #w - 1
			local last = low:sub(a, b):match("(%S+)%s*$")
			if last and Sets.MATERIAL[last] then b = b - #last - 1 end
			break
		elseif low:sub(1, #w + 4) == w .. " of " then
			a, b = #w + 2, #low -- "Belt of Might": "of Might"
			break
		end
	end
	if not a or b < a then return nil end
	local key = low:sub(a, b):match("^%s*(.-)%s*$")
	if #key:gsub("%A", "") < 3 then return nil end
	local real = false
	for word in key:gmatch("%S+") do
		if not Sets.GENERIC[word] and not Sets.MATERIAL[word] then real = true break end
	end
	if not real then return nil end
	return key, name:sub(a, b):match("^%s*(.-)%s*$")
end

-- An armour item for the sets: slot and armour type from the item itself (no loading needed).
-- true when it is new. cached: from db.setLooks (Sets.Restore), a missing name is not asked for again.
function Sets.AddItem(itemID, source, visual, cached)
	if not itemID or Sets.coll[itemID] then return false end
	local _, _, _, equip, _, classID, subID = GetItemInfoInstant(itemID)
	local slot = Sets.SLOT[equip or ""]
	if classID ~= 4 or not slot then
		Sets.coll[itemID] = false
		return false
	end
	local sub = slot == "back" and "back" or (subID and subID >= 1 and subID <= 4 and subID) or nil
	if not sub then
		Sets.coll[itemID] = false
		return false
	end
	Sets.coll[itemID] = { itemID = itemID, source = source, visual = visual, slot = slot, sub = sub, inv = equip }
	-- kept for Sets.Direct: the game names no look for the plain ID of many random suffix items
	if source and not cached then db.setLooks[itemID] = source .. ":" .. (visual or 0) end
	local ld = Sets.load
	ld.total = ld.total + 1
	if cached then
		-- no name in the whole read: taken when the client has it by now, never requested
		if not Sets.info[itemID] and C_Item.IsItemDataCachedByID and C_Item.IsItemDataCachedByID(itemID) then
			Sets.ReadItem(itemID)
		end
	elseif not Sets.info[itemID] then
		ld.queue[#ld.queue + 1] = itemID
	end
	Sets.groupDirty = true
	return true
end

-- The items of one appearance of the collection.
function Sets.AddVisual(visual)
	local found = false
	if TC.GetAllAppearanceSources then
		local ok, list = pcall(TC.GetAllAppearanceSources, visual)
		if ok and type(list) == "table" then
			for _, source in ipairs(list) do
				local okI, info = pcall(TC.GetSourceInfo, source)
				if okI and type(info) == "table" and info.itemID then
					found = true
					Sets.AddItem(info.itemID, source, visual)
				end
			end
		end
	end
	if not found and TC.GetAppearanceSources then
		local ok, list = pcall(TC.GetAppearanceSources, visual)
		if ok and type(list) == "table" then
			for _, s in ipairs(list) do
				if s.itemID and s.sourceID then Sets.AddItem(s.itemID, s.sourceID, visual) end
			end
		end
	end
end

-- Name and set ID of an item, kept in db.setItems ("setID\tname", 0: no item set). false: not loaded yet.
function Sets.ReadItem(itemID)
	local name, _, _, _, _, _, _, _, _, _, _, _, _, _, _, setID = GetItemInfo(itemID)
	if not name then
		if C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
		return false
	end
	local sid = (type(setID) == "number" and setID > 0) and setID or 0
	Sets.names[itemID] = sid .. "\t" .. name
	Sets.info[itemID] = { sid, name }
	Sets.groupDirty = true
	return true
end

-- Item names are in the client's language: English clients keep theirs in db.setItems (mark of a
-- whole read: db.setsReadAt), other languages in a table of their own, so neither overwrites the other.
function Sets.UseCache()
	if ns.english then
		Sets.names, Sets.readKey = db.setItems, "setsReadAt"
		return
	end
	local locale = GetLocale()
	db.setItemsOther = type(db.setItemsOther) == "table" and db.setItemsOther or {}
	db.setItemsOther[locale] = db.setItemsOther[locale] or {}
	Sets.names, Sets.readKey = db.setItemsOther[locale], "setsReadAt_" .. locale
end

-- The item names and set IDs of earlier sessions (Sets.names), read once per session.
function Sets.ReadCache()
	if Sets.cacheRead then return end
	Sets.cacheRead = true
	for id, v in pairs(Sets.names) do
		local sid, name = v:match("^(%d+)\t(.*)$")
		if sid then Sets.info[id] = { tonumber(sid), name } end
	end
end

-- The game's version and build: the caches hold for one build (db.setsBuild).
function Sets.Build()
	local version, build = GetBuildInfo()
	return tostring(version) .. "." .. tostring(build)
end

-- A chunk of the set list from the caches (db.setItems, db.setLooks), ld.visuals holding the item IDs.
function Sets.Restore(first, last)
	local ids = Sets.load.visuals
	for i = first, last do
		local source, visual = (db.setLooks[ids[i]] or ""):match("^(%d+):(%d+)$")
		source, visual = tonumber(source), tonumber(visual)
		if visual == 0 then visual = nil end
		if source then Sets.AddItem(ids[i], source, visual, true) end
	end
end

-- Builds the set list once per session: from the caches after a whole read on this game build
-- (db.setsReadAt; what is collected is always asked live), else by reading the collection.
-- A client without the collection calls gets sets from the scanned items only (Sets.partial).
function Sets.Load()
	local ld = Sets.load
	if ld.state == "none" and GetTime() - (ld.at or 0) > 30 then ld.state = nil end
	if ld.state then return end
	Sets.ReadCache()
	wipe(ld.visuals)
	if db[Sets.readKey] and next(db.setLooks) then
		for id in pairs(db.setLooks) do ld.visuals[#ld.visuals + 1] = id end
		Sets.partial, ld.cached = false, true
		ld.state, ld.at, ld.vi = "walk", GetTime(), 0
		Sets.Kick()
		return
	end
	ld.cached = false
	if TC.GetCategoryAppearances then
		for _, cat in ipairs(Sets.CATS) do
			local ok, list = pcall(TC.GetCategoryAppearances, cat)
			if ok and type(list) == "table" then
				for _, a in ipairs(list) do
					if a.visualID then ld.visuals[#ld.visuals + 1] = a.visualID end
				end
			end
		end
	end
	Sets.partial = not ld.visuals[1]
	ld.state, ld.at, ld.vi = Sets.partial and "none" or "walk", GetTime(), 0
	Sets.Kick()
end

-- One step in the background: a chunk of appearances, then a chunk of items to load.
-- Items the game has not sent are asked again in up to three more rounds.
function Sets.Step()
	local ld = Sets.load
	ld.ticking = false
	-- a learned look waits for the list (no whole read yet for Sets.Direct): bigger chunks and shorter
	-- retry waits, a few seconds in all
	local hurry = next(Sets.fresh) ~= nil and not (db and db[Sets.readKey])
	if ld.state == "walk" then
		local stop = min(ld.vi + (ld.cached and 1000 or hurry and 400 or 50), #ld.visuals)
		if ld.cached then
			Sets.Restore(ld.vi + 1, stop)
		else
			for i = ld.vi + 1, stop do Sets.AddVisual(ld.visuals[i]) end
		end
		ld.vi = stop
		if stop >= #ld.visuals then ld.state = "items" end
	elseif ld.qi < #ld.queue then
		local stop = min(ld.qi + (hurry and 150 or 25), #ld.queue)
		for i = ld.qi + 1, stop do
			local id = ld.queue[i]
			if not Sets.info[id] and not Sets.ReadItem(id) then ld.retry[#ld.retry + 1] = id end
		end
		ld.qi = stop
	elseif ld.retry[1] and ld.round < 3 then
		ld.queue, ld.retry, ld.qi, ld.round = ld.retry, ld.queue, 0, ld.round + 1
		wipe(ld.retry)
		ld.ticking = true
		C_Timer.After(hurry and 1 or 3, Sets.Step)
		return
	end
	local busy = Sets.Loading()
	if not busy then
		ld.failed = #ld.retry
		if ld.state ~= "none" then
			if ld.state ~= "done" then
				Sets.Trace(ld.cached and "list from the cache done" or "whole read done")
				-- the cache holds a whole read now: a learned look can be judged from it (Sets.Direct),
				-- and later sessions build the list from it (Sets.Load)
				if not ld.cached then db[Sets.readKey] = time() end
			end
			ld.state = "done"
		end
		-- the set list is complete now: sets already complete are marked, a learned piece toasts
		if Sets.Settle() then Sets.Learned() end
	end
	-- the view follows every 2 s while reading, and once at the end
	if not busy or GetTime() - (ld.shownAt or 0) > 2 then
		ld.shownAt = GetTime()
		if Sets.on and mode == "mog" and ui and ui:IsShown() and not buy.state then
			dirty = true
			Redraw()
		end
	end
	if busy then Sets.Kick() end
end

-- Schedules the next step while there is something to read (never an idle timer).
function Sets.Kick()
	local ld = Sets.load
	if ld.ticking or not Sets.Loading() then return end
	ld.ticking = true
	C_Timer.After(0.1, Sets.Step)
end

-- Still reading the collection or loading item names?
function Sets.Loading()
	local ld = Sets.load
	return ld.state == "walk" or ld.qi < #ld.queue or (ld.retry[1] ~= nil and ld.round < 3)
end

-- How far the reading is, 0-99: the walk through the looks is the first half, the item names the second.
function Sets.Progress()
	local ld = Sets.load
	if ld.state == "walk" then return floor(ld.vi / max(1, #ld.visuals) * 50) end
	return min(99, 50 + floor(ld.qi / max(1, #ld.queue) * 50))
end

-- Grouping and judging the whole list asks the game about thousands of looks (Dec 30, SpikeSpotter:
-- 148 and 214 ms in one frame, two seconds after the first look learned in a session). In the
-- background it runs as a coroutine (Sets.job), a few ms per frame: Sets.Breathe hands the frame back.
Sets.BUDGET = 4 -- ms per frame
function Sets.Breathe()
	if Sets.stopAt and debugprofilestop() > Sets.stopAt then coroutine.yield() end
end

-- Goes on with the background run until stopAt (nil: to its end). true: nothing is left of it.
function Sets.Run(stopAt)
	local job = Sets.job
	if not job then return true end
	Sets.stopAt = stopAt
	local ok, err = coroutine.resume(job)
	Sets.stopAt = nil
	if ok and coroutine.status(job) ~= "dead" then return false end
	Sets.job = nil
	if not ok then error(err, 0) end
	return true
end

-- Item sets (by set ID) and name sets (by stem and armour type; a cloak of the same stem joins
-- every armour type) from all items read so far.
function Sets.Group()
	Sets.groupDirty = false
	local bySet, byStem, cloaks = {}, {}, {}
	Sets.withSet = 0
	-- the item IDs first: items may join while a background run waits for the next frame
	local ids = {}
	for id in pairs(Sets.coll) do ids[#ids + 1] = id end
	for _, id in ipairs(ids) do
		Sets.Breathe()
		local it = Sets.coll[id]
		local info = it and Sets.info[id]
		if info then
			local piece = { itemID = id, source = it.source, visual = it.visual, slot = it.slot, inv = it.inv, sub = it.sub }
			if info[1] > 0 then
				Sets.withSet = Sets.withSet + 1
				local g = bySet[info[1]] or {}
				bySet[info[1]] = g
				g[#g + 1] = piece
			else
				local key, stem = Sets.Stem(info[2], it.slot)
				if key and it.slot == "back" then
					local list = cloaks[key] or {}
					cloaks[key] = list
					list[#list + 1] = piece
				elseif key then
					local gk = key .. "|" .. it.sub
					local g = byStem[gk] or { key = key, stem = stem, sub = it.sub, slots = {}, n = 0 }
					byStem[gk] = g
					local list = g.slots[it.slot]
					if not list then
						list = {}
						g.slots[it.slot], g.n = list, g.n + 1
					end
					list[#list + 1] = piece
				end
			end
		end
	end
	local itemSets, nameSets = {}, {}
	for sid, g in pairs(bySet) do
		Sets.Breathe()
		local pieces = Sets.Slot(g, true)
		if pieces[2] then
			local id = "i" .. sid
			local set = Sets.made[id] or { setID = id, classMask = 0, game = true, label = L["game set"] }
			Sets.made[id] = set
			local okN, n = pcall(C_Item.GetItemSetInfo, sid)
			set.name = okN and type(n) == "string" and n ~= "" and n or Sets.CommonStem(g) or L["Item set %d"]:format(sid)
			set.fits = Sets.Fits(pieces)
			Sets.pieces[id] = pieces
			itemSets[#itemSets + 1] = set
		end
	end
	for gk, g in pairs(byStem) do
		Sets.Breathe()
		if g.n >= Sets.MIN_SLOTS then
			local all = {}
			for _, list in pairs(g.slots) do
				for _, p in ipairs(list) do all[#all + 1] = p end
			end
			for _, p in ipairs(cloaks[g.key] or Sets.none) do all[#all + 1] = p end
			local id = "n" .. gk
			local set = Sets.made[id] or { setID = id, classMask = 0 }
			Sets.made[id] = set
			set.name = g.stem .. " (" .. L[Sets.TYPE[g.sub]] .. ")"
			local pieces = Sets.Slot(all, false)
			set.fits = Sets.Fits(pieces)
			Sets.pieces[id] = pieces
			nameSets[#nameSets + 1] = set
		end
	end
	Sets.itemSets, Sets.nameSets = itemSets, nameSets
	-- which sets hold which look, for the set complete toast; complete sets are only judged on the
	-- whole list (a set still loading can look complete)
	Sets.MapBuild()
	if Sets.load.state == "done" and not Sets.Loading() then Sets.Sweep() else Sets.needSweep = true end
end

-- The pieces of a set in slot order. Item set: one piece per look. Name set: one piece per slot,
-- the other items of that slot as its alts (collected when any is, the cheapest offered).
function Sets.Slot(list, perLook)
	tsort(list, function(a, b)
		local x, y = Sets.ORDER[a.slot] or 99, Sets.ORDER[b.slot] or 99
		if x ~= y then return x < y end
		return a.itemID < b.itemID
	end)
	local pieces, last, seen = {}, nil, {}
	for _, p in ipairs(list) do
		p.alts = nil
		if perLook then
			if not (p.visual and seen[p.visual]) then
				if p.visual then seen[p.visual] = true end
				pieces[#pieces + 1] = p
			end
		elseif last and last.slot == p.slot then
			if not (p.visual and seen[p.visual]) then
				last.alts = last.alts or {}
				last.alts[#last.alts + 1] = p
			end
		else
			pieces[#pieces + 1] = p
			last = p
		end
		if p.visual then seen[p.visual] = true end
	end
	return pieces
end

-- A set fits the class when one of its armour pieces does (cloaks fit everyone).
function Sets.Fits(pieces)
	local cloakOnly = true
	for _, p in ipairs(pieces) do
		if p.slot ~= "back" then
			cloakOnly = false
			if ClassFits({ source = p.source, class = 4, sub = p.sub, inv = p.inv }) then return true end
		end
	end
	return cloakOnly
end

-- The name of an item set the game cannot name: the stem most of its pieces share.
function Sets.CommonStem(g)
	local count, best, bestN = {}, nil, 0
	for _, p in ipairs(g) do
		local info = Sets.info[p.itemID]
		local key, stem
		if info then key, stem = Sets.Stem(info[2], p.slot) end
		if key then
			count[key] = (count[key] or 0) + 1
			if count[key] > bestN then best, bestN = stem, count[key] end
		end
	end
	return best
end

-- One set: pieces in all, collected, and one row per piece not collected (its offer, or bought).
-- missing: not collected and not bought; onAH and cost: those of them on the auction house.
-- Call Sets.Offers() first; the summary table is reused per set ID.
function Sets.Summary(set)
	local pieces = Sets.Pieces(set.setID)
	if not pieces or not pieces[1] then return nil end
	local s = Sets.summaries[set.setID]
	if not s then
		s = { kind = "set", set = set, rows = {} }
		Sets.summaries[set.setID] = s
	end
	for _, m in ipairs(s.rows) do m.offer, m.piece = nil, nil end
	local n = 0
	s.total, s.have, s.missing, s.bought, s.onAH, s.cost = #pieces, 0, 0, 0, 0, 0
	for _, piece in ipairs(pieces) do
		if Sets.PieceKnown(piece) then
			s.have = s.have + 1
		else
			n = n + 1
			local m = s.rows[n] or { kind = "piece", s = s }
			s.rows[n] = m
			m.piece, m.bought = piece, Sets.PieceBought(piece)
			local offer = not m.bought and Sets.PieceOffer(piece) or nil
			m.offer = offer
			if m.bought then
				s.bought = s.bought + 1
			else
				s.missing = s.missing + 1
				if offer then s.onAH, s.cost = s.onAH + 1, s.cost + offer.price end
			end
		end
	end
	for i = #s.rows, n + 1, -1 do s.rows[i] = nil end
	return s
end

-- A set of the game: from C_TransmogSets (number ID) or one of its item sets.
function Sets.IsGame(set)
	return type(set.setID) == "number" or set.game == true
end

-- The column the Sets view is sorted by (a header key) and whether it runs downwards.
-- db.setSort keeps "near" and "cost" from before for Missing and To complete.
Sets.SORT_KEY = { near = "count", cost = "price", name = "name", slot = "slot", type = "type" }
Sets.SORT_SAVE = { count = "near", price = "cost", name = "name", slot = "slot", type = "type" }
function Sets.SortKey()
	return Sets.SORT_KEY[db.setSort] or "count", db.setDesc and true or false
end

-- The value of a set in a column: numbers (copper, pieces) and the name in lower case.
-- To complete: a set with nothing on sale has no cost and goes last either way (math.huge).
function Sets.SortValue(x, key)
	if key == "price" then return x.cost > 0 and x.cost or math.huge end
	if key == "name" then return (x.set.name or ""):lower() end
	if key == "slot" then return x.total > 0 and x.have / x.total or 0 end
	if key == "type" then return x.onAH end
	return x.missing
end

-- The sorted column decides for every row, ascending or descending; ties: game sets (item
-- sets) before name sets, fewest missing, cheapest, name.
function Sets.Better(a, b)
	local key, desc = Sets.SortKey()
	local va, vb = Sets.SortValue(a, key), Sets.SortValue(b, key)
	if va ~= vb then
		if key == "price" and (va == math.huge or vb == math.huge) then return vb == math.huge end
		if desc then return va > vb end
		return va < vb
	end
	local ga, gb = Sets.IsGame(a.set), Sets.IsGame(b.set)
	if ga ~= gb then return ga end
	if a.missing ~= b.missing then return a.missing < b.missing end
	if a.cost ~= b.cost then return a.cost < b.cost end
	local x, y = a.set.name or "", b.set.name or ""
	if x ~= y then return x < y end
	return tostring(a.set.setID) < tostring(b.set.setID)
end

-- The view of the sets: one row per set, its pieces under it when opened.
-- Sets.stats: what the last build saw and why sets were left out (/ts sets prints it).
function Sets.Filter(sets, stats)
	local search = (db.search or ""):lower()
	local maxPrice = (db.maxGold or 0) * 10000
	local shown = Sets.shown
	wipe(shown)
	for _, set in ipairs(sets) do
		if not (db.setsAllClasses or Sets.ForMyClass(set)) then
			stats.class = stats.class + 1
		elseif search ~= "" and not ((set.name or "") .. " " .. (set.label or "")):lower():find(search, 1, true) then
			stats.filter = stats.filter + 1
		else
			local sum = Sets.Summary(set)
			if sum then stats.withPieces = stats.withPieces + 1 end
			if not sum then
				stats.noPieces = stats.noPieces + 1
			elseif sum.missing == 0 then
				stats.complete = stats.complete + 1
			elseif sum.onAH == 0 and not db.setsNoAH then
				stats.noAH = stats.noAH + 1
			elseif maxPrice > 0 and sum.cost > maxPrice then
				stats.filter = stats.filter + 1
			else
				shown[#shown + 1] = sum
			end
		end
	end
end

function Sets.BuildView()
	local stats = Sets.stats or {}
	Sets.stats = stats
	stats.class, stats.filter, stats.noPieces, stats.complete, stats.noAH, stats.withPieces = 0, 0, 0, 0, 0, 0
	Sets.Offers()
	Sets.Load()
	-- the scanned items join the collection's (and are all there is without collection data).
	-- Their names are read right away, not behind the walk through the collection: the game has
	-- them from the scan, so the sets of the last appearance scan show at once (once per item).
	local mogItems = mode == "mog" and items or store.mog.items
	local tried = Sets.tried
	for _, e in pairs(mogItems or {}) do
		if e.visual and e.source then
			Sets.AddItem(e.id, e.source, e.visual)
			if Sets.coll[e.id] and not Sets.info[e.id] and not tried[e.id] then
				tried[e.id] = true
				Sets.ReadItem(e.id)
			end
		end
	end
	Sets.Kick()
	Sets.Run() -- the view needs the list now: a background run is finished first
	if Sets.groupDirty then Sets.Group() end
	local list = Sets.combined
	wipe(list)
	local all = Sets.List()
	stats.api, stats.apiPieces = Sets.apiCount, 0
	for _, set in ipairs(all or Sets.none) do
		if Sets.Pieces(set.setID) then stats.apiPieces = stats.apiPieces + 1 end
	end
	stats.apiUsed = stats.apiPieces >= Sets.MIN_API
	if stats.apiUsed then
		for _, set in ipairs(all or Sets.none) do list[#list + 1] = set end
	end
	for _, set in ipairs(Sets.itemSets) do list[#list + 1] = set end
	for _, set in ipairs(Sets.nameSets) do list[#list + 1] = set end
	Sets.Filter(list, stats)
	Sets.Rows()
end

-- /ts sets: one line on where the sets come from and why sets were left out.
function Sets.Debug()
	if Sets.on and mode == "mog" then wipe(view) Sets.BuildView() else
		local keep = {}
		for i, x in ipairs(view) do keep[i] = x end
		Sets.BuildView()
		wipe(view)
		for i, x in ipairs(keep) do view[i] = x end
	end
	local st, ld = Sets.stats, Sets.load
	local mogItems = mode == "mog" and items or store.mog.items or {}
	local n, read = 0, 0
	for _ in pairs(mogItems) do n = n + 1 end
	for id, it in pairs(Sets.coll) do
		if it and Sets.info[id] then read = read + 1 end
	end
	local coll = ld.state == "none" and "no collection data (scan only)" or Sets.Loading() and "reading"
		or ld.cached and ("from the cache, %d items"):format(#ld.visuals) or ("%d looks"):format(#ld.visuals)
	Print(("sets: GetAllSets %s (%d with pieces, %s) · collection: %s · armour items %d, names read %d, with a set ID %d, no data %d · item sets %d · name sets %d · shown %d · left out: other class %d, nothing missing %d, nothing on sale %d, search/max gold %d · scan %d items"):format(
		st.api and tostring(st.api) or "n/a", st.apiPieces, st.apiUsed and "used" or "not used", coll, ld.total, read,
		Sets.withSet, ld.failed, #Sets.itemSets, #Sets.nameSets, Sets.count,
		st.class, st.complete, st.noAH, st.filter, n))
end

-- The rows of the Sets view: the sets shown, sorted, each with its pieces when opened.
function Sets.Rows()
	local shown = Sets.shown
	tsort(shown, Sets.Better)
	Sets.count = #shown
	for _, sum in ipairs(shown) do
		view[#view + 1] = sum
		if Sets.open[sum.set.setID] then
			for _, m in ipairs(sum.rows) do view[#view + 1] = m end
		end
	end
end

-- The set an offer belongs to in the view (one look can be in several sets: the set last worked
-- on first), and the first piece to buy (of that set, else of the first set shown); opens that set.
function Sets.SetOf(e)
	local cur = Sets.current
	if cur then
		for _, m in ipairs(cur.rows) do
			if m.offer == e then return cur end
		end
	end
	for _, x in ipairs(view) do
		if x.kind == "set" then
			for _, m in ipairs(x.rows) do
				if m.offer == e then return x end
			end
		end
	end
end

function Sets.FirstOffer(sum)
	for _, x in ipairs(sum and { sum } or view) do
		if x.kind == "set" then
			for _, m in ipairs(x.rows) do
				if m.offer then
					Sets.open[x.set.setID] = true
					Sets.current = x
					return m.offer
				end
			end
		end
	end
end

local function BuildView()
	wipe(view)
	if Sets.on and mode == "mog" then
		Sets.BuildView()
		dirty = false
		return
	end
	local queue = (not scan.active and not asyncVerify.active) and asyncVerify.list or nil
	if queue then wipe(queue) end
	local build = mode == "pet" and Pet.BuildView or mode == "recipe" and BuildRecipeView or nil
	if build then
		build(queue)
		SortView()
		dirty = false
		if queue and queue[1] then asyncVerify.Start() end
		return
	end
	local level = UnitLevel("player") or 0
	local search = (db.search or ""):lower()
	local searchDeep = #search >= 2
	local maxPrice = (db.maxGold or 0) * 10000
	local maxNet = type(db.maxNet) == "number" and db.maxNet or nil
	local wantTip = queue and not db.tipFallback
	local failed = asyncVerify.failed
	local best, sameLook = viewScratch.best, viewScratch.same
	wipe(best)
	wipe(sameLook)
	for _, e in pairs(items) do
		local slot = not e.pending and SLOT_OF[e.inv]
		if slot and (db.slot == "all" or slot == db.slot)
			and (maxPrice <= 0 or e.price <= maxPrice)
			and (not maxNet or NetCost(e) <= maxNet)
			and not (db.aboveLevel and (e.req or 0) > level) then
			local hk = HideKey(e)
			if not db.hidden[hk]
				and not Bought(e)
				and (not db.classOnly or ClassFits(e)) then
				if wantTip and e.tip == nil and (failed[e.id] or 0) < 3 then
					queue[#queue + 1] = e
				end
				-- unique: the look is missing; completionist: this item's own source
				if (db.unique and LookMissing(e) or not db.unique and SourceMissing(e))
					and (search == "" or (e.nameLower or (e.name or ""):lower()):find(search, 1, true)
						or (searchDeep and LookText(e):find(search, 1, true)))
					and ColorFits(e) then
					if db.unique then
						sameLook[hk] = (sameLook[hk] or 0) + 1
						-- with a net cost limit the item that costs least after vending it, else the cheapest
						if not best[hk] or viewScratch.Better(e, best[hk], maxNet) then best[hk] = e end
					else
						e.alts = nil
						view[#view + 1] = e
					end
				end
			end
		end
	end
	for k, e in pairs(best) do
		e.alts = sameLook[k] - 1
		view[#view + 1] = e
	end
	wipe(best)
	wipe(sameLook)
	SortView()
	dirty = false
	if queue and queue[1] then asyncVerify.Start() end
end

local function Changed()
	if buy.state and buy.state ~= "buying" then
		wipe(buy)
		SyncTicker()
	end
	dirty = true
	offset = 0
	if Redraw then Redraw() end
	if settingsWin then settingsWin:Refresh() end
end

---------------------------------------------------------------------------
-- Scan: one browse search for weapons and armor, grouped by item
---------------------------------------------------------------------------

local BrowseQuery
do
	local BROWSE_FILTERS = {}
	for _, name in ipairs({ "PoorQuality", "CommonQuality", "UncommonQuality", "RareQuality", "EpicQuality", "LegendaryQuality" }) do
		local v = Enum and Enum.AuctionHouseFilter and Enum.AuctionHouseFilter[name]
		if v ~= nil then BROWSE_FILTERS[#BROWSE_FILTERS + 1] = v end
	end
	local MOG_CLASSES = { { classID = 2 }, { classID = 4 } }

	BrowseQuery = function()
		local classes = MOG_CLASSES
		if scan.mode == "recipe" then
			classes = {}
			for sub in pairs(scan.subs) do classes[#classes + 1] = { classID = RECIPE_CLASS, subClassID = sub } end
		elseif scan.mode == "pet" then
			classes = {}
			for sub in pairs(Pet.SUBS) do classes[#classes + 1] = { classID = Pet.MISC_CLASS, subClassID = sub } end
			for sub in pairs(Pet.TOY_SUBS) do classes[#classes + 1] = { classID = Pet.MISC_CLASS, subClassID = sub } end
		end
		return { searchString = "", minLevel = 0, maxLevel = 0, filters = BROWSE_FILTERS,
			itemClassFilters = classes, sorts = SORTS }
	end
end

local function KeyString(key)
	return (key.itemID or 0) .. ":" .. (key.itemLevel or 0) .. ":" .. (key.itemSuffix or 0) .. ":" .. (key.battlePetSpeciesID or 0)
end

-- The appearance source and visual ID of an auction key: from the item, else from
-- the auction house's own item data (random suffixes).
-- suffixLink: "item:ID::::::suffix" for random suffix items ("of the Bear"), whose base
-- item ID can have no appearance of its own.
-- link: the item link of VendorFloor's full scan (exact suffix), asked first when given.
local function SourceOf(key, info, suffixLink, link)
	local visual, source
	if link then
		visual, source = TC.GetItemInfo(link)
		if source then return source, visual end
	end
	visual, source = TC.GetItemInfo(key.itemID)
	if source then return source, visual end
	if suffixLink then
		visual, source = TC.GetItemInfo(suffixLink)
		if source then return source, visual end
	end
	local aLink = info and info.appearanceLink
	local id = aLink and tonumber(aLink:match("transmogappearance:(%d+)"))
	if id and id > 0 then
		local ok, sInfo = pcall(TC.GetSourceInfo, id)
		if ok and type(sInfo) == "table" and sInfo.itemID == key.itemID then return id, sInfo.visualID end
	end
	return nil, nil
end

-- One recipe or collectible of the browse results: one row per item ID, caged battle pets
-- (all the same cage item) one row per species. Returns false while its item data is still loading.
local function RecordPerItem(result)
	local key, price = result.itemKey, result.minPrice
	local _, _, subName, _, icon, classID, subID = GetItemInfoInstant(key.itemID)
	local petKind
	local species = scan.mode == "pet" and (key.battlePetSpeciesID or 0) > 0 and key.battlePetSpeciesID or nil
	if species then
		petKind = "pet"
	elseif scan.mode == "pet" then
		petKind = Pet.KindOf(key.itemID, classID, subID)
		if petKind == false then return false end -- tooltip still loading
		if not petKind then return true end
	elseif classID ~= RECIPE_CLASS or not scan.subs[subID] then
		return true
	end
	-- a result of VendorFloor's scan carries its link: no auction house item data needed
	local info = AH.GetItemKeyInfo and AH.GetItemKeyInfo(key) or (result.link and ns.VF.NO_INFO)
	if not info then return false end
	local name, link, q, _, req, _, _, _, _, tex, sell = GetItemInfo(key.itemID)
	if not name or not link then return false end
	local n = result.totalQuantity or 1
	scan.listed = scan.listed + n
	local id = species and ("s" .. species) or ((petKind and "p" or "r") .. key.itemID)
	local e = scan.items[id]
	if not e then
		local itemName = info.itemName
		if not itemName and species and C_PetJournal and C_PetJournal.GetPetInfoBySpeciesID then
			itemName = C_PetJournal.GetPetInfoBySpeciesID(species)
		end
		itemName = itemName or name
		e = { kind = petKind and "pet" or "recipe", petKind = petKind, species = species, source = id, id = key.itemID, key = key, link = link,
			name = itemName, nameLower = itemName and itemName:lower() or "",
			icon = info.iconFileID or tex or icon, quality = q or info.quality, subName = petKind and subName or nil,
			class = classID, sub = subID, req = req or 0, price = price, vendor = sell or 0, n = 0 }
		scan.items[id] = e
	end
	e.n = e.n + n
	if price < e.price then e.price, e.key = price, key end
	return true
end

-- One browse result. Returns false while its item data is still loading.
local function Record(result)
	local key, price = result.itemKey, result.minPrice
	if not key or not key.itemID or not price or price <= 0 then return true end
	if scan.mode == "recipe" or scan.mode == "pet" then return RecordPerItem(result) end
	local _, _, subName, inv, icon, classID, subID = GetItemInfoInstant(key.itemID)
	if (classID ~= 2 and classID ~= 4) or not SLOT_OF[inv] then return true end
	local info = AH.GetItemKeyInfo and AH.GetItemKeyInfo(key) or (result.link and ns.VF.NO_INFO)
	if not info then return false end
	local suffixLink = (key.itemSuffix or 0) ~= 0 and ("item:%d::::::%d"):format(key.itemID, key.itemSuffix) or nil
	local source, visual = SourceOf(key, info, suffixLink, result.link)
	if not source then
		if not GetItemInfo(key.itemID) then return false end
		return true -- no appearance of its own
	end
	local can = Collectable(source)
	if can == nil then return false end -- still loading
	if not can then return true end    -- nothing to collect for you
	local _, link, q, _, req, _, _, _, _, tex, sell = GetItemInfo(key.itemID)
	if not link then return false end
	if not visual then
		local ok, sInfo = pcall(TC.GetSourceInfo, source)
		if ok and type(sInfo) == "table" then visual = sInfo.visualID end
	end
	req = (AH.GetItemKeyRequiredLevel and AH.GetItemKeyRequiredLevel(key)) or req or 0
	local n = result.totalQuantity or 1
	scan.listed = scan.listed + n
	local e = scan.items[source]
	if not e then
		local itemName = info.itemName or (result.link or link):match("%[(.-)%]")
		e = { source = source, visual = visual, id = key.itemID, key = key, link = link,
			name = itemName, nameLower = itemName and itemName:lower() or "",
			icon = info.iconFileID or tex or icon,
			quality = q or info.quality, inv = inv, class = classID, sub = subID, subName = subName,
			req = req, price = price, vendor = sell or 0, n = 0, api = can == "api" or nil, suffixLink = suffixLink }
		scan.items[source] = e
	end
	e.n = e.n + n
	-- the suffix link (tooltip and diagnosis) follows the key that is bought: several suffixes
	-- of one item ("of Agility" at different strengths) share the appearance
	if price < e.price then e.price, e.key, e.req, e.suffixLink = price, key, req, suffixLink or e.suffixLink end
	return true
end

-- from, to: a part of the results (VendorFloor's scan is read in parts, a few hundred per frame)
local function Process(results, from, to)
	if type(results) ~= "table" then return end
	for i = from or 1, to or #results do
		local result = results[i]
		local k = result.itemKey and KeyString(result.itemKey)
		if k and not scan.seen[k] then
			scan.seen[k] = true
			scan.read = scan.read + 1
			if not Record(result) then
				scan.pending[#scan.pending + 1] = result
				if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(result.itemKey.itemID) end
			end
		end
	end
end

local function SaveScan()
	local src = store[mode].src
	if mode == "recipe" then
		db.lastRecipe = { v = 1, at = dataAt, listed = listed, items = items, char = CharKey(), src = src,
			subs = store.recipe.subs }
	elseif mode == "pet" then
		db.lastPet = { v = 1, at = dataAt, listed = listed, items = items, src = src }
	else
		db.last = { v = 2, at = dataAt, listed = listed, items = items, src = src }
	end
end

local function FinishScan(failed)
	scan.active = false
	SyncTicker()
	if failed then
		scan.items, scan.pending, scan.scratch, scan.seen, scan.verify = nil, nil, nil, nil, nil
		SetStatus(L["The auction house did not answer. Try again in a moment."])
		Redraw()
		ns.VF.Later()
		return
	end
	items, listed, dataAt = scan.items, scan.listed, scan.at or time()
	store[mode].src = scan.at and "vf" or "own"
	store[mode].subs = scan.subs -- recipes: the professions this list was read for
	scan.items, scan.pending, scan.scratch, scan.seen, scan.verify = nil, nil, nil, nil, nil
	SaveScan()
	if buy.state then
		-- buying is under way: keep the list where it is until buying finishes
		dirty = true
		Redraw()
	else
		Changed()
		if Sets.on then
			SetStatus(L["Scan done: %d sets with missing pieces."]:format(Sets.count) .. ns.VF.DoneText(scan.at))
		else
			SetStatus(store[mode].done:format(#view, listed) .. ns.VF.DoneText(scan.at))
		end
	end
	ns.VF.Later()
end

local function StartScan()
	if not ahOpen or scan.active or buy.state == "buying" then return end
	local subs
	if mode == "recipe" then
		profCache = nil
		subs = ns.AltView.Subs() -- this character's professions, or those of all characters listed
		if not next(subs) then
			SetStatus(ns.AltView.On() and L["None of your characters has a profession with recipes."]
				or L["This character has no profession with recipes."])
			return
		end
	end
	asyncVerify.Cancel()
	wipe(asyncVerify.failed)
	wipe(buy)
	wipe(scan)
	scan.active, scan.phase, scan.t, scan.mode, scan.subs = true, "send", GetTime(), mode, subs
	scan.items, scan.pending, scan.scratch, scan.seen, scan.listed, scan.read = {}, {}, {}, {}, 0, 0
	-- VendorFloor's full scan of this session is the base when there is one; the own browse
	-- search is the fallback. A click on Scan when the list already shows that scan searches anew.
	local auto = ns.VF.due
	ns.VF.due = nil
	local info, results = ns.VF.Results(mode)
	if info and results and not auto and store[mode].src == "vf" and dataAt == info.time then results = nil end
	if info and results then
		scan.phase, scan.vf, scan.vfi, scan.at = "vf", results, 0, info.time
		SetStatus(L["Using VendorFloor's full scan of %s …"]:format(ns.VF.Clock(info.time)))
		SyncTicker()
		Redraw()
		return
	end
	ns.VF.Trace(info and "Scan on a list that already shows it: own scan" or ("own scan: " .. tostring(ns.VF.reason)))
	SetStatus(store[mode].scanning)
	SyncTicker()
	Redraw()
end

-- the browse list is complete: ask for the next part, or finish
local function Continue()
	local now = GetTime()
	scan.t = now
	if AH.HasFullBrowseResults() then
		scan.phase, scan.loadT, scan.progressT, scan.loadNextT = "loading", now, now, 0
	else
		scan.phase = "more"
	end
	SetStatus(L["Scanning … %d items read"]:format(scan.read))
end

local function ScanTick(now)
	if scan.phase == "vf" then
		-- VendorFloor's scan: a few hundred results per frame, then the same loading and checks
		local list, from = scan.vf, scan.vfi + 1
		local to = min(#list, scan.vfi + ns.VF.BATCH)
		Process(list, from, to)
		scan.vfi = to
		if to >= #list then
			scan.vf = nil
			scan.phase, scan.loadT, scan.progressT, scan.loadNextT = "loading", now, now, 0
		else
			SetStatus(L["Using VendorFloor's full scan of %s (%d of %d) …"]:format(ns.VF.Clock(scan.at), to, #list))
		end
	elseif scan.phase == "send" then
		if AH.IsThrottledMessageSystemReady() or now - scan.t > 10 then
			scan.phase, scan.t = "wait", now
			AH.SendBrowseQuery(BrowseQuery())
		end
	elseif scan.phase == "more" then
		if AH.IsThrottledMessageSystemReady() or now - scan.t > 10 then
			scan.phase, scan.t = "wait", now
			AH.RequestMoreBrowseResults()
		end
	elseif scan.phase == "wait" then
		if now - scan.t > SCAN_WAIT then
			-- no answer: use what arrived, if anything
			if scan.read > 0 then
				scan.phase, scan.loadT, scan.progressT, scan.loadNextT = "loading", now, now, 0
			else
				FinishScan(true)
			end
		end
	elseif scan.phase == "loading" then
		-- items whose data had not loaded yet, throttled and frame-budgeted
		if scan.pending[1] then
			if now < (scan.loadNextT or 0) then return end
			local pending = scan.pending
			local still = scan.scratch
			wipe(still)
			local stop = debugprofilestop() + 4
			local n = #pending
			local finishedPass = true
			for i = 1, n do
				if i > 1 and debugprofilestop() >= stop then
					for j = i, n do still[#still + 1] = pending[j] end
					finishedPass = false
					break
				end
				if not Record(pending[i]) then still[#still + 1] = pending[i] end
			end
			if #still < n then scan.progressT = now end
			scan.pending, scan.scratch = still, pending
			wipe(pending)
			if finishedPass and still[1] then scan.loadNextT = now + 0.35 end
			if still[1] and now - scan.loadT < 60 and now - scan.progressT < INFO_WAIT then
				SetStatus(L["Loading item data (%d left) …"]:format(#still))
				return
			end
		end
		if scan.mode == "pet" or scan.mode == "recipe" then
			-- recipes: ask each tooltip whether it is known and can be learned
			-- collectibles: ask each tooltip and the journals whether it is collected
			scan.phase, scan.verify, scan.vi = "verify", {}, 0
			local knownCache = scan.mode == "recipe" and RecipeKnownCache() or nil
			for _, e in pairs(scan.items) do
				if not (knownCache and knownCache[e.id]) then
					e.pending = true
					scan.verify[#scan.verify + 1] = e
				end
			end
		else
			-- Items the tooltip already called known stay so: only the rest is asked.
			-- The list shows up right away and fills while the check runs; rows still
			-- being checked are left out until they are done.
			scan.phase, scan.verify, scan.vi, scan.cached = "verify", {}, 0, 0
			for _, e in pairs(scan.items) do
				if db.tipCache[e.id] == "known" and not e.api then
					e.tip, scan.cached = "known", scan.cached + 1
				else
					e.pending = true
					scan.verify[#scan.verify + 1] = e
				end
			end
		end
		items, listed, dataAt = scan.items, scan.listed, scan.at or time()
		store[scan.mode].subs = scan.subs
		scan.shownAt = now
		dirty = true
		if ui and ui:IsShown() and UpdateBuyButton then UpdateBuyButton() end
	elseif scan.phase == "verify" then
		-- ask the game's tooltip, about 3.5 ms per frame so frame pacing stays smooth
		local stop = debugprofilestop() + 3.5
		local list = scan.verify
		local recipes = scan.mode == "recipe"
		local pets = scan.mode == "pet"
		while scan.vi < #list and debugprofilestop() < stop do
			scan.vi = scan.vi + 1
			local e = list[scan.vi]
			if pets then
				e.ps, e.pending = Pet.Known(e), nil
			elseif recipes then
				e.rs, e.pending = RecipeState(e.id), nil
			else
				e.tip, e.pending = asyncVerify.EntryTip(e), nil
			end
		end
		if not buy.state then
			SetStatus((recipes and L["Checking your recipes (%d of %d) … you can start buying"]
				or L["Checking your collection (%d of %d) … you can start buying"]):format(scan.vi, #list))
		end
		if now - (scan.shownAt or 0) > 0.5 then
			-- the list grows while the check runs, without moving the row being bought
			scan.shownAt = now
			dirty = true
			if not buy.state then Redraw() end
		end
		if scan.vi < #list then return end
		if pets then
			for k, e in pairs(scan.items) do
				if e.ps then scan.items[k] = nil end
			end
		elseif recipes then
			-- the recipes found known join the character's cache; the view leaves them out (they stay
			-- in the items: another character may still need them)
			local knownCache = RecipeKnownCache()
			for _, e in ipairs(list) do
				if e.rs and e.rs.known then knownCache[e.id] = true end
			end
		else
			-- no tooltip says "not collected" at all: the client shows no transmog lines
			-- (e.g. transmog switched off for this character). Then the collection API decides.
			local said = 0
			for _, e in ipairs(list) do
				if e.tip == "unknown" or e.tip == "other" then said = said + 1 end
			end
			db.tipFallback = nil
			if said == 0 and #list > 20 and scan.cached == 0 then
				for _, e in ipairs(list) do e.tip = nil end
				db.tipFallback = true
			else
				-- remember only settled "known" verdicts (never permanently cache "other")
				for _, e in ipairs(list) do
					if e.tip == "known" then db.tipCache[e.id] = "known" end
				end
				-- prune already-known items (keep "other" for completionist mode)
				for k, e in pairs(scan.items) do
					if e.tip == "known" then scan.items[k] = nil end
				end
			end
		end
		FinishScan()
	end
end

---------------------------------------------------------------------------
-- VendorFloor's full scan as the data base (VendorFloorAPI version 1, optional)
---------------------------------------------------------------------------

-- One table for the main chunk (near Lua's 200-locals limit).
ns.VF = { BATCH = 300, CLASSES = { 2, 4, 9, 15, 17 }, NO_INFO = {}, BATTLE_PET = 17 }

-- VendorFloor's API, when VendorFloor is loaded and new enough
function ns.VF.API()
	local api = Global("VendorFloorAPI")
	if type(api) == "table" and type(api.version) == "number" and api.version >= 1 then return api end
	return nil
end

-- Share of the auctions a VendorFloor scan may leave out (items whose data never loaded) and still
-- count: VendorFloor stops waiting for the last 0.5 %, and their items have no data for us either.
-- Dec 25: every scan of a big auction house ended with a few such auctions, "complete" was false
-- and the Appearances list never took the scan.
ns.VF.MAX_MISSING = 0.02

ns.VF.sortValues = {} -- entry -> disenchant profit, for one sort
ns.VF.ICON = "|TInterface\\Icons\\INV_Enchant_Disenchant:12:12|t " -- marks the value on a gallery tile
-- green arrow up (VendorFloor's mark for a gain): the library's chevron, flipped
ns.VF.UP = "|TInterface\\AddOns\\TransmogSweep\\Libs\\BencepoUI\\art\\chevron_down:12:12:0:0:32:32:0:32:32:0:108:197:140|t"

-- Is the disenchant value shown? Appearances only (recipes and collectibles cannot be
-- disenchanted), with the setting on and a VendorFloor that has the function.
function ns.VF.DEOn()
	if not db.showDE or mode ~= "mog" or Sets.on then return false end
	local api = ns.VF.API()
	return api ~= nil and type(api.GetDisenchantValue) == "function"
end

-- What disenchanting the entry's item brings, from VendorFloor; nil: nothing to show.
function ns.VF.DEValue(e)
	local api = ns.VF.API()
	if not (api and api.GetDisenchantValue) then return nil end
	local ok, v = pcall(api.GetDisenchantValue, e.suffixLink or e.link or e.id)
	if ok and type(v) == "number" and v > 0 then return v end
	return nil
end

-- The value in coins, with the arrow when it pays the price back (the look is then free).
function ns.VF.DEText(e)
	local v = ns.VF.DEValue(e)
	if not v then return "" end
	local UI = _G.LibStub and _G.LibStub("BencepoUI-1.0", true)
	local text = UI and UI.Coins and UI:Coins(v) or tostring(v)
	if e.price and v >= e.price then text = text .. " " .. ns.VF.UP end
	return text
end

-- VendorFloor has new prices: the values on screen follow (the order stays until the next build).
function ns.VF.OnPrices()
	if ui and ui:IsShown() and ns.VF.DEOn() then Redraw() end
end

-- Why VendorFloor's scan can or cannot be used now (ns.VF.reason, /tsw debug vf), and whether.
function ns.VF.Usable(info)
	if type(info) ~= "table" or type(info.time) ~= "number" then return false, "VendorFloor has no full scan in this session" end
	local age = time() - info.time
	if age >= KEEP_SCAN then return false, ("its full scan is %d min old (an hour at most)"):format(floor(age / 60)) end
	if info.complete == false then
		local missing, count = tonumber(info.missing), tonumber(info.count) or 0
		if missing and count > 0 and missing > count * ns.VF.MAX_MISSING then
			return false, ("its full scan left out %d of %d auctions"):format(missing, count)
		end
	end
	return true, ("full scan of %s, %d auctions, %d items%s"):format(ns.VF.Clock(info.time), tonumber(info.count) or 0,
		tonumber(info.keys) or 0, info.complete == false and (", " .. tostring(info.missing or "some") .. " auctions without item data left out") or "")
end

-- VendorFloor's last full scan of this session when it is (nearly) complete and less than an hour
-- old (like a saved scan of our own), with the API
function ns.VF.Info()
	local api = Global("VendorFloorAPI")
	if type(api) ~= "table" then ns.VF.reason = "VendorFloor is not loaded" return nil end
	if not ns.VF.API() then ns.VF.reason = "VendorFloor's API is older than version 1" return nil end
	if type(api.GetScanInfo) ~= "function" or type(api.IterateScan) ~= "function" then
		ns.VF.reason = "VendorFloor's API has no GetScanInfo/IterateScan"
		return nil
	end
	local ok, info = pcall(api.GetScanInfo)
	if not ok then ns.VF.reason = "GetScanInfo failed: " .. tostring(info) return nil end
	local usable, why = ns.VF.Usable(info)
	ns.VF.reason = why
	if not usable then return nil end
	return info, api
end

-- /tsw debug vf: why VendorFloor's scan was or was not used, now and at each later decision.
function ns.VF.Trace(what)
	if not ns.VF.dbg then return end
	Print(("|cff999999%.2f|r VendorFloor scan: %s"):format(GetTime(), tostring(what)))
end

function ns.VF.Debug()
	ns.VF.dbg = not ns.VF.dbg
	local info = ns.VF.Info()
	Print("VendorFloor scan trace " .. (ns.VF.dbg and "on (until reload)." or "off."))
	Print(("VendorFloor scan: %s: %s. Callback %s. List %s: %s, built %s."):format(info and "usable" or "not used",
		tostring(ns.VF.reason), ns.VF.hooked and "registered" or "not registered", tostring(mode),
		store[mode] and store[mode].src == "vf" and "VendorFloor scan" or "own scan",
		dataAt and ns.VF.Clock(dataAt) or "never"))
end

function ns.VF.Clock(t) return date("%H:%M", t or time()) end

-- " Using VendorFloor's full scan of hh:mm." after a list built from it, else nothing
function ns.VF.DoneText(at)
	return at and (" " .. L["Using VendorFloor's full scan of %s."]:format(ns.VF.Clock(at))) or ""
end

-- The source of the list shown, for the info line
function ns.VF.SourceText()
	return " · " .. (store[mode].src == "vf" and L["VendorFloor scan"] or L["own scan"])
end

-- Does VendorFloor's scan belong to list m? The same item classes our own browse search asks for.
function ns.VF.Wanted(m, classID, subID, profs)
	if m == "recipe" then return classID == RECIPE_CLASS and profs[subID] and true or false end
	if m == "pet" then
		return classID == ns.VF.BATTLE_PET
			or (classID == Pet.MISC_CLASS and (Pet.SUBS[subID] ~= nil or Pet.TOY_SUBS[subID] ~= nil))
	end
	return classID == 2 or classID == 4
end

-- The results of list m from VendorFloor's scan, in the shape of the browse results (item key,
-- lowest buyout, quantity) plus the scan's item link. nil: no usable scan.
function ns.VF.Results(m)
	local info, api = ns.VF.Info()
	if not info or not api then return nil end
	local out = {}
	local profs = m == "recipe" and ns.AltView.Subs() or nil
	local ok = pcall(api.IterateScan, function(e)
		if type(e) ~= "table" or type(e.itemID) ~= "number" or type(e.minBuyout) ~= "number" or e.minBuyout <= 0 then return end
		local classID, subID = e.classID, e.subClassID
		if not classID then
			local _
			_, _, _, _, _, classID, subID = GetItemInfoInstant(e.itemID)
		end
		if not ns.VF.Wanted(m, classID, subID, profs) then return end
		out[#out + 1] = {
			itemKey = { itemID = e.itemID, itemLevel = e.itemLevel or 0, itemSuffix = e.itemSuffix or 0,
				battlePetSpeciesID = e.battlePetSpeciesID or 0 },
			minPrice = e.minBuyout, totalQuantity = e.quantity or 1,
			link = type(e.link) == "string" and e.link or nil,
		}
	end, { classID = ns.VF.CLASSES })
	if not ok then ns.VF.reason = "IterateScan failed" return nil end
	ns.VF.Trace(("%d of the scan's items belong to the %s list"):format(#out, tostring(m)))
	return info, out
end

-- Build the list shown from VendorFloor's scan when one is due and nothing is under way; a price
-- check or a purchase waits for its end (tried again every 2 s while the auction house is open).
function ns.VF.Rebuild()
	ns.VF.waiting = nil
	if not ns.VF.due or not ahOpen then return end
	if scan.active or buy.state ~= nil then
		ns.VF.Later()
		return
	end
	if not ns.VF.Info() then
		ns.VF.Trace("not used: " .. tostring(ns.VF.reason))
		ns.VF.due = nil
		return
	end
	ns.VF.Trace("building the list from it: " .. tostring(ns.VF.reason))
	StartScan()
end

function ns.VF.Later()
	if ns.VF.due and ahOpen and not ns.VF.waiting then
		ns.VF.waiting = true
		C_Timer.After(2, ns.VF.Rebuild)
	end
end

-- The list shown is older than VendorFloor's scan (or there is none): build it from the scan.
-- At the auction house's opening and after switching lists.
function ns.VF.Check()
	local info = ns.VF.Info()
	if info and (not dataAt or dataAt < info.time) then
		ns.VF.due = true
		ns.VF.Rebuild()
	elseif info then
		ns.VF.Trace("the list is already as new as it (" .. ns.VF.Clock(dataAt) .. ")")
	else
		ns.VF.Trace("not used: " .. tostring(ns.VF.reason))
	end
end

-- "ScanDone": VendorFloor has a new full scan
function ns.VF.OnScanDone(info)
	local usable, why = ns.VF.Usable(info)
	ns.VF.Trace("ScanDone: " .. why)
	if not usable then return end
	ns.VF.due = true
	ns.VF.Rebuild()
end

-- Register for VendorFloor's news once (VendorFloor may load after this addon)
function ns.VF.Hook()
	if ns.VF.hooked then return end
	local api = ns.VF.API()
	if not api or type(api.RegisterCallback) ~= "function" then return end
	if pcall(api.RegisterCallback, ns.VF, "ScanDone", ns.VF.OnScanDone) then ns.VF.hooked = true end
	pcall(api.RegisterCallback, ns.VF, "PricesUpdated", ns.VF.OnPrices)
end

---------------------------------------------------------------------------
-- Price check and purchase
---------------------------------------------------------------------------

local function ItemKey(e, plain)
	local make = AH.MakeItemKey
	if not plain and e.key then return e.key end
	if not make then return { itemID = e.id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end
	return make(e.id)
end

-- skips: items found gone in a row before this one (ReadOffer stops the chain at SKIP_LIMIT)
local function Check(e, pause, tried, skips)
	if not ahOpen or (scan.active and scan.phase ~= "verify") or buy.state == "buying" then return end
	selected = e
	local now = GetTime()
	wipe(buy)
	buy.e, buy.state, buy.t, buy.tried, buy.skips = e, "send", now, tried or {}, skips or 0
	buy.notBefore = pause and (now + pause) or nil
	-- a caged pet never with the plain key: that is the cage of any species
	buy.plain = not e.species and (keyStyle[e.id] == "plain" or not e.key)
	buy.key = ItemKey(e, buy.plain)
	SetStatus(L["Checking %s …"]:format(e.link or e.name or "?"))
	SyncTicker()
	Redraw()
end

-- Removes an item from the list and returns the row that moves up into its place
-- (the one shown right below it), or the last row if it was the last.
local function RemoveAndNext(e)
	if Sets.on then
		-- the next piece of the same set; the next set is the player's choice
		local sum = Sets.SetOf(e)
		items[e.source] = nil
		if selected == e then selected = nil end
		BuildView()
		return sum and Sets.FirstOffer(sum)
	end
	local pos
	for i, x in ipairs(view) do
		if x == e then
			pos = i
			break
		end
	end
	-- only this row leaves: the order of the others stays, no rebuild needed
	items[e.source] = nil
	if selected == e then selected = nil end
	if not pos then
		dirty = true
		BuildView()
		return view[1]
	end
	tremove(view, pos)
	return view[pos] or view[#view]
end

local scrollTo = false

local function ReadOffer()
	local e, key = buy.e, buy.key
	local best
	local total = AH.GetNumItemSearchResults(key)
	-- an empty answer is asked once more per item (not once per key) before it counts as gone
	if total == 0 and not buy.retried then
		buy.retried, buy.state, buy.t, buy.notBefore = true, "send", GetTime(), GetTime() + 1.5
		Log("no results for %s, asking again", tostring(e.name))
		return
	end
	local recipe = e.kind == "recipe" or e.kind == "pet"
	for i = 1, total do
		local info = AH.GetItemSearchResultInfo(key, i)
		local buyout = info and info.buyoutAmount or 0
		if info and info.auctionID and buyout > 0 and (not best or buyout < best.buyoutAmount)
			and not info.containsOwnerItem and not buy.tried[info.auctionID] then
			local sameItem = info.itemKey and info.itemKey.itemID == e.id
				and (not e.species or info.itemKey.battlePetSpeciesID == e.species)
			if sameItem then
				best = info
			elseif not recipe then
				local _, source = TC.GetItemInfo(info.itemLink or e.id)
				if source then
					if source == e.source then
						best = info
					elseif db.unique and e.visual then
						local ok, sInfo = pcall(TC.GetSourceInfo, source)
						if ok and type(sInfo) == "table" and sInfo.visualID == e.visual then best = info end
					end
				end
			end
		end
	end
	Log("results %s: %d auctions, best %s", tostring(e.name), total, best and (best.auctionID .. " @ " .. best.buyoutAmount) or "none")
	if best then
		if buy.plain then keyStyle[e.id] = "plain" end
		buy.state, buy.auctionID, buy.price, buy.link = "ready", best.auctionID, best.buyoutAmount, best.itemLink or e.link
		-- the list keeps the scanned price: changing it here would re-sort the list and
		-- move the row being bought away from the cursor
		SetStatus(L["%s for %s. Click Buy."]:format(buy.link, Money(buy.price)))
		SyncTicker()
	elseif not buy.plain and not e.species then
		-- the key built from the item link found nothing: the plain item key may be the one in use
		buy.plain, buy.key, buy.state, buy.t = true, ItemKey(e, true), "send", GetTime()
		return
	else
		-- gone: on to the next item of the list, but not on and on through a list that is out of date
		local nextOne = RemoveAndNext(e)
		local skips = buy.skips + 1
		wipe(buy)
		Log("skipped %s (%d in a row)", tostring(e.name), skips)
		Print(L["Skipped %s: no auction with a buyout left."]:format(e.link or e.name or "?"))
		SetStatus(L["%s is no longer listed."]:format(e.link or e.name or "?"))
		if nextOne and skips < SKIP_LIMIT then
			scrollTo = true
			Check(nextOne, nil, nil, skips)
			return
		elseif nextOne then
			selected = nextOne
			SetStatus(L["%d items in a row were gone. Scan again for the current auctions."]:format(skips))
		end
		SyncTicker()
	end
	Redraw()
end

local function BuyTick(now)
	if buy.state == "send" then
		if buy.notBefore and now < buy.notBefore then return end
		if AH.IsThrottledMessageSystemReady() or now - buy.t > 10 then
			buy.state, buy.t, buy.gotAt = "wait", now, nil
			Log("search %s (key %s:%s:%s)", tostring(buy.e.name), tostring(buy.key.itemID), tostring(buy.key.itemLevel), tostring(buy.key.itemSuffix))
			AH.SendSearchQuery(buy.key, SORTS, true)
		end
	elseif buy.state == "wait" then
		-- Only fresh results: the auction house may still hold the list of an earlier search,
		-- with auctions sold since ("Internal auction error"). Read once the answer to this
		-- search has come in, or after 2.5 seconds without one.
		local has = AH.HasSearchResults(buy.key)
		if has and ((buy.gotAt and now - buy.gotAt > 0.3) or now - buy.t > 2.5) then
			ReadOffer()
		elseif now - buy.t > BUY_WAIT then
			ReadOffer()
		end
	elseif buy.state == "buying" and buy.dbErrorAt and now - buy.dbErrorAt > 2 then
		-- the "Internal auction error" was real this time: no confirmation came
		ns.ShowError(ERR_DB_ERROR)
		ns.PurchaseFailed(ERR_DB_ERROR, true)
	elseif buy.state == "buying" and now - buy.t > 8 then
		wipe(buy)
		SyncTicker()
		SetStatus(L["No confirmation from the auction house. Check your mail before buying again."])
		Redraw()
	end
end

local function Action()
	if buy.state == "ready" then
		if GetMoney() < buy.price then
			SetStatus(L["Not enough gold."])
			return
		end
		buy.tried[buy.auctionID] = true
		Log("PlaceBid %s @ %s (%s), throttle ready: %s", tostring(buy.auctionID), tostring(buy.price), tostring(buy.e.name),
			tostring(AH.IsThrottledMessageSystemReady()))
		if ns.ExpectDbError then ns.ExpectDbError() end
		AH.PlaceBid(buy.auctionID, buy.price)
		buy.state, buy.t = "buying", GetTime()
		SyncTicker()
		SetStatus(L["Buying %s …"]:format(buy.link))
		Redraw()
	elseif not buy.state then
		-- nothing picked: start at the top of the list
		if dirty then BuildView() end
		local e = selected or view[1]
		if Sets.on then
			e = selected or Sets.FirstOffer()
			if e then BuildView() end
		end
		if e then
			scrollTo = true
			Check(e)
		end
	end
end

local function Purchased(auctionID)
	Log("purchase completed %s (waiting for %s, state %s)", tostring(auctionID), tostring(buy.auctionID), tostring(buy.state))
	if buy.state ~= "buying" or buy.auctionID ~= auctionID then return end
	local e = buy.e
	-- one copy is for one character: this one if it needs it, else the first of the list (who can
	-- learn it now comes first). The next scan lists it again for the others who still need it.
	local mail
	local who = e.kind == "recipe" and ns.AltView.On() and ns.AltView.of[e]
	local to = who and who.lacking[1]
	for _, c in ipairs(who and who.lacking or {}) do
		if c.current then to = c end
	end
	db.bought[to and (e.source .. "@" .. to.key) or BoughtKey(e)] = time()
	if e.visual then db.bought["v" .. e.visual] = time() end
	if to and not to.current then mail = to.name end
	if mail then
		Print(L["Bought %s for %s. Mail it to %s."]:format(buy.link, Money(buy.price), mail))
	elseif e.kind == "recipe" then
		Print(L["Bought %s for %s. Use it to learn the recipe."]:format(buy.link, Money(buy.price)))
	elseif e.kind == "pet" then
		Print(L["Bought %s for %s. Use it to add it to your collection."]:format(buy.link, Money(buy.price)))
	else
		Print(L["Bought %s for %s. Wear it or sell it to a vendor to learn the appearance."]:format(buy.link, Money(buy.price)))
	end
	local nextOne = RemoveAndNext(e)
	wipe(buy)
	SaveScan()
	if nextOne then
		scrollTo = true
		Check(nextOne, 0.5)
	else
		SyncTicker()
		Redraw()
	end
end

-- A purchase the auction house refused: try the next auction of the same item.
local AUCTION_ERRORS = {}
-- "Internal auction error" is left out: Forever's auction house sends it with purchases that
-- go through. It counts only if no confirmation follows (BuyTick).
for _, key in ipairs({ "ERR_ITEM_NOT_FOUND", "ERR_AUCTION_HIGHER_BID", "ERR_AUCTION_MIN_BID",
	"ERR_AUCTION_BID_OWN" }) do
	if _G[key] then AUCTION_ERRORS[_G[key]] = true end
end
local function PurchaseFailed(msg, confirmed)
	if confirmed then
		Log("no confirmation after the auction error: counted as failed")
	elseif msg and AUCTION_ERRORS[msg] then Log("error \"%s\" (state %s, auction %s)", msg, tostring(buy.state), tostring(buy.auctionID)) end
	if buy.state ~= "buying" or not (msg and (confirmed or AUCTION_ERRORS[msg])) then return end
	local e, tried = buy.e, buy.tried
	tried[buy.auctionID] = true
	buy.state = nil
	SetStatus(L["Purchase failed (%s). Trying the next auction …"]:format(msg))
	Check(e, 1.5, tried)
end

ns.PurchaseFailed = PurchaseFailed

-- In case the client sends no purchase event: the "You won an auction for ..." line.
local WON_PATTERN = LinePattern(ERR_AUCTION_WON_S, "(.+)")
local function WonMessage(msg)
	if buy.state ~= "buying" or not WON_PATTERN or type(msg) ~= "string" then return end
	if issecretvalue and issecretvalue(msg) then return end
	local name = msg:match(WON_PATTERN)
	if name then Log("chat: won %s", name) end
	if name and buy.e and (name == buy.e.name or (buy.link and buy.link:find(name, 1, true))) then
		Purchased(buy.auctionID)
	end
end

---------------------------------------------------------------------------
-- Look: the logo's warm black with its epic purple, Blizzard tooltip borders tinted violet.
-- Settings > Appearance swaps the greys (BencepoUI styles) at login.
---------------------------------------------------------------------------

local WHITE = "Interface\\Buttons\\WHITE8X8"
local C = {
	bg = { 0.067, 0.055, 0.050, 0.97 },
	panel = { 0.120, 0.090, 0.110, 1 },
	line = { 0.330, 0.200, 0.420, 1 },
	well = { 0.039, 0.031, 0.035, 0.92 },
	accent = { 0.640, 0.208, 0.933, 1 },   -- #a335ee, the epic purple
	accentDim = { 0.200, 0.080, 0.300, 1 },
	text = { 0.950, 0.920, 0.980, 1 },
	muted = { 0.640, 0.570, 0.720, 1 },
	gold = { 1, 0.820, 0, 1 },             -- Blizzard's header yellow
	dark = { 1, 1, 1, 1 },
}
-- Since 1.x the menus' look: flat with a 1 px line. Appearance "Blizzard (game look)" keeps the
-- tinted tooltip borders of before.
local FLAT = { bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 }
FLAT.blizz = { bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
	insets = { left = 3, right = 3, top = 3, bottom = 3 } }

local function Flat(f, bg, border)
	if not f.SetBackdrop then Mixin(f, BackdropTemplateMixin) end
	if not f.tsFlat then
		f:SetBackdrop(db and db.style == "blizzard" and FLAT.blizz or FLAT)
		f.tsFlat = true
	end
	-- painted through BencepoUI, so the window look (opacity, background colour) follows live
	local UI = _G.LibStub and _G.LibStub("BencepoUI-1.0", true)
	if UI and UI.Paint then
		UI:Paint(f, bg or C.panel, nil, border or C.line)
	else
		f:SetBackdropColor(unpack(bg or C.panel))
		f:SetBackdropBorderColor(unpack(border or C.line))
	end
end

local function Tip(frame, title, text)
	frame:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(title, 1, 1, 1)
		if text then GameTooltip:AddLine(text, nil, nil, nil, true) end
		GameTooltip:Show()
	end)
	frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

-- A flat button. primary: violet with dark text (the main action).
local function FlatButton(parent, width, height, primary)
	local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
	b:SetSize(width, height)
	local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	fs:SetPoint("CENTER")
	b:SetFontString(fs)
	b.on = false
	function b:Restyle()
		local bg, border, text
		if primary then
			bg, border, text = C.accent, C.accent, C.dark
		elseif self.on then
			bg, border, text = C.accentDim, C.accent, C.accent
		else
			bg, border, text = C.panel, self.hover and C.accent or C.line, C.text
		end
		Flat(self, bg, border)
		fs:SetTextColor(unpack(text))
		self:SetAlpha(self:IsEnabled() and 1 or 0.45)
		if primary then self:SetBackdropBorderColor(0.85, 0.55, 1, 1) end
		if primary and self.hover and self:IsEnabled() then self:SetBackdropColor(0.74, 0.34, 1, 1) end
	end
	if primary then
		local setText = b.SetText
		function b:SetText(text)
			-- money colours would vanish on purple: drop them, white text throughout
			if text then text = "|cffffffff" .. tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "|r" end
			setText(self, text)
		end
	end
	function b:SetOn(on)
		self.on = on and true or false
		self:Restyle()
	end
	b:HookScript("OnEnter", function(self) self.hover = true self:Restyle() end)
	b:HookScript("OnLeave", function(self) self.hover = false self:Restyle() end)
	b:HookScript("OnEnable", function(self) self:Restyle() end)
	b:HookScript("OnDisable", function(self) self:Restyle() end)
	b:Restyle()
	return b
end

-- A switch: on shows a tick and the accent colour.
local function FlatToggle(parent, label, width, get, setter, tip)
	local b = FlatButton(parent, width, 22)
	function b:Sync()
		local v = get()
		self:SetText((v and "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t " or "") .. label)
		self:SetOn(v)
	end
	b:SetScript("OnClick", function(self)
		setter(not get())
		self:Sync()
		Changed()
	end)
	Tip(b, label, tip)
	b:Sync()
	return b
end

local SmallTab
do
	local function AuctionatorSmallTab(A)
		return A.Config.Get(A.Config.Options.SMALL_TABS)
	end

	SmallTab = function()
		if db.smallTab ~= nil then return db.smallTab end
		local vf = Global("VendorFloorDB")
		if vf and vf.smallTab ~= nil then return vf.smallTab end
		local A = _G["Auctionator"]
		if not A then return false end
		local ok, small = pcall(AuctionatorSmallTab, A)
		return ok and small and true or false
	end
end

-- lists that hang on UIParent open as large as the window they belong to (the resize grip)
function ns.WinScale()
	local own, scale = ui and ui:GetEffectiveScale(), UIParent:GetEffectiveScale()
	return own and scale and scale > 0 and own / scale or 1
end

local tabButton
local function SizeTab()
	if not tabButton or not PanelTemplates_TabResize then return end
	if SmallTab() then PanelTemplates_TabResize(tabButton, 0, nil, 36) else PanelTemplates_TabResize(tabButton, 20, nil, 70) end
end

---------------------------------------------------------------------------
-- The window inside the auction house
---------------------------------------------------------------------------

local BOTTOM = 48  -- room under the list
local rowsShown = 12

-- A list to pick from under a button (our own: Blizzard's menu API did not open in Forever).
local pick
local function ShowPick(owner, list, current, onPick)
	if not pick then
		pick = CreateFrame("Frame", "TransmogSweepPick", UIParent, "BackdropTemplate")
		pick:SetFrameStrata("FULLSCREEN_DIALOG")
		pick:SetClampedToScreen(true)
		pick:EnableMouse(true)
		Flat(pick, C.bg, C.line)
		pick.rows = {}
		pick.onEnter = function(self) self.hl:Show() end
		pick.onLeave = function(self) self.hl:Hide() end
		pick.onClick = function(self)
			pick:Hide()
			if pick.onPick then pick.onPick(self.key) end
		end
		pick:SetScript("OnUpdate", function(self)
			if not self:IsMouseOver(40, -40, -40, 40) and not (self.owner and self.owner:IsMouseOver()) then self:Hide() end
		end)
		tinsert(UISpecialFrames, "TransmogSweepPick")
	end
	if pick:IsShown() and pick.owner == owner then
		pick:Hide()
		return
	end
	pick.owner = owner
	pick.onPick = onPick
	for i, item in ipairs(list) do
		local b = pick.rows[i]
		if not b then
			b = CreateFrame("Button", nil, pick)
			b:SetHeight(20)
			b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 20)
			b:SetPoint("TOPRIGHT", -4, -4 - (i - 1) * 20)
			b.hl = b:CreateTexture(nil, "BACKGROUND")
			b.hl:SetAllPoints()
			b.hl:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.25)
			b.hl:Hide()
			b.fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			b.fs:SetPoint("LEFT", 10, 0)
			b:SetScript("OnEnter", pick.onEnter)
			b:SetScript("OnLeave", pick.onLeave)
			b:SetScript("OnClick", pick.onClick)
			pick.rows[i] = b
		end
		b.key = item[1]
		b.fs:SetText(item[2])
		b.fs:SetTextColor(unpack(item[1] == current and C.accent or C.text))
		b:Show()
	end
	for i = #list + 1, #pick.rows do pick.rows[i]:Hide() end
	pick:SetSize(max(owner:GetWidth(), 170), #list * 20 + 8)
	pick:ClearAllPoints()
	pick:SetScale(ns.WinScale())
	pick:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
	pick:Show()
end

local function ProfList()
	local list = { { "all", L["All my professions"] } }
	local subs = ns.AltView.Subs()
	for sub = 1, 11 do
		if subs[sub] then list[#list + 1] = { sub, ns.AltView.ProfName(sub) } end
	end
	return list
end

local function ProfName(key)
	if key == "all" or not ns.AltView.Subs()[key] then return L["All my professions"] end
	return ns.AltView.ProfName(key)
end

local function ShowSlotMenu(owner)
	if mode == "pet" then
		ShowPick(owner, Pet.KINDS, db.petKind or "all", function(key)
			db.petKind = key
			Changed()
		end)
		return
	end
	if mode == "recipe" then
		ShowPick(owner, ProfList(), db.recipeProf, function(key)
			db.recipeProf = key
			Changed()
		end)
		return
	end
	ShowPick(owner, SLOTS, db.slot, function(key)
		db.slot = key
		Changed()
	end)
end

-- Switch between the appearance list and the recipe list. Each keeps its own scan.
local function SetMode(m)
	if m == mode or scan.active or buy.state == "buying" then return end
	asyncVerify.Cancel()
	wipe(asyncVerify.failed)
	store[mode].items, store[mode].listed, store[mode].dataAt = items, listed, dataAt
	mode, db.mode = m, m
	items, listed, dataAt = store[m].items, store[m].listed, store[m].dataAt
	wipe(buy)
	SyncTicker()
	selected = nil
	profCache = nil
	if m == "recipe" and db.recipeProf ~= "all" and not ns.AltView.Subs()[db.recipeProf] then db.recipeProf = "all" end
	SetStatus("")
	Changed()
	ns.VF.Check()
end

-- Recipes: "this character" or "all my characters". A list that lacks a profession now wanted takes
-- VendorFloor's scan when there is one (no queries), else the info line asks for a new scan.
function ns.SetRecipeAlts(alts)
	if scan.active or buy.state == "buying" or (db.recipeAlts == true) == alts then return end
	db.recipeAlts = alts
	asyncVerify.Cancel()
	wipe(buy)
	SyncTicker()
	selected = nil
	if db.recipeProf ~= "all" and not ns.AltView.Subs()[db.recipeProf] then db.recipeProf = "all" end
	SetStatus("")
	Changed()
	local info = mode == "recipe" and dataAt and ns.AltView.NotScanned(store.recipe.subs) and ns.VF.Info()
	-- never prices older than the list's own
	if info and (store.recipe.src == "vf" or dataAt <= info.time) then
		ns.VF.due = true
		ns.VF.Rebuild()
	end
end

local function HideAppearance(e)
	db.hidden[HideKey(e)] = true
	-- a purchase under way stays: its confirmation still has to be taken
	if selected == e and buy.state ~= "buying" then
		selected = nil
		wipe(buy)
		SyncTicker()
	end
	Changed()
	SetStatus(L["%s hidden. Settings bring hidden items back."]:format(e.link or e.name or "?"))
end

-- Everything the game says about one item, in a box to copy (Ctrl+C) for a bug report.
local function Diagnose(e)
	local out = {}
	local function add(fmt, ...) out[#out + 1] = fmt:format(...) end
	-- the tooltip's lines with their colour: { text, red }
	local function tipLines(item)
		local lines = {}
		TipScan(item, function(text, red) lines[#lines + 1] = { text, red and true or false } end, true)
		return lines
	end
	local function call(fn, ...)
		if not fn then return "n/a" end
		local res = { pcall(fn, ...) }
		if not res[1] then return "error" end
		local parts = {}
		for i = 2, #res do
			local v = res[i]
			local text = tostring(v)
			if type(v) == "table" then
				local t = {}
				for k, x in pairs(v) do
					if type(x) ~= "table" then t[#t + 1] = k .. "=" .. tostring(x) end
				end
				tsort(t)
				text = "{" .. tconcat(t, ", ") .. "}"
			end
			parts[#parts + 1] = text
		end
		return #parts > 0 and tconcat(parts, " | ") or "nil"
	end
	add("TransmogSweep %s  ·  %s", VERSION, (GetLocale and GetLocale()) or "?")
	add("item %s  %s", tostring(e.id), tostring(e.name))
	if e.kind == "pet" then
		add("kind=%s class=%s sub=%s", tostring(e.petKind), tostring(e.class), tostring(e.sub))
		add("state now=%s  journal=%s  listed state=%s  species=%s", tostring(Pet.Known(e)), tostring(Pet.Journal(e)), tostring(e.ps), tostring(e.species))
		if C_PetJournal and C_PetJournal.GetPetInfoByItemID then add("GetPetInfoByItemID: %s", call(C_PetJournal.GetPetInfoByItemID, e.id)) end
		if C_MountJournal and C_MountJournal.GetMountFromItem then add("GetMountFromItem: %s", call(C_MountJournal.GetMountFromItem, e.id)) end
		add("pattern  KNOWN=%s  PET=%s", KNOWN_TEXT, Pet.KNOWN_PATTERN)
	elseif e.kind == "recipe" then
		local mine = MyProfessions()
		add("recipe subclass=%s profession=%s rank=%s", tostring(e.sub), tostring(mine[e.sub] and mine[e.sub].name),
			tostring(mine[e.sub] and mine[e.sub].rank))
		local st = RecipeState(e.id)
		add("state now: known=%s canLearn=%s skill=%s", tostring(st and st.known), tostring(st and st.canLearn), tostring(st and st.skill))
		add("cached known=%s learnableOnly=%s learnable=%s", tostring(RecipeKnownCache()[e.id]), tostring(db.learnableOnly), tostring(e.learnable))
		add("parser 3  KNOWN=%s  SKILL=%s  PREFIX=%s", KNOWN_TEXT, SKILL_PATTERN, SKILL_PREFIX)
	end
	if e.kind == "pet" or e.kind == "recipe" then
		add("tooltip lines (red marked with !):")
		for _, l in ipairs(tipLines(e.id)) do
			add("  %s[%s]", l[2] and "! " or "", (l[1]:gsub("|", "||"):gsub("\r", "\\r"):gsub("\n", "\\n")))
		end
		add("purchase log:")
		for _, line in ipairs(log) do add("  %s", line) end
		return ns.ShowDiag(tconcat(out, "\n"))
	end
	add("entry source=%s visual=%s tip=%s tipFallback=%s unique=%s", tostring(e.source), tostring(e.visual), tostring(e.tip), tostring(db.tipFallback), tostring(db.unique))
	add("GetItemInfo(id): %s", call(TC.GetItemInfo, e.id))
	if e.link then add("GetItemInfo(link): %s", call(TC.GetItemInfo, e.link)) end
	add("GetSourceInfo: %s", call(TC.GetSourceInfo, e.source))
	add("GetAppearanceInfoBySource: %s", call(TC.GetAppearanceInfoBySource, e.source))
	add("PlayerHasTransmogItemModifiedAppearance: %s", call(TC.PlayerHasTransmogItemModifiedAppearance, e.source))
	add("PlayerHasTransmog(id): %s", call(TC.PlayerHasTransmog, e.id))
	add("PlayerHasTransmogByItemInfo(id): %s", call(TC.PlayerHasTransmogByItemInfo, e.id))
	add("AccountCanCollectSource: %s", call(TC.AccountCanCollectSource, e.source))
	add("listed because: %s", (e.tip and e.tip ~= "api") and ("tooltip " .. e.tip) or "collection API (no tooltip verdict)")
	add("PlayerCanCollectSource: %s", call(TC.PlayerCanCollectSource, e.source))
	if e.visual then
		local ok, sources = pcall(TC.GetAllAppearanceSources, e.visual)
		if ok and type(sources) == "table" then
			add("GetAllAppearanceSources(%s): %d", e.visual, #sources)
			for i, src in ipairs(sources) do
				if i > 12 then break end
				local ok2, info = pcall(TC.GetSourceInfo, src)
				add("  %s item=%s collected=%s", src, ok2 and info and tostring(info.itemID) or "?", ok2 and info and tostring(info.isCollected) or "?")
			end
		else
			add("GetAllAppearanceSources: %s", tostring(sources))
		end
	end
	add("API says: source %s, look %s", SourceKnown(e.source) and "known" or "missing", VisualKnown(e) and "known" or "missing")
	local tipNow = TipState(e.suffixLink or e.id)
	add("tooltip now: %s%s", tostring(tipNow), (tipNow == "known" and e.api)
		and " (no collection line: this class cannot use it, the collection API decides)" or "")
	add("global UNKNOWN=%s", tostring(Global("TRANSMOGRIFY_TOOLTIP_APPEARANCE_UNKNOWN")))
	add("global OTHER=%s", tostring(Global("TRANSMOGRIFY_TOOLTIP_ITEM_UNKNOWN_APPEARANCE_KNOWN")))
	add("global KNOWN=%s", tostring(Global("TRANSMOGRIFY_TOOLTIP_APPEARANCE_KNOWN")))
	add("tooltip lines:")
	if e.suffixLink then add("suffix link: %s", e.suffixLink) end
	for _, l in ipairs(tipLines(e.suffixLink or e.id)) do add("  %s", (l[1]:gsub("|", "||"))) end
	add("purchase log:")
	for _, line in ipairs(log) do add("  %s", line) end
	ns.ShowDiag(tconcat(out, "\n"))
end

function ns.ShowDiag(text)
	local f = Global("TransmogSweepDiag")
	if not f then
		f = CreateFrame("Frame", "TransmogSweepDiag", UIParent, "BackdropTemplate")
		f:SetSize(620, 420)
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:SetMovable(true)
		f:EnableMouse(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		Flat(f, C.bg, C.line)
		local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", 12, -10)
		title:SetText(L["TransmogSweep diagnosis  ·  Ctrl+A, Ctrl+C to copy"])
		local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", -2, -2)
		local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
		sf:SetPoint("TOPLEFT", 12, -34)
		sf:SetPoint("BOTTOMRIGHT", -32, 12)
		local eb = CreateFrame("EditBox", nil, sf)
		eb:SetMultiLine(true)
		eb:SetFontObject(ChatFontNormal)
		eb:SetWidth(570)
		eb:SetAutoFocus(false)
		eb:SetScript("OnEscapePressed", function() f:Hide() end)
		sf:SetScrollChild(eb)
		f.eb = eb
		tinsert(UISpecialFrames, "TransmogSweepDiag")
	end
	f.eb:SetText(text)
	f:Show()
	f.eb:SetFocus()
	f.eb:HighlightText()
end

-- Right-click menu of a row: a small popup of our own (no dependence on the menu API).
local rowMenu
local function RowMenu(_, e)
	if not rowMenu then
		rowMenu = CreateFrame("Frame", "TransmogSweepRowMenu", UIParent, "BackdropTemplate")
		rowMenu:SetFrameStrata("FULLSCREEN_DIALOG")
		rowMenu:SetClampedToScreen(true)
		rowMenu:EnableMouse(true)
		Flat(rowMenu, C.bg, C.line)
		rowMenu.title = rowMenu:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		rowMenu.title:SetPoint("TOPLEFT", 10, -8)
		rowMenu.title:SetPoint("RIGHT", -10, 0)
		rowMenu.title:SetJustifyH("LEFT")
		rowMenu.title:SetWordWrap(false)
		rowMenu.buttons = {}
		local entries = {
			{ L["Preview"], function(x) if x.link then DressUpItemLink(x.link) end end },
			{ L["Hide this appearance"], function(x) HideAppearance(x) end, L["Hide this recipe"], L["Hide this item"] },
			{ L["Wrong? Show diagnosis"], function(x) Diagnose(x) end },
		}
		for i, en in ipairs(entries) do
			local b = FlatButton(rowMenu, 200, 22)
			b:SetPoint("TOPLEFT", 8, -28 - (i - 1) * 26)
			b:SetText(en[1])
			b.labels = { en[1], en[3] or en[1], en[4] or en[1] }
			b:SetScript("OnClick", function()
				rowMenu:Hide()
				if rowMenu.e then en[2](rowMenu.e) end
			end)
			rowMenu.buttons[i] = b
		end
		rowMenu:SetSize(216, 36 + #entries * 26)
		rowMenu:SetScript("OnUpdate", function(self)
			-- close when the mouse is far away
			if not self:IsMouseOver(30, -30, -30, 30) then self:Hide() end
		end)
		tinsert(UISpecialFrames, "TransmogSweepRowMenu")
	end
	rowMenu.e = e
	rowMenu.title:SetText(e.name or "?")
	for _, b in ipairs(rowMenu.buttons) do b:SetText(b.labels[e.kind == "recipe" and 2 or e.kind == "pet" and 3 or 1]) end
	local x, y = GetCursorPosition()
	rowMenu:SetScale(ns.WinScale())
	local scale = rowMenu:GetEffectiveScale()
	rowMenu:ClearAllPoints()
	rowMenu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale - 10, y / scale + 10)
	rowMenu:Show()
end

-- The gallery's tiles: the Sets view always shows rows.
function ns.Tiles() return db.gallery and not Sets.on end

-- The first entry shown, kept inside the list. In the gallery it is always the first tile of a
-- row, so the tiles keep their columns while scrolling. how: "up" rounds up (to keep an entry in
-- sight), "near" to the nearest row (scroll bar), else down. Returns the offset and its maximum.
function ns.ClampOffset(o, how)
	local step = ns.Tiles() and ui and ui.galleryCols or 1
	local maxOffset = max(#view - rowsShown, 0)
	if step > 1 then maxOffset = math.ceil(maxOffset / step) * step end
	if how == "up" then
		o = math.ceil(o / step) * step
	else
		o = floor(o / step + (how == "near" and 0.5 or 0)) * step
	end
	return max(0, min(o, maxOffset)), maxOffset
end

local function UpdateScroll()
	local sb = ui.scrollBar
	local maxOffset
	offset, maxOffset = ns.ClampOffset(offset)
	sb.updating = true
	sb:SetValueStep(ns.Tiles() and ui.galleryCols or 1)
	sb:SetMinMaxValues(0, maxOffset)
	sb:SetValue(offset)
	sb.updating = false
	sb:SetShown(maxOffset > 0)
end

local function UpdateScanButton()
	local b = ui.scan
	if scan.active then
		b:SetText(L["Scanning …"])
		b:Disable()
	else
		b:SetText(L["Scan"])
		b:Enable()
	end
end

UpdateBuyButton = function()
	local b = ui.buy
	if buy.state == "ready" then
		b:SetText(L["Buy for %s"]:format(Money(buy.price)))
		b:Enable()
	elseif buy.state == "send" or buy.state == "wait" then
		b:SetText(L["Checking …"])
		b:Disable()
	elseif buy.state == "buying" then
		b:SetText(L["Buying …"])
		b:Disable()
	else
		b:SetText(selected and L["Check price"] or L["Start buying"])
		b:SetEnabled((selected ~= nil or #view > 0) and not (scan.active and scan.phase ~= "verify"))
	end
end

local HEADS = {
	mog = { name = L["Item"], price = L["Price"], vendor = L["Vendor"], de = L["Disenchant"], count = L["Auctions"], level = L["Level"], type = L["Type"], slot = L["Slot"] },
	recipe = { name = L["Recipe"], price = L["Price"], vendor = L["Vendor"], de = L["Disenchant"], count = L["Auctions"], level = L["Level"], type = L["Skill"], slot = L["Profession"] },
	pet = { name = L["Item"], price = L["Price"], vendor = L["Vendor"], de = L["Disenchant"], count = L["Auctions"], level = L["Level"], type = L["Type"], slot = L["Kind"] },
	alts = { name = L["Recipe"], price = L["Price"], vendor = L["Vendor"], de = L["Disenchant"], count = L["Auctions"], level = L["For"], type = L["Skill"], slot = L["Profession"] },
	set = { name = L["Set"], price = L["To complete"], vendor = "", de = "", count = L["Missing"], level = "", type = L["Auction house"], slot = L["Collected"] },
}

-- One row of the Sets view: a set (chevron, name, collected, missing, cost) or one of its pieces.
function Sets.DrawRow(row, x)
	local art = "Interface\\AddOns\\TransmogSweep\\Libs\\BencepoUI\\art\\"
	row.vendor:SetText("")
	row.de:SetText("")
	row.level:SetText("")
	if x.kind == "set" then
		local first = x.rows[1] and x.rows[1].piece
		row.icon:SetTexture(first and first.itemID and select(5, GetItemInfoInstant(first.itemID)) or 134400)
		local chevron = "|T" .. art .. (Sets.open[x.set.setID] and "chevron_down" or "chevron_right") .. ":12:12|t "
		local label = x.set.label and x.set.label ~= "" and (" |cffa38fb8" .. x.set.label .. "|r") or ""
		row.name:SetText(chevron .. (x.set.name or "?") .. label)
		ns.FitLine(row.name)
		-- still cut: without the "game set" note (the tooltip has it)
		if label ~= "" and row.name.IsTruncated and row.name:IsTruncated() then
			row.name:SetText(chevron .. (x.set.name or "?"))
		end
		row.name:SetTextColor(unpack(C.text))
		row.slot:SetText(("%d/%d"):format(x.have, x.total))
		row.type:SetText(x.onAH > 0 and L["%d on sale"]:format(x.onAH) or L["none on sale"])
		row.count:SetText(x.bought > 0 and (x.missing .. " |cffa38fb8+" .. x.bought .. " " .. L["bought"] .. "|r") or tostring(x.missing))
		row.price:SetText(x.cost > 0 and Money(x.cost) or "")
		row.sel:SetShown(false)
	else
		local piece, offer = x.piece, x.offer
		local itemID = offer and offer.id or piece.itemID
		local _, _, _, inv, icon = GetItemInfoInstant(itemID or 0)
		row.icon:SetTexture(offer and offer.icon or icon or 134400)
		if offer then
			ns.SetName(row.name, offer)
			row.name:SetText("      " .. row.name:GetText())
		else
			local name = itemID and GetItemInfo(itemID)
			if not name and itemID and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
			row.name:SetText("      " .. (name or "?"))
			row.name:SetTextColor(unpack(C.muted))
		end
		row.slot:SetText(inv and _G[inv] or "")
		row.type:SetText(x.bought and L["Bought"] or offer and L["On sale"] or L["Not on sale"])
		row.count:SetText(offer and tostring(offer.n or 1) or "")
		row.price:SetText(offer and Money(offer.price) or "")
		row.sel:SetShown(offer ~= nil and offer == selected)
	end
	row:Show()
end

-- The item's name in its quality colour, for a row or a tile.
function ns.SetName(fs, e)
	local q = e.quality
	if not q then
		q = select(3, GetItemInfo(e.id))
		e.quality = q
	end
	local qc = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
	fs:SetText(e.name or e.link or "?")
	if qc then fs:SetTextColor(qc.r, qc.g, qc.b) else fs:SetTextColor(1, 1, 1) end
end

ns.ROW_TEXTS = { "name", "price", "vendor", "de", "count", "type", "slot" }

local function RedrawRows()
	if not ui or not ui:IsShown() then return end
	UpdateScroll()
	if ui.tiles and ns.Tiles() then
		for _, row in ipairs(ui.rows) do row:Hide() end
		for i, t in ipairs(ui.tiles) do ns.DrawTile(t, i <= rowsShown and view[offset + i] or nil) end
		return
	elseif ui.tiles then
		for _, t in ipairs(ui.tiles) do t:Hide() end
	end
	for i, row in ipairs(ui.rows) do
		local e = i <= rowsShown and view[offset + i]
		row.e = e or nil
		if e and Sets.on then
			Sets.DrawRow(row, e)
		elseif e then
			row.icon:SetTexture(e.icon)
			ns.SetName(row.name, e)
			if e.kind == "pet" then
				row.slot:SetText(Pet.KIND_NAMES[e.petKind] or "")
				row.type:SetText(e.subName or "")
			elseif e.kind == "recipe" then
				row.slot:SetText(e.profName or "")
				local skill = e.rs and e.rs.skill
				-- all my characters: the dots say who can learn it, the skill stays plain
				row.type:SetText(skill and ((e.learnable or ui.altsOn) and tostring(skill) or ("|cffff4040" .. skill .. "|r")) or "")
			else
				row.slot:SetText(_G[e.inv] or "")
				row.type:SetText(e.subName or "")
			end
			row.level:SetText(not ui.altsOn and (e.req or 0) > 1 and e.req or "")
			local count = tostring(e.n or 1)
			if e.alts and e.alts > 0 then count = count .. " |cffa38fb8+" .. e.alts .. "|r" end
			row.count:SetText(count)
			row.price:SetText(Money(e.price))
			local sell = db.showVendor and VendorOf(e) or 0
			if sell > 0 then
				row.vendor:SetText(Money(sell))
				if sell > (e.price or 0) then row.vendor:SetTextColor(0.25, 1, 0.25) else row.vendor:SetTextColor(unpack(C.muted)) end
			else
				row.vendor:SetText("")
			end
			row.de:SetText(ui.deOn and ns.VF.DEText(e) or "")
			row.sel:SetShown(e == selected)
			row:Show()
		else
			row:Hide()
		end
		ns.AltView.DrawCell(row, e and ui.altsOn and not Sets.on and ns.AltView.of[e] or nil, ui.forRight)
		-- narrow columns (vendor and disenchant both on): a smaller font, never cut. Every row, the
		-- Sets view too: a row reused from there must get its own size back.
		if e then
			for _, key in ipairs(ns.ROW_TEXTS) do ns.FitLine(row[key]) end
		end
	end
end

local function RedrawChrome()
	local s = db.sort
	local sKey = s and s.key or (not s and "price")
	local sDesc = s and s.desc
	if Sets.on then sKey, sDesc = Sets.SortKey() end
	if sKey == "de" and not ui.deOn then sKey, sDesc = "price", false end
	local heads = HEADS[Sets.on and "set" or ui.altsOn and "alts" or mode]
	for key, h in pairs(ui.headers) do
		h.text = heads[key] or h.text
		h.label:SetTextColor(unpack(key == sKey and C.accent or C.gold))
		if key == sKey then
			local arrow = sDesc and "|TInterface\\Buttons\\Arrow-Down-Up:12:12:0:-2|t" or "|TInterface\\Buttons\\Arrow-Up-Up:12:12:0:2|t"
			h.label:SetText(h.text .. " " .. arrow)
		else
			h.label:SetText(h.text)
		end
	end
	local recipes = mode == "recipe"
	local pets = mode == "pet"
	if not dataAt and not scan.active then
		ui.info:SetText(ui.altsOn and L["No scan yet. Click Scan: it reads the recipes of your characters' professions only and takes a few seconds."]
			or store[mode].noScan)
	elseif dataAt and Sets.on then
		-- one line (the status line above it is the scan's): the long note on missing collection
		-- data is in the Sets button's tooltip
		ui.info:SetText(L["%d sets · %d items of gear in the scan · scanned %s"]:format(Sets.count, listed, Ago(dataAt))
			.. ns.VF.SourceText()
			.. (Sets.Loading() and (" · |cffa38fb8" .. L["reading the collection %d%%"]:format(Sets.Progress()) .. "|r")
				or Sets.partial and (" · |cffff8040" .. L["no collection data"] .. "|r")
				or ""))
	elseif dataAt then
		local missing = recipes and ns.AltView.NotScanned(store.recipe.subs)
		ui.info:SetText(store[mode].info:format(#view, listed, Ago(dataAt)) .. ns.VF.SourceText()
			.. (missing and (" · |cffff8040" .. L["Scan again for %s"]:format(missing) .. "|r") or ""))
	else
		ui.info:SetText("")
	end
	ns.FitLine(ui.info)
	ns.FitLine(ui.status)
	ui.empty:SetText(Sets.on and (Sets.Loading() and (L["Reading the collection for sets (%d%%) …"]:format(Sets.Progress())
				.. (dataAt and ("\n" .. L["Uses the appearance scan (%s): no new scan needed."]:format(Ago(dataAt))) or ""))
			or (#Sets.itemSets + #Sets.nameSets == 0 and not (Sets.stats and Sets.stats.apiUsed))
			and L["No item set and no name set found in the collection or the scan."]
			or L["No set with missing pieces on sale with these filters."])
		or recipes and L["No recipe left to learn with these filters."] or L["Nothing left to collect with these filters."])
	ui.empty:SetShown(dataAt ~= nil and #view == 0 and not scan.active)
	local slotText
	if recipes then
		slotText = ProfName(db.recipeProf)
	elseif pets then
		slotText = Pet.KIND_LABELS[db.petKind] or Pet.KINDS[1][2]
	else
		slotText = SLOT_NAMES[db.slot] or SLOTS[1][2]
	end
	ui.slot:SetText(slotText .. "  |cffa335eev|r")
	ui.color:SetText((COLOR_NAMES[db.color] or COLORS[1][2]) .. "  |cffa335eev|r")
	ui.unique:Sync()
	ui.class:Sync()
	ui.learnable:Sync()
	local sets = Sets.on
	local mog = mode == "mog" and not sets
	ui.unique:SetShown(mog)
	ui.class:SetShown(mog)
	ui.color:SetShown(mog and ns.english)
	ui.slot:SetShown(not sets)
	ui.learnable:SetShown(recipes)
	ui.altSwitch:SetShown(recipes)
	ui.altSwitch:Sync(db.recipeAlts, not scan.active and buy.state ~= "buying")
	ui.setAll:Sync()
	ui.setNoAH:Sync()
	ui.setAll:SetShown(sets)
	ui.setNoAH:SetShown(sets)
	ui.viewList:SetShown(not sets)
	ui.viewGallery:SetShown(not sets)
	-- the chosen list: tick and accent colour, like the switches
	local tick = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t "
	ui.modeMog:SetText((mog and tick or "") .. L["Appearances"])
	ui.modeRecipe:SetText((recipes and tick or "") .. L["Recipes"])
	ui.modePet:SetText((pets and tick or "") .. L["Collectibles"])
	ui.modeSet:SetText((sets and tick or "") .. L["Sets"])
	ui.modeMog:SetOn(mog)
	ui.modeRecipe:SetOn(recipes)
	ui.modePet:SetOn(pets)
	ui.modeSet:SetOn(sets)
	local locked = scan.active or buy.state == "buying"
	-- Appearances and Sets share the appearance scan: they switch during it
	local shared = mode == "mog" and buy.state ~= "buying"
	ui.modeMog:SetEnabled(not locked or mog or shared)
	ui.modeRecipe:SetEnabled(not locked or recipes)
	ui.modePet:SetEnabled(not locked or pets)
	ui.modeSet:SetEnabled(not locked or sets or shared)
	UpdateScanButton()
	UpdateBuyButton()
end

Redraw = function()
	if not ui or not ui:IsShown() then return end
	-- the disenchant column comes and goes with the list, the setting and VendorFloor
	local de = ns.VF.DEOn()
	-- and the "For" column with recipes for all characters
	local alts = mode == "recipe" and ns.AltView.On()
	if ui.deOn ~= de or ui.altsOn ~= alts then
		ui.deOn, ui.altsOn = de, alts
		if ui.tiles then ns.LayoutGallery() end
	end
	if dirty and not buy.state then BuildView() end
	if scrollTo and selected then
		-- keep the item being bought in sight
		scrollTo = false
		for i, e in ipairs(view) do
			if e == selected or (e.kind == "piece" and e.offer == selected) then
				if i <= offset then
					offset = ns.ClampOffset(i - 1)
				elseif i > offset + rowsShown then
					offset = ns.ClampOffset(i - rowsShown, "up")
				end
				break
			end
		end
	end
	RedrawRows()
	RedrawChrome()
end

local function Layout()
	local h = ui.list:GetHeight()
	rowsShown = max(3, min(MAX_ROWS, floor((h - 30) / ROW_HEIGHT)))
	if ui.tiles then ns.LayoutGallery() end
end

-- The four list buttons: "mog", "recipe", "pet" or "set" (the Sets view on the appearance scan).
function Sets.Pick(m)
	if buy.state == "buying" then return end
	if scan.active and not (mode == "mog" and (m == "mog" or m == "set")) then return end
	local want = m == "set"
	if want == Sets.on and mode == (want and "mog" or m) then return end
	SetMode(want and "mog" or m)
	if mode ~= (want and "mog" or m) then return end
	Sets.on, db.setsView = want, want
	wipe(buy)
	SyncTicker()
	selected = nil
	SetStatus("")
	Layout()
	Changed()
end

-- A click in the Sets view: a set opens or closes, a piece on sale is checked for buying.
function Sets.Click(row, x, button)
	if x.kind == "set" then
		if button == "RightButton" then return end
		local id = x.set.setID
		Sets.open[id] = not Sets.open[id] or nil
		BuildView()
		offset = ns.ClampOffset(offset)
		RedrawRows()
		return
	end
	local e = x.offer
	Sets.current = x.s
	if not e then
		if IsModifiedClick("DRESSUP") and x.piece.itemID then DressUpItemLink("item:" .. x.piece.itemID) end
		return
	end
	if button == "RightButton" then
		RowMenu(row, e)
	elseif IsAltKeyDown() then
		Diagnose(e)
	elseif IsModifiedClick("DRESSUP") then
		if e.link then DressUpItemLink(e.link) end
	elseif IsModifiedClick("CHATLINK") then
		if e.link then ChatEdit_InsertLink(e.link) end
	else
		Check(e)
	end
end

-- The tooltip of a Sets row: a set's progress, or the piece's item.
function Sets.Tip(row, x)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if x.kind == "set" then
		GameTooltip:AddLine((x.set.name or "?") .. (x.set.label and x.set.label ~= "" and (" (" .. x.set.label .. ")") or ""), 1, 1, 1)
		GameTooltip:AddLine(L["Collected: %d of %d"]:format(x.have, x.total), 0.8, 0.8, 0.8)
		GameTooltip:AddLine(L["Missing: %d, on sale: %d"]:format(x.missing, x.onAH), 0.8, 0.8, 0.8)
		if x.bought > 0 then GameTooltip:AddLine(L["Bought, not learned yet: %d"]:format(x.bought), 0.64, 0.56, 0.72) end
		if x.cost > 0 then GameTooltip:AddLine(L["To complete what is on sale: %s"]:format(Money(x.cost)), 1, 1, 1) end
		if x.set.game then
			GameTooltip:AddLine(L["The game's item set: its armour pieces (rings, trinkets and weapons are not counted)."], 0.8, 0.8, 0.8, true)
		elseif not Sets.IsGame(x.set) then
			GameTooltip:AddLine(L["Set by name: armour of one type whose names share this stem, a cloak of the same name joins."], 0.8, 0.8, 0.8, true)
		end
		if Sets.partial then GameTooltip:AddLine(L["No collection data: sets from the scanned items only, the missing count may be incomplete."], 1, 0.5, 0.25, true) end
		GameTooltip:AddLine(L["Click: show or hide the pieces"], 0.55, 0.59, 0.65)
	else
		local e = x.offer
		if e then
			GameTooltip:SetHyperlink(e.suffixLink or e.link)
		elseif x.piece.itemID then
			GameTooltip:SetItemByID(x.piece.itemID)
		end
		GameTooltip:AddLine(" ")
		if x.bought then
			GameTooltip:AddLine(L["Bought, not learned yet"], 0.64, 0.56, 0.72)
		elseif e then
			if e.id ~= x.piece.itemID then GameTooltip:AddLine(L["Another item with the same look"], 0.8, 0.8, 0.8) end
			GameTooltip:AddLine(L["Click: check price  ·  Ctrl+click: preview  ·  Alt+click: diagnosis  ·  Right-click: more"], 0.55, 0.59, 0.65)
		else
			GameTooltip:AddLine(L["Not on sale in the last scan"], 0.8, 0.8, 0.8)
		end
	end
	GameTooltip:Show()
end

local COLUMNS = {
	-- key, header, width with the vendor or disenchant column, width without them, justify,
	-- width with both (nil: as with one)
	{ "price", L["Price"], 120, 120, "RIGHT", 100 },
	{ "vendor", L["Vendor"], 100, 0, "RIGHT", 90 },
	{ "de", L["Disenchant"], 100, 0, "RIGHT", 96 },
	{ "count", L["Auctions"], 56, 64, "RIGHT", 52 },
	{ "level", L["Level"], 40, 40, "RIGHT", 34 },
	{ "type", L["Type"], 90, 100, "LEFT", 76 },
	{ "slot", L["Slot"], 90, 100, "LEFT", 70 },
}

-- Places the columns from the right; the vendor (setting) and disenchant columns are optional.
local function ApplyColumns()
	if not ui or not ui.rows then return end
	local vendor, de = db.showVendor and true or false, ns.VF.DEOn()
	local alts = mode == "recipe" and ns.AltView.On()
	if not vendor and db.sort and db.sort.key == "vendor" then db.sort = nil end
	local x = -22
	for _, c in ipairs(COLUMNS) do
		local key = c[1]
		local w = (vendor and de and c[6]) or ((vendor or de) and c[3]) or c[4]
		if (key == "vendor" and not vendor) or (key == "de" and not de) then w = 0 end
		-- recipes for all characters: narrower columns, "For" (centred) in the level column's place
		if alts and w > 0 then
			w = key == "level" and 112 or key == "slot" and 88 or key == "price" and 100 or key == "count" and 56 or w
		end
		-- recipes: the type column holds only the skill, vendor prices are small; the names get the room
		if mode == "recipe" and w > 0 then w = key == "type" and 40 or key == "vendor" and 72 or w end
		if key == "level" then ui.forRight = x + 18 end
		local shown = w > 0
		local h = ui.headers[key]
		h:SetShown(shown and not ns.Tiles()) -- the gallery has no column headers
		if shown then
			h:ClearAllPoints()
			h:SetWidth(w)
			h:SetPoint("TOPRIGHT", x, -4)
			if key == "level" then
				h.label:ClearAllPoints()
				h.label:SetPoint(alts and "CENTER" or "RIGHT")
			end
		end
		for _, row in ipairs(ui.rows) do
			local fs = row[key]
			fs:SetShown(shown)
			if shown then
				fs:ClearAllPoints()
				fs:SetWidth(w)
				fs:SetPoint("RIGHT", row, "RIGHT", x + 18, 0)
			end
		end
		if shown then x = x - w - 8 end
	end
	ui.headers.name:SetPoint("RIGHT", ui.list, "RIGHT", x, 0)
	for _, row in ipairs(ui.rows) do
		row.name:SetPoint("RIGHT", row, "RIGHT", x + 16, 0)
	end
end

-- Typing in the search and max gold boxes applies once it pauses for 0.18 s, with one timer per
-- box (no closure per keystroke).
local debounce = {}
function debounce.New(apply)
	local d = { due = 0, active = false }
	function d.Apply()
		d.due = 0
		apply()
	end
	function d.Fire()
		local left = d.due - GetTime()
		if left > 0.01 then
			C_Timer.After(left, d.Fire)
			return
		end
		d.active = false
		if d.due > 0 then d.Apply() end
	end
	-- the box's text changed: an empty box applies at once, the value already applied does nothing
	function d.Typed(text, same)
		if text == "" then return d.Apply() end
		if same then
			d.due = 0
			return
		end
		d.due = GetTime() + 0.18
		if not d.active then
			d.active = true
			C_Timer.After(0.18, d.Fire)
		end
	end
	return d
end
debounce.search = debounce.New(function()
	if not ui or not ui.search then return end
	local text = ui.search:GetText() or ""
	if text ~= db.search then
		db.search = text
		Changed()
	end
end)
debounce.max = debounce.New(function()
	if not ui or not ui.maxBox then return end
	local v = tonumber(ui.maxBox:GetText()) or 0
	if v ~= db.maxGold then
		db.maxGold = v
		Changed()
	end
end)

-- The menu look (every style but Blizzard's): the tab covers the auction house's frame with a
-- header of its own (logo, name, the three lists as a segmented control, settings and close as
-- round buttons), the search and filters in two rows under it.
function ns.ModernLook()
	local UI = _G.LibStub and _G.LibStub("BencepoUI-1.0", true)
	if not (UI and UI.RoundButton and UI.SkinAHTabs and UI.HeaderShade) then return end
	ui.T = { bg = C.bg, panel = C.panel, line = C.line, well = C.well, text = C.text, muted = C.muted, accent = C.accent }
	ui.art = UI:Art("TransmogSweep")
	ui:ClearAllPoints()
	ui:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPLEFT", 0, 0)
	ui:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", 0, 0)
	local edge = CreateFrame("Frame", nil, ui, "BackdropTemplate")
	edge:SetAllPoints()
	edge:SetFrameLevel(ui:GetFrameLevel())
	Flat(edge, { 0, 0, 0, 0 }, C.line)
	local HEAD = 56
	local head = CreateFrame("Frame", nil, ui)
	head:SetPoint("TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", -1, -1)
	head:SetHeight(HEAD - 1)
	-- the header moves the whole auction house (BencepoUI 28, one spot shared with other addons),
	-- right-click puts it back
	if UI.AHHandle then UI:AHHandle(head) end
	local shade = head:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	local hl = head:CreateTexture(nil, "ARTWORK")
	hl:SetColorTexture(C.line[1], C.line[2], C.line[3], 1)
	hl:SetHeight(1)
	hl:SetPoint("BOTTOMLEFT")
	hl:SetPoint("BOTTOMRIGHT")
	-- with a background colour of the player's own the header is near black behind the name and the
	-- buttons and fades into that colour below, without a line (UI:HeaderShade); without one the
	-- panel shade as before. Repainted at once when the look changes.
	local function own() return type(C.look) == "table" and type(C.look.bg) == "table" end
	UI:OnLook(shade, function()
		hl:SetShown(not own())
		shade:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], own() and 0 or 0.6)
	end)
	UI:HeaderShade(ui, C, { dark = HEAD - 1, soft = 40, inset = 1, sublevel = 1,
		alpha = function() return own() and 0.97 or 0 end })
	-- logo and name in the middle
	local name = head:CreateFontString(nil, "OVERLAY")
	UI:TitleFont(name, "TransmogSweep", 20, "GameFontNormalLarge")
	name:SetTextColor(C.text[1], C.text[2], C.text[3])
	name:SetText("TransmogSweep")
	name:SetPoint("CENTER", head, "CENTER", 23, 1)
	local logo = head:CreateTexture(nil, "ARTWORK")
	logo:SetTexture("Interface\\AddOns\\TransmogSweep\\Icons\\logo")
	logo:SetSize(36, 36)
	logo:SetPoint("RIGHT", name, "LEFT", -10, -1)
	local glow = UI:ArtTex(head, ui.art, "glow", "BACKGROUND", 90, { C.accent[1], C.accent[2], C.accent[3], 0.3 })
	glow:SetPoint("CENTER", logo, "CENTER")
	-- the auction house's own close button stays (in our look, UI:SkinCloseButton): closing the
	-- auction house from addon code taints the game's panels
	local gear = UI:RoundButton(ui, "gear", 28, L["Settings"], nil, function() ns.ToggleSettings() end)
	gear:SetPoint("RIGHT", head, "RIGHT", -48, 0)
	gear:SetFrameLevel(head:GetFrameLevel() + 5) -- above the header, which takes the mouse for dragging
	ui.gear:Hide()
	-- a row of controls centred in the window
	local function row(y)
		local r = CreateFrame("Frame", nil, ui)
		r:SetHeight(26)
		r:SetPoint("TOP", ui, "TOP", 0, -HEAD - y)
		return r
	end
	local function addIcon(b, icon)
		local fs = b:GetFontString()
		local ic = b:CreateTexture(nil, "ARTWORK")
		ic:SetTexture(ui.art .. icon)
		ic:SetSize(14, 14)
		fs:ClearAllPoints()
		fs:SetPoint("CENTER", 9, 0)
		ic:SetPoint("RIGHT", fs, "LEFT", -6, 0)
		local restyle = b.Restyle
		function b:Restyle()
			restyle(self)
			local c = self.on and C.accent or C.text
			ic:SetVertexColor(c[1], c[2], c[3], 1)
		end
		b:Restyle()
	end
	-- row 1: the four lists, in the look of the buttons under them
	local modes = row(10)
	local x = 0
	for _, m in ipairs({ { ui.modeMog, "shirt" }, { ui.modeRecipe, "book" }, { ui.modePet, "sparkle" }, { ui.modeSet, "layers" } }) do
		local b = m[1]
		b:ClearAllPoints()
		b:SetHeight(26)
		addIcon(b, m[2])
		b:SetWidth(math.max(120, math.ceil(b:GetFontString():GetStringWidth() + 48)))
		b:SetPoint("LEFT", modes, "LEFT", x, 0)
		x = x + b:GetWidth() + 8
	end
	modes:SetWidth(x - 8)
	-- row 2: Scan, search, slot, max gold
	local r2 = row(44)
	ui.scan:ClearAllPoints()
	ui.scan:SetPoint("LEFT", r2, "LEFT", 0, 0)
	do
		local fs = ui.scan:GetFontString()
		local ic = ui.scan:CreateTexture(nil, "ARTWORK")
		ic:SetTexture(ui.art .. "scan")
		ic:SetSize(14, 14)
		ic:SetVertexColor(1, 1, 1, 1)
		fs:ClearAllPoints()
		fs:SetPoint("CENTER", 9, 0)
		ic:SetPoint("RIGHT", fs, "LEFT", -6, 0)
	end
	local maxLabel = select(2, ui.maxBox:GetPoint(1))
	local w2 = ui.scan:GetWidth() + 14 + ui.search:GetWidth() + 10 + ui.slot:GetWidth() + 14
		+ (maxLabel and maxLabel.GetStringWidth and maxLabel:GetStringWidth() or 60) + 8 + ui.maxBox:GetWidth()
	r2:SetWidth(math.ceil(w2))
	-- row 3: the switches and the colour
	local r3 = row(76)
	ui.unique:ClearAllPoints()
	ui.unique:SetPoint("LEFT", r3, "LEFT", 0, 0)
	r3:SetWidth(ui.unique:GetWidth() + 8 + ui.class:GetWidth() + (ns.english and 8 + ui.color:GetWidth() or 0))
	-- recipes: "Learnable now" and the character switch, centred as a row of their own
	local r3r = row(76)
	r3r:SetWidth(ui.learnable:GetWidth() + 16 + ui.altSwitch:GetWidth())
	ui.learnable:ClearAllPoints()
	ui.learnable:SetPoint("LEFT", r3r, "LEFT", 0, 0)
	ui.altSwitch:ClearAllPoints()
	ui.altSwitch:SetPoint("LEFT", ui.learnable, "RIGHT", 16, 0)
	ui.list:ClearAllPoints()
	ui.list:SetPoint("TOPLEFT", 8, -HEAD - 108)
	ui.list:SetPoint("BOTTOMRIGHT", -8, BOTTOM)
	-- the auction house's portrait, frame edge and close button hidden while the tab shows,
	-- its tabs at the bottom in our look
	local function blizzParts()
		local a = AuctionHouseFrame
		-- the money at the bottom left shone through our footer
		return a and { a.PortraitContainer, a.portrait, a.PortraitFrame, a.NineSlice, a.TitleContainer,
			a.MoneyFrameBorder, a.MoneyFrameInset, a.MoneyFrame } or {}
	end
	ui:HookScript("OnShow", function()
		for _, p in pairs(blizzParts()) do
			if type(p) == "table" and p.SetAlpha then p:SetAlpha(0) end
		end
		UI:SkinAHTabs(ui.T, tabButton)
		UI:SkinCloseButton(AuctionHouseFrame.CloseButton or AuctionHouseFrameCloseButton, ui.T, ui.art)
	end)
	ui:HookScript("OnHide", function()
		for _, p in pairs(blizzParts()) do
			if type(p) == "table" and p.SetAlpha then p:SetAlpha(1) end
		end
		UI:UnskinAHTabs(tabButton)
		UI:UnskinCloseButton(AuctionHouseFrame and (AuctionHouseFrame.CloseButton or AuctionHouseFrameCloseButton))
	end)
end

local function BuildUI()
	if ui then return end
	ui = CreateFrame("Frame", "TransmogSweepFrame", AuctionHouseFrame)
	ui:Hide()
	ui:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPLEFT", 4, -24)
	ui:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", -4, 27)
	ui:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 5)
	ui:EnableMouse(true)
	-- colours taken from the window look are repainted at once when it changes (BencepoUI 24)
	local lib = _G.LibStub and _G.LibStub("BencepoUI-1.0", true)
	local function onLook(t, fn)
		if lib and lib.OnLook then lib:OnLook(t, fn) else fn(t) end
	end
	local bg = ui:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	onLook(bg, function()
		bg:SetColorTexture(1, 1, 1, 1)
		if db.style == "blizzard" then
			-- void: violet at the top, fading to black
			if not (CreateColor and pcall(bg.SetGradient, bg, "VERTICAL", CreateColor(0.02, 0.01, 0.03, 0.96), CreateColor(0.13, 0.05, 0.20, 0.96))) then
				bg:SetColorTexture(C.bg[1], C.bg[2], C.bg[3], 0.95)
			end
		else
			-- the menus' warm black, a breath of the purple at the top
			local top = { C.bg[1] * 0.7 + C.accent[1] * 0.12, C.bg[2] * 0.7 + C.accent[2] * 0.12, C.bg[3] * 0.7 + C.accent[3] * 0.12 }
			if not (CreateColor and pcall(bg.SetGradient, bg, "VERTICAL", CreateColor(C.bg[1], C.bg[2], C.bg[3], 0.97), CreateColor(top[1], top[2], top[3], 0.97))) then
				bg:SetColorTexture(C.bg[1], C.bg[2], C.bg[3], 0.97)
			end
		end
	end)

	-- top row: scan, search, slot, price limit, settings
	ui.scan = FlatButton(ui, 120, 24, true)
	ui.scan:SetPoint("TOPLEFT", 64, -8)
	ui.scan:SetScript("OnClick", StartScan)
	Tip(ui.scan, L["Scan"], L["Reads what this list needs from the auction house: weapons and armor (about a minute), recipes or collectibles (a few seconds). Can be repeated any time."])

	local search = CreateFrame("EditBox", nil, ui, "SearchBoxTemplate")
	search:SetSize(170, 22)
	Tip(search, L["Search"], L["Item names. Also finds a look through the names of all other items that share it."])
	search:SetPoint("LEFT", ui.scan, "RIGHT", 14, 0)
	search:SetAutoFocus(false)
	search:SetText(db.search or "")
	search:HookScript("OnEnterPressed", debounce.search.Apply)
	search:HookScript("OnTextChanged", function(self)
		local text = self:GetText() or ""
		debounce.search.Typed(text, text == db.search)
	end)
	ui.search = search

	ui.slot = FlatButton(ui, 150, 22)
	ui.slot:SetPoint("LEFT", search, "RIGHT", 10, 0)
	ui.slot:SetScript("OnClick", function(self) ShowSlotMenu(self) end)

	local maxLabel = ui:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	maxLabel:SetPoint("LEFT", ui.slot, "RIGHT", 14, 0)
	maxLabel:SetText(L["Max gold"])
	maxLabel:SetTextColor(unpack(C.muted))
	local maxBox = CreateFrame("EditBox", nil, ui, "InputBoxTemplate")
	maxBox:SetSize(56, 20)
	maxBox:SetPoint("LEFT", maxLabel, "RIGHT", 8, 0)
	maxBox:SetAutoFocus(false)
	maxBox:SetNumeric(true)
	maxBox:SetMaxLetters(6)
	maxBox:SetText((db.maxGold or 0) > 0 and tostring(db.maxGold) or "")
	maxBox:SetScript("OnEnterPressed", function(self)
		debounce.max.Apply()
		self:ClearFocus()
	end)
	maxBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	maxBox:HookScript("OnTextChanged", function(self)
		local text = self:GetText() or ""
		debounce.max.Typed(text, (tonumber(text) or 0) == db.maxGold)
	end)
	ui.maxBox = maxBox
	if db.style ~= "blizzard" then
		-- the two input fields as the menus' dark wells
		for _, box in ipairs({ search, maxBox }) do
			for _, k in ipairs({ "Left", "Middle", "Right", "Mid" }) do
				if box[k] and box[k].SetAlpha then box[k]:SetAlpha(0) end
			end
			local well = CreateFrame("Frame", nil, box, "BackdropTemplate")
			well:SetPoint("TOPLEFT", box == search and -2 or -6, 0)
			well:SetPoint("BOTTOMRIGHT", 0, 0)
			well:SetFrameLevel(math.max(box:GetFrameLevel() - 1, 0))
			Flat(well, C.well, C.line)
		end
	end
	Tip(maxBox, L["Max gold"], L["Hides items that cost more. Empty: no limit."])

	local gear = FlatButton(ui, 24, 24)
	gear:SetPoint("TOPRIGHT", -10, -8)
	local gi = gear:CreateTexture(nil, "ARTWORK")
	gi:SetSize(14, 14)
	gi:SetPoint("CENTER")
	if db.style == "blizzard" then
		gi:SetTexture("Interface\\Buttons\\UI-OptionsButton")
	else
		gi:SetTexture("Interface\\AddOns\\TransmogSweep\\Libs\\BencepoUI\\art\\gear")
		gi:SetVertexColor(C.muted[1], C.muted[2], C.muted[3])
		gear:HookScript("OnEnter", function() gi:SetVertexColor(C.accent[1], C.accent[2], C.accent[3]) end)
		gear:HookScript("OnLeave", function() gi:SetVertexColor(C.muted[1], C.muted[2], C.muted[3]) end)
	end
	gear:SetScript("OnClick", function() ns.ToggleSettings() end)
	ui.gear = gear
	Tip(gear, L["Settings"], nil)

	-- second row: the two main filters and the status line
	-- mode switch: appearances or recipes
	ui.modeMog = FlatButton(ui, 100, 22)
	ui.modeMog:SetPoint("TOPLEFT", 64, -40)
	ui.modeMog:SetText(L["Appearances"])
	ui.modeMog:SetScript("OnClick", function() Sets.Pick("mog") end)
	Tip(ui.modeMog, L["Appearances"], L["Transmog appearances you have not collected yet."])
	ui.modeRecipe = FlatButton(ui, 84, 22)
	ui.modeRecipe:SetPoint("LEFT", ui.modeMog, "RIGHT", 2, 0)
	ui.modeRecipe:SetText(L["Recipes"])
	ui.modeRecipe:SetScript("OnClick", function() Sets.Pick("recipe") end)
	Tip(ui.modeRecipe, L["Recipes"], L["Recipes for this character's professions it has not learned yet, cheapest first."])
	ui.modePet = FlatButton(ui, 112, 22)
	ui.modePet:SetPoint("LEFT", ui.modeRecipe, "RIGHT", 2, 0)
	ui.modePet:SetText(L["Collectibles"])
	ui.modePet:SetScript("OnClick", function() Sets.Pick("pet") end)
	Tip(ui.modePet, L["Collectibles"], L["Pets, mounts and toys your account has not collected yet, cheapest first."])
	-- Sets: in the Blizzard style the list row has no room left, so it sits at the end of the top
	-- row (the menu look puts it with the other three)
	ui.modeSet = FlatButton(ui, 64, 22)
	ui.modeSet:SetText(L["Sets"])
	ui.modeSet:SetScript("OnClick", function() Sets.Pick("set") end)
	ui.modeSet:SetPoint("LEFT", ui.maxBox, "RIGHT", 14, 0)
	local setsTip = L["Transmog sets: how many pieces you have, which are missing, which of those are on sale and what completing the set costs. Uses the Appearances scan."]
	if not ns.english then setsTip = setsTip .. "\n\n" .. L["Sets by name and the colour filter need an English game client."] end
	Tip(ui.modeSet, L["Sets"], setsTip)

	ui.unique = FlatToggle(ui, L["Unique appearances"], 150, function() return db.unique end,
		function(v) db.unique = v end,
		L["One row per look: many items share an appearance. Shows the cheapest item for each look you do not have, and hides looks you already know through another item. Off: every item whose own appearance source you lack (completionist)."])
	ui.unique:SetPoint("LEFT", ui.modePet, "RIGHT", 8, 0)
	ui.learnable = FlatToggle(ui, L["Learnable now"], 150, function() return db.learnableOnly end,
		function(v) db.learnableOnly = v end,
		L["Only recipes your character can learn right now: skill, level and other requirements met. Off: also recipes for later, their required skill shown in red."]
			.. "\n\n" .. L["With all my characters: only recipes one of them can learn right now."])
	ui.learnable:SetPoint("LEFT", ui.modePet, "RIGHT", 8, 0)
	ui.altSwitch = ns.AltView.Switch(ui, ns.SetRecipeAlts)
	ui.altSwitch:SetPoint("LEFT", ui.learnable, "RIGHT", 8, 0)
	ui.class = FlatToggle(ui, L["Usable by my class"], 140, function() return db.classOnly end,
		function(v) db.classOnly = v end,
		L["Only armor types and weapons your class can wear. Warriors, paladins, hunters and shamans keep both armor types of their level range. Off: everything, e.g. to collect for your alts."])
	ui.class:SetPoint("LEFT", ui.unique, "RIGHT", 8, 0)
	ui.setAll = FlatToggle(ui, L["All classes"], 110, function() return db.setsAllClasses end,
		function(v) db.setsAllClasses = v end, L["Also the sets of other classes. Off: only sets your class can wear."])
	ui.setAll:SetPoint("LEFT", ui.unique, "LEFT", 0, 0)
	ui.setNoAH = FlatToggle(ui, L["Also with nothing on sale"], 190, function() return db.setsNoAH end,
		function(v) db.setsNoAH = v end, L["Also sets none of whose missing pieces is on the auction house in the last scan."])
	ui.setNoAH:SetPoint("LEFT", ui.setAll, "RIGHT", 8, 0)
	ui.status = ui:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	ui.color = FlatButton(ui, 110, 22)
	ui.color:SetPoint("LEFT", ui.class, "RIGHT", 8, 0)
	ui.color:SetScript("OnClick", function(self)
		ShowPick(self, COLORS, db.color or "any", function(key)
			db.color = key
			Changed()
		end)
	end)
	Tip(ui.color, L["Colour"], L["Looks whose item names suggest a colour, e.g. Crimson, Ebon or Azure. The names of all items with the same look count. WoW gives addons no colour data, so this is a good guess, not exact."])
	ui.status:SetJustifyH("LEFT")
	ui.status:SetWordWrap(false)
	ui.status:SetTextColor(unpack(C.muted))
	ui.status:SetText(statusText)

	-- the list
	local list = CreateFrame("Frame", nil, ui, "BackdropTemplate")
	list:SetPoint("TOPLEFT", 8, -74)
	list:SetPoint("BOTTOMRIGHT", -8, BOTTOM)
	Flat(list, C.well, C.line)
	ui.list = list

	ui.headers = {}
	local function Header(key, text, anchor)
		local h = CreateFrame("Button", nil, list)
		h:SetHeight(20)
		anchor(h)
		h.label = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		h.label:SetAllPoints()
		h.label:SetText(text)
		h.text = text
		h:SetScript("OnClick", function()
			if Sets.on then
				-- Vendor and Level are empty in the Sets view
				if not Sets.SORT_SAVE[key] then return end
				local cur = Sets.SortKey()
				if cur == key then
					db.setDesc = not db.setDesc
				else
					db.setSort, db.setDesc = Sets.SORT_SAVE[key], key == "slot" or key == "type"
				end
				return Changed()
			end
			local s = db.sort or {}
			if s.key == key then
				s.desc = not s.desc
			else
				db.sort = { key = key, desc = key == "count" or key == "level" and not ui.altsOn or key == "vendor" or key == "de" }
			end
			Changed()
		end)
		ui.headers[key] = h
		return h
	end
	local nameHead = Header("name", L["Item"], function(h)
		h:SetPoint("TOPLEFT", 32, -4)
		h:SetPoint("RIGHT", list, "RIGHT", -486, 0)
	end)
	nameHead.label:SetJustifyH("LEFT")
	for _, c in ipairs(COLUMNS) do
		local h = Header(c[1], c[2], function(h)
			h:SetWidth(c[3])
		end)
		h.label:SetJustifyH(c[5])
		if c[5] == "RIGHT" then
			-- one line, into the gap on the left when the sort arrow needs more than a narrow column
			h.label:ClearAllPoints()
			h.label:SetPoint("RIGHT")
			h.label:SetWordWrap(false)
		end
	end
	local sep = list:CreateTexture(nil, "ARTWORK")
	sep:SetColorTexture(C.line[1], C.line[2], C.line[3], 0.6)
	sep:SetHeight(1)
	sep:SetPoint("TOPLEFT", 6, -25)
	sep:SetPoint("TOPRIGHT", -6, -25)

	ui.rows = {}
	for i = 1, MAX_ROWS do
		local row = CreateFrame("Button", nil, list)
		row:SetHeight(ROW_HEIGHT)
		row:SetPoint("TOPLEFT", 4, -28 - (i - 1) * ROW_HEIGHT)
		row:SetPoint("RIGHT", list, "RIGHT", -18, 0)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		local hl = row:CreateTexture(nil, "BACKGROUND")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.05)
		hl:Hide()
		row.hl = hl
		row.sel = row:CreateTexture(nil, "BACKGROUND", nil, 1)
		row.sel:SetAllPoints()
		row.sel:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.18)
		row.sel:Hide()
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(18, 18)
		row.icon:SetPoint("LEFT", 6, 0)
		row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.name:SetPoint("LEFT", 28, 0)
		row.name:SetPoint("RIGHT", row, "RIGHT", -470, 0)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		for _, c in ipairs(COLUMNS) do
			local fs = row:CreateFontString(nil, "OVERLAY", c[1] == "price" and "GameFontHighlight" or "GameFontHighlightSmall")
			fs:SetJustifyH(c[5])
			fs:SetWordWrap(false)
			if c[1] ~= "price" then fs:SetTextColor(unpack(C.muted)) end
			row[c[1]] = fs
		end
		-- also the gallery tiles' OnEnter: they have no hl
		row:SetScript("OnEnter", function(self)
			if self.hl then self.hl:Show() end
			local e = self.e
			if not e then return end
			if Sets.on then return Sets.Tip(self, e) end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			-- random suffix items with their suffix: the plain item can lack the collection line
			if e.suffixLink or e.link then
				GameTooltip:SetHyperlink(e.suffixLink or e.link)
			else
				GameTooltip:SetItemByID(e.id)
			end
			GameTooltip:AddLine(" ")
			if e.kind == "pet" then
				GameTooltip:AddLine(e.petKind == "mount" and L["Mount not collected"] or e.petKind == "toy" and L["Toy not collected"]
					or L["Pet not collected"], 0.80, 0.50, 1)
			elseif e.kind == "recipe" and ui.altsOn then
				ns.AltView.Tooltip(GameTooltip, ns.AltView.of[e])
				GameTooltip:AddLine(" ")
			elseif e.kind == "recipe" then
				GameTooltip:AddLine(L["Recipe not learned"], 0.80, 0.50, 1)
				if not e.learnable then GameTooltip:AddLine(L["You cannot learn it yet."], 1, 0.25, 0.25) end
			else
				GameTooltip:AddLine(L["Appearance not collected"], 0.80, 0.50, 1)
			end
			local sell = db.showVendor and VendorOf(e) or 0
			if sell > 0 then
				local diff = sell - (e.price or 0)
				if diff > 0 then
					GameTooltip:AddLine(L["Vendor pays %s: %s profit"]:format(Money(sell), Money(diff)), 0.25, 1, 0.25)
				else
					GameTooltip:AddLine(L["Vendor pays %s"]:format(Money(sell)), 0.8, 0.8, 0.8)
				end
			end
			if e.alts and e.alts > 0 then
				GameTooltip:AddLine(L["%d more listed items have this look."]:format(e.alts), 0.8, 0.8, 0.8)
			end
			GameTooltip:AddLine(L["Click: check price  ·  Ctrl+click: preview  ·  Alt+click: diagnosis  ·  Right-click: more"], 0.55, 0.59, 0.65)
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function(self)
			self.hl:Hide()
			GameTooltip:Hide()
		end)
		row:SetScript("OnClick", function(self, button)
			local e = self.e
			if not e then return end
			if Sets.on then return Sets.Click(self, e, button) end
			if button == "RightButton" then
				RowMenu(self, e)
			elseif IsAltKeyDown() then
				Diagnose(e)
			elseif IsModifiedClick("DRESSUP") then
				if e.link then DressUpItemLink(e.link) end
			elseif IsModifiedClick("CHATLINK") then
				if e.link then ChatEdit_InsertLink(e.link) end
			else
				Check(e)
			end
		end)
		ui.rows[i] = row
	end
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", function(_, delta)
		local step = ns.Tiles() and ui.galleryCols or 3
		local nextOffset = ns.ClampOffset(offset - delta * step)
		if nextOffset == offset then return end
		offset = nextOffset
		RedrawRows()
	end)

	local sb = CreateFrame("Slider", nil, list)
	sb:SetOrientation("VERTICAL")
	sb:SetWidth(8)
	sb:SetPoint("TOPRIGHT", -5, -30)
	sb:SetPoint("BOTTOMRIGHT", -5, 6)
	sb:SetValueStep(1)
	sb:SetObeyStepOnDrag(true)
	local track = sb:CreateTexture(nil, "BACKGROUND")
	track:SetAllPoints()
	onLook(track, function() track:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], 0.8) end)
	local thumb = sb:CreateTexture(nil, "OVERLAY")
	thumb:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.8)
	thumb:SetSize(8, 36)
	sb:SetThumbTexture(thumb)
	sb:SetScript("OnValueChanged", function(self, value)
		if self.updating then return end
		local nextOffset = ns.ClampOffset(value, "near")
		if nextOffset == offset then return end
		offset = nextOffset
		RedrawRows()
	end)
	ui.scrollBar = sb

	ui.empty = list:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	ui.empty:SetPoint("CENTER")
	ui.empty:SetTextColor(unpack(C.muted))
	ui.empty:SetText(L["Nothing left to collect with these filters."])

	-- bottom: info and the buy button
	ui.buy = FlatButton(ui, 200, 26, true)
	ui.buy:SetPoint("BOTTOMRIGHT", -14, 8) -- clear of the resize grip
	ui.buy:SetScript("OnClick", Action)
	Tip(ui.buy, L["Buy"], L["Starts at the top of the list. Each click checks the next item's price or buys it; after a purchase the next item is checked by itself, so you just keep clicking."])
	ui.info = ui:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	ui.info:SetPoint("BOTTOMLEFT", 12, 9)
	ui.info:SetPoint("RIGHT", ui.buy, "LEFT", -12, 0)
	ui.status:SetPoint("BOTTOMLEFT", 12, 25)
	ui.status:SetPoint("RIGHT", ui.buy, "LEFT", -12, 0)
	ui.status:SetTextColor(unpack(C.text))
	ui.info:SetJustifyH("LEFT")
	-- one line each, so the info never grows up into the status line (ns.FitLine keeps both whole)
	ui.info:SetWordWrap(false)
	ui.info:SetTextColor(unpack(C.muted))

	-- the gallery: large icons with name and price; the rows' tooltip and clicks
	ui.tiles = {}
	for i = 1, 60 do
		local t = CreateFrame("Button", nil, list, "BackdropTemplate")
		t:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		Flat(t, C.panel, C.line)
		-- icon, up to two lines of name and one line of price; sizes follow the tile height (ns.LayoutGallery)
		t.icon = t:CreateTexture(nil, "ARTWORK")
		t.icon:SetSize(30, 30)
		t.icon:SetPoint("TOP", 0, -3)
		t.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		t.price = t:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		t.price:SetPoint("BOTTOMLEFT", 2, 3)
		t.price:SetPoint("BOTTOMRIGHT", -2, 3)
		t.price:SetWordWrap(false)
		-- the disenchant value, under the price (ns.LayoutGallery moves the price up for it)
		t.de = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		t.de:SetPoint("BOTTOMLEFT", 2, 3)
		t.de:SetPoint("BOTTOMRIGHT", -2, 3)
		t.de:SetWordWrap(false)
		t.name = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		t.name:SetPoint("TOP", t.icon, "BOTTOM", 0, -1)
		t.name:SetPoint("LEFT", 3, 0)
		t.name:SetPoint("RIGHT", -3, 0)
		t.name:SetPoint("BOTTOM", t.price, "TOP", 0, 1)
		t.name:SetJustifyV("MIDDLE")
		t.name:SetWordWrap(true)
		t:SetScript("OnEnter", ui.rows[1]:GetScript("OnEnter"))
		t:SetScript("OnLeave", function() GameTooltip:Hide() end)
		t:SetScript("OnClick", ui.rows[1]:GetScript("OnClick"))
		t:HookScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(C.accent)) end)
		t:HookScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(self.e and self.e == selected and C.accent or C.line)) end)
		t:Hide()
		ui.tiles[i] = t
	end
	function ns.DrawTile(t, e)
		t.e = e
		local who = e and ui.altsOn and ns.AltView.of[e] or nil
		ns.AltView.DrawTile(t, who)
		if not e then t:Hide() return end
		t.icon:SetTexture(e.icon)
		-- at most two lines of name; a longer name takes the smaller font first, and is never cut:
		-- only if two small lines are still not enough may it use a third
		local tiny = Global("GameFontHighlightExtraSmall") or Global("SystemFont_Tiny")
		local size = t.iconSize or 30
		t.icon:SetSize(size, size)
		t.name:SetFontObject("GameFontHighlightSmall")
		t.name:SetMaxLines(2)
		ns.SetName(t.name, e)
		if tiny and t.name:IsTruncated() then
			t.name:SetFontObject(tiny)
			ns.SetName(t.name, e)
			if t.name:IsTruncated() then
				-- the third small line takes its room from the icon
				-- (with dots in the corner the name must stay below them)
				size = max(who and 18 or 14, size - 12)
				t.icon:SetSize(size, size)
				t.name:SetMaxLines(3)
				ns.SetName(t.name, e)
			end
		end
		-- the price stays on one line
		t.price:SetFontObject("GameFontHighlight")
		t.price:SetText(Money(e.price))
		if t.price:IsTruncated() then t.price:SetFontObject("GameFontHighlightSmall") end
		local de = ui.deOn and ns.VF.DEText(e) or ""
		t.de:SetText(de ~= "" and (ns.VF.ICON .. de) or "")
		ns.FitLine(t.de)
		Flat(t, e == selected and C.accentDim or C.panel, e == selected and C.accent or C.line)
		t:Show()
	end
	function ns.LayoutGallery()
		local on = ns.Tiles() and true or false
		for _, h in pairs(ui.headers) do h:SetShown(not on) end
		if ui.headSep then ui.headSep:SetShown(not on) end
		if not on then ApplyColumns() return end
		-- four rows fill the list: tile height = (list height - 3 gaps) / 4; a very low window shows fewer
		local deLine = ns.VF.DEOn() and 13 or 0 -- a second line for the disenchant value
		local TW, GAP, ROWS, MIN_TH = 112, 4, 4, 58 + deLine
		local w, h = ui.list:GetWidth() - 24, ui.list:GetHeight() - 16
		local cols = max(1, floor((w + GAP) / (TW + GAP)))
		local tileRows = ROWS
		while tileRows > 1 and floor((h - (tileRows - 1) * GAP) / tileRows) < MIN_TH do tileRows = tileRows - 1 end
		local TH = max(MIN_TH, floor((h - (tileRows - 1) * GAP) / tileRows))
		-- the icon gives way first, so that two lines of name and the price always fit
		local iconSize = max(18, min(32, TH - 3 - 1 - 24 - 1 - 14 - 3 - deLine))
		cols = min(cols, #ui.tiles)
		tileRows = min(tileRows, floor(#ui.tiles / cols))
		ui.galleryCols = cols
		rowsShown = cols * tileRows
		local tw = floor((w - (cols - 1) * GAP) / cols)
		for i, t in ipairs(ui.tiles) do
			local c, r = (i - 1) % cols, floor((i - 1) / cols)
			t:ClearAllPoints()
			t:SetSize(tw, TH)
			t.iconSize = iconSize
			t.icon:SetSize(iconSize, iconSize)
			t.price:ClearAllPoints()
			t.price:SetPoint("BOTTOMLEFT", 2, 3 + deLine)
			t.price:SetPoint("BOTTOMRIGHT", -2, 3 + deLine)
			t.de:SetShown(deLine > 0)
			t:SetPoint("TOPLEFT", 8 + c * (tw + GAP), -8 - r * (TH + GAP))
			if i > rowsShown then t:Hide() end
		end
	end
	ui.headSep = sep

	-- list or gallery
	-- list or gallery: two symbols, the name on hover
	ui.viewList = FlatButton(ui, 30, 26)
	ui.viewGallery = FlatButton(ui, 30, 26)
	for _, v in ipairs({ { ui.viewList, "list", L["List"] }, { ui.viewGallery, "grid", L["Gallery"] } }) do
		local ic = v[1]:CreateTexture(nil, "ARTWORK")
		ic:SetTexture("Interface\\AddOns\\TransmogSweep\\Libs\\BencepoUI\\art\\" .. v[2])
		ic:SetSize(16, 16)
		ic:SetPoint("CENTER")
		v[1].ic = ic
		Tip(v[1], v[3], nil)
	end
	ui.viewGallery:SetPoint("RIGHT", ui.buy, "LEFT", -12, 0)
	ui.viewList:SetPoint("RIGHT", ui.viewGallery, "LEFT", -2, 0)
	ui.info:SetPoint("RIGHT", ui.viewList, "LEFT", -12, 0)
	ui.status:SetPoint("RIGHT", ui.viewList, "LEFT", -12, 0)
	local function ShowView()
		ui.viewList:SetOn(not db.gallery)
		ui.viewGallery:SetOn(db.gallery and true or false)
		for _, b in ipairs({ ui.viewList, ui.viewGallery }) do
			local c = b.on and C.accent or C.muted
			b.ic:SetVertexColor(c[1], c[2], c[3], 1)
		end
	end
	ui.viewList:SetScript("OnClick", function() db.gallery = false offset = 0 ShowView() Layout() Redraw() end)
	ui.viewGallery:SetScript("OnClick", function() db.gallery = true offset = 0 ShowView() Layout() Redraw() end)
	ShowView()

	ApplyColumns()
	ui:SetScript("OnShow", function()
		Layout()
		Redraw()
	end)
	ui:SetScript("OnHide", function()
		if pick then pick:Hide() end
		if rowMenu then rowMenu:Hide() end
	end)
	ui:SetScript("OnSizeChanged", function()
		Layout()
		Redraw()
	end)
	if db.style ~= "blizzard" then ns.ModernLook() end
	-- the grip at the bottom right: the auction house's size, shared with VendorFloor (BencepoUI 37)
	if lib and lib.AHGrip then ui.grip = lib:AHGrip(ui, C.accent, L["Drag to resize, double-click to reset"]) end
end

local function CreateTab()
	local lib = _G.LibStub and _G.LibStub("LibAHTab-1-0", true)
	if not lib or not AuctionHouseFrame then return end
	BuildUI()
	if not tabButton then
		if not lib:DoesIDExist("TransmogSweep") then lib:CreateTab("TransmogSweep", ui, "TransmogSweep", "TransmogSweep") end
		tabButton = lib:GetButton("TransmogSweep")
		if tabButton then tabButton:HookScript("OnShow", SizeTab) end
	end
	SizeTab()
end

---------------------------------------------------------------------------
-- Set complete: a toast (BencepoUI) when a learned appearance completes a set, once per set.
-- db.setsDone[key] = time() the set was first seen complete. A set found complete without a
-- look learned this session is only marked, so the first run (and sets finished while the list
-- was not read) brings no backlog. Sets.bySource / Sets.byVisual (built with the set list) give
-- the sets of a learned look, so only those are checked. Nothing runs on combat events; a toast
-- due in combat waits for PLAYER_REGEN_ENABLED (registered only while one waits).
---------------------------------------------------------------------------
Sets.learned, Sets.fresh, Sets.bySource, Sets.byVisual, Sets.apiSets, Sets.toastWait = {}, {}, {}, {}, {}, {}
Sets.newLook, Sets.toasted = {}, {} -- looks first learned this session; set keys toasted this session
Sets.direct = {} -- source -> true once Sets.Direct judged it, or the tries while its item loads

-- Which sets hold each source and look: item sets, name sets and the game's sets (when used).
function Sets.MapBuild()
	local bs, bv = Sets.bySource, Sets.byVisual
	wipe(bs)
	wipe(bv)
	local function Add(t, k, set)
		if not k then return end
		local list = t[k]
		if not list then
			list = {}
			t[k] = list
		end
		if list[#list] ~= set then list[#list + 1] = set end
	end
	local function Each(set)
		Sets.Breathe()
		for _, p in ipairs(Sets.pieces[set.setID] or Sets.none) do
			Add(bs, p.source, set)
			Add(bv, p.visual, set)
			for _, a in ipairs(p.alts or Sets.none) do
				Add(bs, a.source, set)
				Add(bv, a.visual, set)
			end
		end
	end
	for _, set in ipairs(Sets.itemSets) do Each(set) end
	for _, set in ipairs(Sets.nameSets) do Each(set) end
	local api = Sets.apiSets
	wipe(api)
	local all = Sets.List()
	for _, set in ipairs(all or Sets.none) do
		Sets.Breathe()
		if Sets.Pieces(set.setID) then api[#api + 1] = set end
	end
	if #api >= Sets.MIN_API then
		for _, set in ipairs(api) do Each(set) end
	else
		wipe(api)
	end
	Sets.mapped = true
end

-- Every piece of the set collected? Also the number of pieces.
function Sets.Complete(set)
	local pieces = Sets.Pieces(set.setID)
	if not pieces or not pieces[2] then return false end
	for _, p in ipairs(pieces) do
		if not (Sets.PieceKnown(p) or Sets.PieceLearned(p)) then return false end
	end
	return true, #pieces
end

-- A piece of the set (or one of its alts) learned this session? Returns its item ID.
function Sets.LearnedPiece(set)
	local learned = Sets.learned
	for _, p in ipairs(Sets.Pieces(set.setID) or Sets.none) do
		if learned[p.source] or (p.visual and learned["v" .. p.visual]) then return p.itemID or true end
		for _, a in ipairs(p.alts or Sets.none) do
			if learned[a.source] or (a.visual and learned["v" .. a.visual]) then return a.itemID or true end
		end
	end
	return nil
end

-- Was this look missing until source was learned just now? Asked at the event, before the caches of
-- the collection are emptied: no other item with the look is collected.
function Sets.IsNewLook(source, visual)
	if not visual then return true end
	if Sets.newLook["v" .. visual] or known.vis[visual] == false then return true end
	local okI, si = pcall(TC.GetSourceInfo, source)
	local itemID = okI and type(si) == "table" and si.itemID
	local ok, list = pcall(TC.GetAllAppearanceSources, visual)
	for _, other in ipairs(ok and type(list) == "table" and list or Sets.none) do
		if other ~= source and SourceKnown(other) then
			local okO, oi = pcall(TC.GetSourceInfo, other)
			if okO and type(oi) == "table" and oi.itemID ~= itemID then return false end
		end
	end
	return true
end

-- Was the piece collected before the looks learned this session?
function Sets.PieceBefore(p)
	local new = Sets.newLook
	if not (new[p.source] or (p.visual and new["v" .. p.visual])) and Sets.PieceKnown({ source = p.source, visual = p.visual }) then
		return true
	end
	for _, a in ipairs(p.alts or Sets.none) do
		if Sets.PieceBefore(a) then return true end
	end
	return false
end

-- Is the mark of a complete set right? One from before this session is wrong when a piece was still
-- missing until a look learned now (Dec 28: marks from half-read lists kept the toast away).
function Sets.MarkHolds(key, pieces)
	if not db.setsDone[key] then return false end
	if Sets.toasted[key] or not next(Sets.newLook) then return true end
	for _, p in ipairs(pieces) do
		if not Sets.PieceBefore(p) then return false end
	end
	return true
end

-- One set: newly complete is marked; with a look learned this session it also toasts. A mark on a
-- set that lacks a piece is wrong (it would keep the toast away for good) and goes.
function Sets.CheckOne(set)
	local key = tostring(set.setID)
	local ok, n = Sets.Complete(set)
	if not ok then
		if db.setsDone[key] and Sets.Pieces(set.setID) then db.setsDone[key] = nil end
		return
	end
	if Sets.MarkHolds(key, Sets.Pieces(set.setID)) then return end
	db.setsDone[key] = time()
	local item = Sets.LearnedPiece(set)
	if item then
		Sets.toasted[key] = true Sets.Announce(set, n, type(item) == "number" and item or nil)
	end
end

-- All sets of the list: the first run marks those already complete (no toast without a look
-- learned this session).
function Sets.Sweep()
	Sets.needSweep = false
	if not db then return end
	for _, list in ipairs({ Sets.itemSets, Sets.nameSets, Sets.apiSets }) do
		for _, set in ipairs(list) do
			Sets.Breathe()
			Sets.CheckOne(set)
		end
	end
end

-- After the collection was read: the set list brought up to date and judged once, over several
-- frames (Sets.Run). false: still at it, Sets.Learned follows when it is done.
function Sets.Settle()
	if Sets.load.state ~= "done" or Sets.Loading() then return true end
	if not Sets.job then
		if Sets.groupDirty or not Sets.mapped then
			Sets.job = coroutine.create(Sets.Group)
		elseif Sets.needSweep then
			Sets.job = coroutine.create(Sets.Sweep)
		else
			return true
		end
	end
	-- done, and nothing joined the list meanwhile?
	if Sets.Run(debugprofilestop() + Sets.BUDGET) and not Sets.groupDirty then return true end
	if not Sets.settling then
		Sets.settling = true
		C_Timer.After(0, Sets.SettleNext)
	end
	return false
end

function Sets.SettleNext()
	Sets.settling = nil
	if Sets.Settle() then Sets.Learned() end
end

-- TRANSMOG_COLLECTION_SOURCE_ADDED: noted, checked a second later (several at once: one check).
function Sets.Learn(source, visual)
	if Sets.IsNewLook(source, visual) then
		Sets.newLook[source] = true
		if visual then Sets.newLook["v" .. visual] = true end
	end
	Sets.learned[source] = true
	if visual then Sets.learned["v" .. visual] = true end
	Sets.fresh[source] = visual or false
	Sets.Trace("SOURCE_ADDED %s (look %s, %s)", tostring(source), tostring(visual),
		Sets.newLook[source] and "new" or "known before")
	if Sets.learnTimer then return end
	Sets.learnTimer = true
	C_Timer.After(0.3, Sets.Learned)
end

-- Checks the sets of the looks learned since the last check. The first time in a session it
-- starts reading the collection (in the background); the check follows when that is done.
function Sets.Learned()
	Sets.learnTimer = nil
	if not db or not next(Sets.fresh) then return end
	Sets.Trace("Learned: list %s%s, whole read before: %s", tostring(Sets.load.state),
		Sets.Loading() and " (reading)" or "", db[Sets.readKey] and "yes" or "no")
	if InCombatLockdown() then
		Sets.Trace("Learned: in combat, waits")
		Sets.WaitCombat()
		return
	end
	local ld = Sets.load
	if not ld.state then Sets.Load() end
	if ld.state == "none" then
		-- no collection data on this client: no set list to judge
		wipe(Sets.fresh)
		wipe(Sets.direct)
		return
	end
	-- right away: the sets of the learned item, from the cache, without waiting for the whole list
	local again = false
	for source in pairs(Sets.fresh) do
		local tries = Sets.direct[source]
		if tries ~= true then
			tries = (tries or 0) + 1
			if Sets.Direct(source) or tries >= 6 then Sets.direct[source] = true
			else
				Sets.direct[source] = tries
				again = true
			end
		end
	end
	if again and not Sets.learnTimer then
		-- the item's name is still loading
		Sets.learnTimer = true
		C_Timer.After(0.5, Sets.Learned)
	end
	if Sets.Loading() then return end
	-- the learned items (and the other items of their looks) join the list if it lacks them
	for source, visual in pairs(Sets.fresh) do
		if visual then Sets.AddVisual(visual) end
		local ok, info = pcall(TC.GetSourceInfo, source)
		if ok and type(info) == "table" and info.itemID then Sets.AddItem(info.itemID, source, info.visualID or visual or nil) end
	end
	Sets.Kick()
	if Sets.Loading() then return end
	if not Sets.Settle() then return end
	for source, visual in pairs(Sets.fresh) do
		for _, set in ipairs(Sets.bySource[source] or Sets.none) do Sets.CheckOne(set) end
		for _, set in ipairs(visual and Sets.byVisual[visual] or Sets.none) do Sets.CheckOne(set) end
	end
	wipe(Sets.fresh)
	wipe(Sets.direct)
end

-- A piece (or one of its alts) whose look was learned this session (TRANSMOG_COLLECTION_SOURCE_ADDED).
function Sets.PieceLearned(p)
	local learned = Sets.learned
	if learned[p.source] or (p.visual and learned["v" .. p.visual]) then return true end
	for _, a in ipairs(p.alts or Sets.none) do
		if learned[a.source] or (a.visual and learned["v" .. a.visual]) then return true end
	end
	return false
end

-- Does the cache hold every piece of item set sid? The item's tooltip lists the set as
-- "Name (x/N)" with the N piece names below; each must be a cached item of that set.
-- nil: the tooltip has not loaded yet.
function Sets.Covered(itemID, sid)
	local fmt = ITEM_SET_NAME
	if type(fmt) ~= "string" then return false end
	if not Sets.setPat then
		Sets.setPat = "^" .. fmt:gsub("[%(%)%.%[%]%*%+%-%?%^%$]", "%%%0"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)") .. "$"
	end
	local names, total = {}, nil
	local _, lines = TipScan(itemID, function(text)
		if total then
			names[#names + 1] = text:match("^%s*(.-)%s*$")
			if #names >= total then return true end
		else
			local _, _, n = text:match(Sets.setPat)
			if n then total = tonumber(n) end
		end
	end)
	-- one line: "Retrieving item information"
	if not lines or lines <= 1 then return nil end
	if not total or #names < total then return false end
	local have = {}
	for _, v in pairs(Sets.info) do
		if v[1] == sid then have[v[2]] = true end
	end
	for _, n in ipairs(names) do
		if not have[n] then return false end
	end
	return true
end

-- /tsw debug sets: times of the set complete path in chat (off after a reload).
function Sets.Trace(fmt, ...)
	if not Sets.dbg then return end
	local ok, text = pcall(format, fmt, ...)
	Print(("|cff999999%.2f|r sets: %s"):format(GetTime(), ok and text or fmt))
end

-- An item as a set piece (as Sets.AddItem files it): from the list when it has it, else read here.
function Sets.Entry(id)
	local it = Sets.coll[id]
	if it ~= nil then return it or nil end
	local _, _, _, equip, _, classID, subID = GetItemInfoInstant(id)
	local slot = Sets.SLOT[equip or ""]
	if classID ~= 4 or not slot then return nil end
	local sub = slot == "back" and "back" or (subID and subID >= 1 and subID <= 4 and subID) or nil
	if not sub then return nil end
	local source, visual = (db.setLooks[id] or ""):match("^(%d+):(%d+)$")
	source, visual = tonumber(source), tonumber(visual)
	if visual == 0 then visual = nil end
	if not source then
		local ok, v, src = pcall(TC.GetItemInfo, id)
		if not ok or not src then return nil end
		source, visual = src, v
	end
	return { itemID = id, source = source, visual = visual, slot = slot, sub = sub, inv = equip }
end

-- A new piece table for Sets.Slot (it writes alts into the pieces).
function Sets.Piece(e)
	return { itemID = e.itemID, source = e.source, visual = e.visual, slot = e.slot, inv = e.inv, sub = e.sub }
end

-- One set built here: complete and not toasted before -> marked and toasted (once per set, the same
-- key as in Sets.Group, so the list's later check finds it done).
function Sets.Judge(id, list, perLook, itemID, name)
	local pieces = Sets.Slot(list, perLook)
	if not pieces[2] then
		Sets.Trace("Judge %s: fewer than two pieces", id)
		return
	end
	for i, p in ipairs(pieces) do
		-- a look learned this session counts even while the collection API still says no
		if not (Sets.PieceKnown(p) or Sets.PieceLearned(p)) then
			Sets.Trace("Judge %s: piece %d/%d (item %s) missing", id, i, #pieces, tostring(p.itemID))
			return
		end
	end
	if Sets.MarkHolds(id, pieces) then
		Sets.Trace("Judge %s: complete before", id)
		return
	end
	Sets.Trace("Judge %s: complete, %d pieces", id, #pieces)
	local set = Sets.made[id] or { setID = id, classMask = 0 }
	Sets.made[id] = set
	if perLook then set.game, set.label = true, L["game set"] end
	set.name = set.name or name(list)
	set.fits = Sets.Fits(pieces)
	if not Sets.pieces[id] then Sets.pieces[id] = pieces end
	db.setsDone[id], Sets.toasted[id] = time(), true
	Sets.Announce(set, #pieces, itemID)
end

-- The fast path for the toast (Dec 2026: it came minutes late while the whole collection was read):
-- the item set or name sets of the learned item, from the item names of an earlier whole read
-- (db.setItems, db.setLooks; db.setsReadAt marks that one finished). Without such a read the list
-- decides. The other items with the same look are judged as well: a look bought through any item
-- can complete the set another item belongs to.
-- false: the item's name is not loaded yet (asked again).
function Sets.Direct(source)
	Sets.ReadCache()
	local okI, si = pcall(TC.GetSourceInfo, source)
	if not okI or type(si) ~= "table" or not si.itemID then
		Sets.Trace("Direct %s: no source info", tostring(source))
		return true
	end
	local visual = si.visualID or Sets.fresh[source] or nil
	-- the learned item may be missing from the cache: its look comes from the event
	if not db.setLooks[si.itemID] then db.setLooks[si.itemID] = source .. ":" .. (visual or 0) end
	local seen = {}
	local done = Sets.DirectItem(source, si.itemID, seen)
	local okA, list = false, nil
	if visual and TC.GetAllAppearanceSources then okA, list = pcall(TC.GetAllAppearanceSources, visual) end
	for _, other in ipairs(okA and type(list) == "table" and list or Sets.none) do
		local okO, oi = pcall(TC.GetSourceInfo, other)
		local id = other ~= source and okO and type(oi) == "table" and oi.itemID
		if id and id ~= si.itemID and Sets.info[id] then Sets.DirectItem(other, id, seen) end
	end
	return done
end

-- The sets of one item for Sets.Direct; seen: the sets already judged in this call.
function Sets.DirectItem(source, itemID, seen)
	local me = Sets.Entry(itemID)
	if not me then
		Sets.Trace("Direct %s: no armour piece for the sets", tostring(source))
		return true
	end
	local info = Sets.info[itemID]
	if not info then
		if not Sets.ReadItem(itemID) then
			Sets.Trace("Direct %s: item %d name still loading", tostring(source), itemID)
			return false
		end
		info = Sets.info[itemID]
	end
	if info[1] > 0 then
		local sid, g = info[1], {}
		if seen["i" .. sid] then return true end
		-- the cache must hold every piece of the set: from a whole read, or each name the item's
		-- tooltip lists for the set; otherwise the list decides (no complete from a partial cache)
		local covered = db[Sets.readKey] and true or Sets.Covered(itemID, sid)
		if covered == nil then
			Sets.Trace("Direct %s: item %d tooltip still loading", tostring(source), itemID)
			return false
		end
		if not covered then
			Sets.Trace("Direct %s: item set %d not fully cached, the list decides", tostring(source), sid)
			return true
		end
		seen["i" .. sid] = true
		for id, v in pairs(Sets.info) do
			local e = v[1] == sid and Sets.Entry(id)
			if e then g[#g + 1] = Sets.Piece(e) end
		end
		Sets.Trace("Direct %s: item set %d, %d items", tostring(source), sid, #g)
		Sets.Judge("i" .. sid, g, true, itemID, function(list)
			local okN, n = pcall(C_Item.GetItemSetInfo, sid)
			return okN and type(n) == "string" and n ~= "" and n or Sets.CommonStem(list) or L["Item set %d"]:format(sid)
		end)
		return true
	end
	local key, stem = Sets.Stem(info[2], me.slot)
	if not key then
		Sets.Trace("Direct %s: no item set, no name stem", tostring(source))
		return true
	end
	-- a name set has no list of its own to check the cache against: only after a whole read
	if not db[Sets.readKey] then
		Sets.Trace("Direct %s: name set '%s' waits for the first whole read", tostring(source), key)
		return true
	end
	if seen["n" .. key .. "|" .. me.sub] then return true end
	seen["n" .. key .. "|" .. me.sub] = true
	-- the cached items without a set ID whose name holds the stem (as Sets.Group groups them)
	local bySub, cloaks = {}, {}
	for id, v in pairs(Sets.info) do
		if v[1] == 0 then
			v[3] = v[3] or v[2]:lower()
			local e = v[3]:find(key, 1, true) and Sets.Entry(id)
			if e and Sets.Stem(v[2], e.slot) == key then
				if e.slot == "back" then
					cloaks[#cloaks + 1] = e
				else
					local g = bySub[e.sub] or { slots = {}, n = 0 }
					bySub[e.sub] = g
					if not g.slots[e.slot] then g.slots[e.slot], g.n = true, g.n + 1 end
					g[#g + 1] = e
				end
			end
		end
	end
	for sub, g in pairs(bySub) do
		if g.n < Sets.MIN_SLOTS then
			Sets.Trace("Direct %s: '%s|%s' has only %d slots", tostring(source), key, tostring(sub), g.n)
		elseif me.slot == "back" or sub == me.sub then
			local all = {}
			for _, e in ipairs(g) do all[#all + 1] = Sets.Piece(e) end
			for _, e in ipairs(cloaks) do all[#all + 1] = Sets.Piece(e) end
			Sets.Trace("Direct %s: name set '%s|%s', %d items", tostring(source), key, tostring(sub), #all)
			Sets.Judge("n" .. key .. "|" .. sub, all, false, itemID, function()
				return stem .. " (" .. L[Sets.TYPE[sub]] .. ")"
			end)
		end
	end
	return true
end

-- One PLAYER_REGEN_ENABLED after combat, registered only while something waits for it.
function Sets.WaitCombat()
	local f = Sets.combatFrame
	if not f then
		f = CreateFrame("Frame")
		f:SetScript("OnEvent", function(frame)
			frame:UnregisterEvent("PLAYER_REGEN_ENABLED")
			local wait = Sets.toastWait
			Sets.toastWait = {}
			for _, t in ipairs(wait) do Sets.Show(t[1], t[2], t[3], t[4], t[5]) end
			if next(Sets.fresh) then Sets.Learned() end
		end)
		Sets.combatFrame = f
	end
	f:RegisterEvent("PLAYER_REGEN_ENABLED")
end

-- The best item quality among the set's pieces (epic when none is known yet).
function Sets.Quality(set)
	local best
	for _, p in ipairs(Sets.Pieces(set.setID) or Sets.none) do
		local q = p.itemID and select(3, GetItemInfo(p.itemID))
		if type(q) == "number" and (not best or q > best) then best = q end
	end
	return best or 4
end

-- A set became complete: the toast now, or after combat.
function Sets.Announce(set, n, itemID)
	if not db.setToast then return end
	local pieces = Sets.Pieces(set.setID)
	itemID = itemID or (pieces and pieces[1] and pieces[1].itemID)
	local icon = itemID and C_Item.GetItemIconByID(itemID) or nil
	local args = { set.name or "?", Sets.Quality(set), n, icon, set }
	if InCombatLockdown() then
		Sets.toastWait[#Sets.toastWait + 1] = args
		Sets.WaitCombat()
		return
	end
	Sets.Show(unpack(args))
end

-- The toast: title, the set's name in its quality colour with "n/n pieces", a piece's icon and
-- the sound. A click opens the Sets view when the auction house is open; otherwise it just closes.
function Sets.Show(name, quality, n, icon, set, test)
	Sets.Trace("Show %s", tostring(name))
	local UI = _G.LibStub("BencepoUI-1.0")
	local qc = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
	local r, g, b = 1, 1, 1
	if qc then r, g, b = qc.r, qc.g, qc.b end
	local line = ("|cff%02x%02x%02x%s|r  %s"):format(floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5),
		name, L["%d/%d pieces"]:format(n, n))
	local f = UI:Toast(C, {
		addon = ADDON, title = test and L["Set complete! (test)"] or L["Set complete!"], lines = { line },
		icon = icon or "Interface\\Icons\\INV_Chest_Cloth_17", sound = db.setSound or "kit:LEVEL_UP",
		data = set, onClick = function() Sets.OpenFromToast() end,
	})
	-- the toast hangs on its anchor, which is only shown in Edit Mode; should the hidden anchor have
	-- no place on screen yet, the toast goes to the anchor's saved spot itself (never held for Edit Mode)
	if f and f.GetTop and not f:GetTop() then
		local pos = db.toastPos
		f:ClearAllPoints()
		if type(pos) == "table" and tonumber(pos[1]) and tonumber(pos[2]) then
			f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
		else
			f:SetPoint("TOP", UIParent, "TOP", 0, -160)
		end
	end
end

-- The Sets view in TransmogSweep's tab, if the auction house is open.
function Sets.OpenFromToast()
	if not ahOpen then return end
	CreateTab()
	if not ui then return end
	if not ui:IsShown() and tabButton then tabButton:Click() end
	if ui:IsShown() then Sets.Pick("set") end
end

-- Settings > Test: a sample toast with the chosen sound.
function Sets.TestToast()
	local icon = C_Item.GetItemIconByID(16922) -- a cloth chest piece
	Sets.Show(L["Sample set"], 4, 8, icon, nil, true)
end

---------------------------------------------------------------------------
-- Settings: a window of its own, live while you play
---------------------------------------------------------------------------

local RegisterMinimap, RegisterSettings
do
	local LDBIcon

	local function ApplyMinimap()
		if not LDBIcon then return end
		db.minimap.hide = not db.showMinimap
		if db.showMinimap then LDBIcon:Show(ADDON) else LDBIcon:Hide(ADDON) end
	end

	local function CountKeys(t)
		local n = 0
		for _ in pairs(t) do n = n + 1 end
		return n
	end

	local function BuildSettings()
		local UI = _G.LibStub("BencepoUI-1.0")
		settingsWin = UI:CreateWindow({ solid = true,
			name = "TransmogSweepSettingsFrame", title = "TransmogSweep", addon = ADDON,
			subtitle = VERSION, width = 520, height = 300, theme = C, accent = C.accent,
			db = db, posKey = "settingsPoint",
			bugUrl = BUG_URL, tabs = true, site = "https://bencepo.github.io/transmogsweep/",
		})
		local w = settingsWin
		local X, R = 16, 275
		-- tabs (BencepoUI 33), in this order; the sections below pick theirs with w:Tab(key)
		-- menu audit (Dec 25): the General tab became Known items (one page); "Learnable now" and the
		-- set toast moved to List, the minimap switch to Look. A saved tab of the old layout follows.
		if db.uiTab == "general" then
			db.uiTab = (type(db.uiPage) == "table" and db.uiPage.general == "more") and "list" or "known"
		end
		for _, t in ipairs({ { "list", L["List"], "shirt" }, { "ah", L["Auction house"], "gavel" },
			{ "known", L["Known items"], "bag" }, { "chars", L["Characters"], "users" }, { "look", L["Look"], "palette" } }) do
			w:Tab(t[1], t[2], t[3])
		end
		w:Tab("list")

		-- always visible: the two list actions and how it counts
		local top = w:Banner(104)
		local _, tiles = top:Tiles(0, 0, 496, 2, {
			{ "eye", L["Show hidden appearances"], function()
				wipe(db.hidden)
				Changed()
			end, L["Brings back every appearance you hid with a right-click."] },
			{ "bag", L["Forget purchases"], function()
				wipe(db.bought)
				Changed()
			end, L["Lists bought appearances again, e.g. if you sold an item before learning it."] },
		}, 50)
		w:OnRefresh(function()
			tiles[1]:SetText(L["Show hidden appearances"] .. " (" .. CountKeys(db.hidden) .. ")")
		end)
		top:Text(2, -60, L["Appearances count account-wide: a look learned on any of your characters is known. Recipes count per character, for the professions it has. Buying is always a click of your own."], 470)

		-- collapsible sections, all closed at first
		local sec = w:Section("list", L["List"], 128, "shirt")
		sec:Check(X, -8, L["Unique appearances"], L["One row per look, the cheapest item that has it. Looks you know through another item are hidden."],
			function() return db.unique end, function(v) db.unique = v and true or false Changed() end)
		sec:Check(X, -32, L["Usable by my class"], L["Only armor types and weapons your class can wear."],
			function() return db.classOnly end, function(v) db.classOnly = v and true or false Changed() end)
		sec:Check(X, -56, L["Hide items above my level"], L["Hides items your character cannot wear yet. Off by default: buying and selling to a vendor learns the look at any level."],
			function() return db.aboveLevel end, function(v) db.aboveLevel = v and true or false Changed() end)
		sec:Check(X, -80, L["Hide what I bought"], L["Bought appearances stay hidden until you learn them (wear the item or sell it to a vendor), at most two weeks."],
			function() return db.hideBought end, function(v) db.hideBought = v and true or false Changed() end)
		-- recipes: a list filter like the four above (was General > Sets & more)
		sec:Check(X, -104, L["Learnable now"], L["Only recipes your character can learn right now: skill, level and other requirements met."],
			function() return db.learnableOnly end, function(v) db.learnableOnly = v and true or false Changed() end)
		if not ns.english then
			sec.h = 156
			sec:Text(X, -130, L["Sets by name and the colour filter need an English game client."], 480)
			w:Relayout()
		end

		w:Tab("ah")
		sec = w:Section("ah", L["Auction house"], 128, "gavel")
		sec:Check(X, -8, L["Small tab"], L["Makes the TransmogSweep tab as narrow as its text. Unset, it follows VendorFloor or Auctionator."],
			function() return SmallTab() end, function(v)
				db.smallTab = v and true or false
				SizeTab()
			end)
		sec:Check(X, -32, L["Vendor price column"], L["Shows what a vendor pays for each item, in green when that is more than the auction price. Sort by it for the profit."],
			function() return db.showVendor end, function(v)
				db.showVendor = v and true or false
				ApplyColumns()
				Changed()
			end)
		sec:Check(X, -56, L["Show disenchant value"], L["Appearances: what disenchanting an item brings, from VendorFloor's prices (needs VendorFloor). A green arrow: it pays the price back, so the look costs nothing."],
			function() return db.showDE end, function(v)
				db.showDE = v and true or false
				ApplyColumns()
				Changed()
			end)
		-- max cost after vendoring: a mode and a free amount (stored as copper, negative: profit)
		local NET_TIP = L["Appearances only: lists items whose auction price minus what a vendor pays stays within this. With Unique appearances on, each look shows the item that costs least after selling it. Sort by the vendor column for the profit."]
		-- Copper as plain text for the amount box: "1g 20s 5c", zeros left out.
		local function PlainMoney(copper)
			copper = floor(math.abs(copper or 0) + 0.5)
			local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
			local parts = {}
			if g > 0 then parts[#parts + 1] = g .. "g" end
			if s > 0 then parts[#parts + 1] = s .. "s" end
			if c > 0 or not parts[1] then parts[#parts + 1] = c .. "c" end
			return table.concat(parts, " ")
		end
		-- "1g 20s 5c", "10s", "75c", "2.5g"; a bare number counts as silver. nil: not readable.
		local function ParseMoney(text)
			text = ((text or ""):lower():gsub(",", "."):gsub("%s+", ""))
			if text == "" then return nil end
			local n = tonumber(text:match("^%d+%.?%d*$") or "")
			if n then return floor(n * 100 + 0.5) end
			if (text:gsub("%d+%.?%d*[gsc]", "")) ~= "" then return nil end
			local total = 0
			for num, unit in text:gmatch("(%d+%.?%d*)([gsc])") do
				total = total + tonumber(num) * (unit == "g" and 10000 or unit == "s" and 100 or 1)
			end
			return floor(total + 0.5)
		end
		local function NetMode()
			local v = db.maxNet
			if type(v) ~= "number" then return "off" end
			return v < 0 and "profit" or "cost"
		end
		local netMode = sec:Dropdown(X, -82, L["Max cost after vendoring"], 140, {
			{ "off", L["No limit"] },
			{ "cost", L["Cost up to"] },
			{ "profit", L["Profit of at least"] },
		}, NetMode, function(v)
			local cur = db.maxNet
			local amount = type(cur) == "number" and math.abs(cur) or 1000
			if v == "off" then
				db.maxNet = "off"
			elseif v == "profit" then
				db.maxNet = -amount
			else
				db.maxNet = amount
			end
			Changed()
		end, NET_TIP)
		local netBox = CreateFrame("EditBox", nil, sec, "BackdropTemplate")
		netBox:SetSize(90, 22)
		netBox:SetPoint("LEFT", netMode, "RIGHT", 8, 0)
		Flat(netBox, C.well, C.line)
		netBox:SetFontObject("GameFontHighlight")
		netBox:SetTextInsets(8, 8, 0, 0)
		netBox:SetAutoFocus(false)
		netBox:SetMaxLetters(16)
		local function ShowAmount()
			netBox:SetText(type(db.maxNet) == "number" and PlainMoney(db.maxNet) or "")
			netBox:SetBackdropBorderColor(C.line[1], C.line[2], C.line[3], 1)
		end
		local function ApplyAmount()
			if NetMode() == "off" then return end
			local v = ParseMoney(netBox:GetText())
			if not v then
				ShowAmount()
				return
			end
			v = NetMode() == "profit" and -v or v
			if v ~= db.maxNet then
				db.maxNet = v
				Changed()
			end
			ShowAmount()
		end
		netBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
		netBox:SetScript("OnEscapePressed", function(self)
			ShowAmount()
			self:ClearFocus()
		end)
		netBox:SetScript("OnEditFocusLost", ApplyAmount)
		netBox:SetScript("OnTextChanged", function(self, user)
			if not user then return end
			local ok = ParseMoney(self:GetText()) ~= nil
			local c = ok and C.accent or { 1, 0.25, 0.25 }
			self:SetBackdropBorderColor(c[1], c[2], c[3], 1)
		end)
		Tip(netBox, L["Amount"], L["Any amount, e.g. 10s, 1g 50s or 75c. A plain number counts as silver. Press Enter to apply."])
		w:OnRefresh(function()
			netBox:SetShown(NetMode() ~= "off")
			if not netBox:HasFocus() then ShowAmount() end
		end)

		-- the set complete toast: a section of the List tab (menu audit)
		w:Tab("list")
		sec = w:Section("setdone", L["Sets"], 86, "bell")
		sec:Check(X, -8, L["Toast when a set is complete"], L["A message on screen, with a sound, when an appearance you learn completes a transmog set. Each set once. Click it at the auction house to open the Sets view. Move it in Edit Mode."],
			function() return db.setToast end, function(v) db.setToast = v and true or false end)
		do
			local sound = sec:Dropdown(X, -38, L["Sound"], 200, function() return UI:SoundChoices() end,
				function() return db.setSound end, function(v)
					db.setSound = v
					UI:PlaySound(v)
				end, L["Played with the set complete toast."])
			local test = sec:Button(L["Test"], 60, Sets.TestToast, L["Shows a sample toast with its sound."])
			test:SetPoint("LEFT", sound, "RIGHT", 10, 0)
		end

		-- known items outside the auction house (#30): laid out like the sketch Ben approved, centred
		-- (the section is the window's width: 520)
		w:Tab("known")
		sec = w:Section("outside", L["Outside the auction house"], 200, "bag")
		do
			local MID = 260
			local function Centre(b, y)
				local width = 40 + (b.label and b.label:GetStringWidth() or 0)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", sec, "TOPLEFT", floor(MID - width / 2), y)
			end
			-- a caption between two lines that fade out to the sides
			local function Heading(text, y)
				local fs = sec:Caption(0, y, text)
				local tw = fs:GetStringWidth()
				fs:ClearAllPoints()
				fs:SetPoint("TOPLEFT", sec, "TOPLEFT", floor(MID - tw / 2), y)
				for side = -1, 1, 2 do
					local line = sec:CreateTexture(nil, "ARTWORK")
					line:SetColorTexture(1, 1, 1, 1)
					line:SetSize(150, 1)
					local x = side < 0 and floor(MID - tw / 2 - 14 - 150) or floor(MID + tw / 2 + 14)
					line:SetPoint("TOPLEFT", sec, "TOPLEFT", x, y - 7)
					local a1, a2 = 0, 0.6
					if side > 0 then a1, a2 = 0.6, 0 end
					local c = C.accent
					if line.SetGradient and CreateColor then
						pcall(line.SetGradient, line, "HORIZONTAL", CreateColor(c[1], c[2], c[3], a1), CreateColor(c[1], c[2], c[3], a2))
					else
						line:SetVertexColor(c[1], c[2], c[3], 0.3)
					end
				end
			end
			local function Refresh()
				Known.RefreshAll()
				w:Refresh()
			end

			Centre(sec:Check(X, -8, L["Tint known items"], L["Colours the items your character knows, will be able to use later, or can never use, at merchants, in your bags, bank, mail and guild bank. Items new for you stay as they are."],
				function() return db.knownOn end, function(v) db.knownOn = v and true or false Known.RefreshAll() end), -8)

			Heading(L["Places"], -38)
			local PLACES = {
				{ "merchant", L["Merchant"], L["Merchants and their buyback page. Items your character cannot use are left to the game's own red there."] },
				{ "bags", L["Bags"], L["Your bags. With Baganator, its bags as well (Baganator's corner widget \"TransmogSweep: known items\")."] },
				{ "bank", L["Bank"], L["Your bank."] },
				{ "mail", L["Mail"], L["The inbox, an open letter and the items you send."] },
				{ "guildbank", L["Guild bank"], L["Your guild's bank."] },
			}
			local list = {}
			for i, p in ipairs(PLACES) do
				local key = p[1]
				list[i] = { key == "bags" and "bag" or "file", p[2], function()
					db.knownPlaces[key] = not db.knownPlaces[key]
					Known.RefreshAll()
				end, p[3] .. "\n\n" .. L["Click to switch it on or off."] }
			end
			local _, placeTiles = sec:Tiles(MID - 207, -60, 414, 5, list, 50)
			for i, b in ipairs(placeTiles) do
				local key = PLACES[i][1]
				if key ~= "bags" then b.icon:SetTexture(Known.ICONS .. key) end
				local fs = b:GetFontString()
				local function Paint()
					local on = db.knownPlaces[key]
					local c = on and C.accent or C.line
					b:SetBackdropBorderColor(c[1], c[2], c[3], 1)
					local ic = on and C.accent or C.muted
					b.icon:SetVertexColor(ic[1], ic[2], ic[3], 1)
					local tc = on and C.text or C.muted
					if fs then fs:SetTextColor(tc[1], tc[2], tc[3]) end
				end
				b:HookScript("OnLeave", Paint)
				w:OnRefresh(Paint)
				Paint()
			end

			Heading(L["Colours"], -126)
			local SWATCHES = {
				{ "known", L["Known"], L["Known to your character: a recipe it has learned, a pet, mount or toy you have, or an appearance you have collected (also through another item)."] },
				{ "later", L["Later"], L["Not yet: your profession skill or your level is too low."] },
				{ "unusable", L["Not usable"], L["Your character can never use it: wrong class, armour type or profession."] },
			}
			-- the row centred: each swatch is 30 wide, 8 to its label, 18 to the next
			local measure = sec:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			local widths, total = {}, 0
			for i, sw in ipairs(SWATCHES) do
				measure:SetText(sw[2])
				widths[i] = 38 + measure:GetStringWidth()
				total = total + widths[i] + 18
			end
			measure:SetText(L["Reset"])
			local resetW = measure:GetStringWidth()
			measure:Hide()
			local x = floor(MID - (total + resetW) / 2)
			for i, sw in ipairs(SWATCHES) do
				local state, label = sw[1], sw[2]
				local function Get() return db.knownColors[state] end
				local function Set(r, g, b, a)
					local c = db.knownColors[state]
					c[1], c[2], c[3] = r, g, b
					if a then c[4] = a end
					Refresh()
				end
				local b = sec:Swatch(x, -150, label, sw[3] .. "\n\n" .. L["Click for the colour and its opacity."], Get, function(c) Set(c[1], c[2], c[3]) end)
				-- the colour picker with its opacity slider (the swatch's own one has none)
				b:SetScript("OnClick", function()
					UI:PickColor(w.T, label, Get(), Set, nil, true, b)
				end)
				x = x + widths[i] + 18
			end
			local reset = CreateFrame("Button", nil, sec)
			reset:SetPoint("TOPLEFT", sec, "TOPLEFT", x, -151)
			reset:SetSize(resetW + 4, 16)
			local resetText = reset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			resetText:SetPoint("LEFT", 0, 0)
			resetText:SetText(L["Reset"])
			local underline = reset:CreateTexture(nil, "ARTWORK")
			underline:SetColorTexture(1, 1, 1, 1)
			underline:SetHeight(1)
			underline:SetPoint("TOPLEFT", resetText, "BOTTOMLEFT", 0, -1)
			underline:SetPoint("TOPRIGHT", resetText, "BOTTOMRIGHT", 0, -1)
			local function PaintReset(hover)
				local c = hover and C.accent or C.muted
				resetText:SetTextColor(c[1], c[2], c[3])
				underline:SetVertexColor(c[1], c[2], c[3], 0.8)
			end
			reset:SetScript("OnEnter", function() PaintReset(true) end)
			reset:SetScript("OnLeave", function() PaintReset(false) end)
			Tip(reset, L["Reset colours"], L["Back to the colours TransmogSweep starts with: green, amber and red at half opacity."])
			reset:SetScript("OnClick", function()
				for state, c in pairs(Known.COLORS) do db.knownColors[state] = { c[1], c[2], c[3], c[4] } end
				Refresh()
			end)
			PaintReset(false)

			Centre(sec:Check(X, -176, L["Tick on known items"], L["A small tick in the corner of known items, so the colour is not the only sign."],
				function() return db.knownTick end, function(v) db.knownTick = v and true or false Known.RefreshAll() end), -176)
		end

		w:Tab("chars")
		ns.AltView.Settings(w, 520)

		w:Tab("look")
		sec = w:Section("style", L["Window"], 56, "palette")
		local function CurrentStyle() return db.style or "logo" end
		sec:Dropdown(X, -6, L["Style"], 200, UI:StyleChoices(true), CurrentStyle, function(v)
			if v == CurrentStyle() then return end
			db.style = v
			UI:AskReload()
		end, L["Colours of TransmogSweep's tab and windows. Applies after reloading the interface."])
		sec:Text(R, -10, L["A new style applies after reloading the interface (/reload)."], 200)
		sec:WindowLook(UI:Look(db))
		-- the minimap switch sits here in every Bencepo addon (menu audit, Dec 25)
		sec = w:Section("general", L["General"], 32, "gear")
		sec:Check(X, -8, L["Minimap button"], L["Show the TransmogSweep button at the minimap."],
			function() return db.showMinimap end, function(v) db.showMinimap = v and true or false ApplyMinimap() end)
		w:Footer()
	end

	local function EnsureSettings()
		if not settingsWin then BuildSettings() end
		settingsWin:Refresh()
		return settingsWin
	end

	function ns.ToggleSettings()
		EnsureSettings():Toggle()
	end

	function TransmogSweep_OnCompartmentClick()
		ns.ToggleSettings()
	end

	-- /tsw (or /transmogsweep) menu, settings or nothing: the settings window
	SLASH_TRANSMOGSWEEP1 = "/tsw"
	SLASH_TRANSMOGSWEEP2 = "/transmogsweep"
	SLASH_TRANSMOGSWEEP3 = "/ts"
	SlashCmdList.TRANSMOGSWEEP = function(msg)
		_G.LibStub("BencepoUI-1.0"):Trail(ADDON, "/tsw " .. tostring(msg or ""))
		if type(msg) == "string" and msg:lower():match("^%s*sets%s*$") then return Sets.Debug() end
		if type(msg) == "string" and msg:lower():match("^%s*debug%s+vf%s*$") then return ns.VF.Debug() end
		if type(msg) == "string" and msg:lower():match("^%s*debug%s+sets%s*$") then
			Sets.dbg = not Sets.dbg
			return Print("Set complete trace " .. (Sets.dbg and "on (until reload)." or "off."))
		end
		ns.ToggleSettings()
	end

	RegisterMinimap = function()
		local LibStub = _G.LibStub
		local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
		LDBIcon = LibStub and LibStub("LibDBIcon-1.0", true)
		if not (LDB and LDBIcon) then return end
		local obj = LDB:NewDataObject(ADDON, {
			type = "launcher",
			text = ADDON,
			icon = "Interface\\AddOns\\TransmogSweep\\Icons\\minimap",
			OnClick = function(_, button)
				if button == "LeftButton" then TransmogSweep_OnCompartmentClick() end
			end,
			OnTooltipShow = function(tt)
				tt:AddLine(ADDON)
				tt:AddLine(L["|cffffffffLeft-click:|r settings"], 0.8, 0.8, 0.8)
			end,
		})
		db.minimap.hide = not db.showMinimap
		LDBIcon:Register(ADDON, obj, db.minimap)
	end

	RegisterSettings = function()
		if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnCategory) then return end
		local category, layout = Settings.RegisterVerticalLayoutCategory("TransmogSweep")
		if layout and CreateSettingsButtonInitializer then
			layout:AddInitializer(CreateSettingsButtonInitializer(L["TransmogSweep has its own settings window"], L["Open"], function()
				-- the game's options stay open under it: HideUIPanel from addon code taints the game's
				-- panels (as closing the auction house did, BencepoUI minor 14)
				EnsureSettings():Show()
			end, L["The window can be dragged anywhere and stays open while you play."], true))
		end
		Settings.RegisterAddOnCategory(category)
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local handlers = {}

-- Forever's auction house shows "Internal auction error" with purchases that go through.
-- Right after our own bid that message is taken off the screen again; should the purchase
-- really fail, it is shown after all (BuyTick).
local hideDbErrorUntil = 0
ns.ShowError = function(msg)
	if UIErrorsFrame and msg then UIErrorsFrame:AddMessage(msg, 1, 0.1, 0.1, 1) end
end
local function OnErrorShown(_, msg)
	if buy.state ~= "buying" then return end
	if issecretvalue and issecretvalue(msg) then return end -- lines the game hides from addons
	if ERR_DB_ERROR and msg == ERR_DB_ERROR and GetTime() < hideDbErrorUntil then
		hideDbErrorUntil = 0
		UIErrorsFrame:Clear()
	end
end
if UIErrorsFrame then
	if UIErrorsFrame.AddExternalErrorMessage then hooksecurefunc(UIErrorsFrame, "AddExternalErrorMessage", OnErrorShown) end
	hooksecurefunc(UIErrorsFrame, "AddMessage", OnErrorShown)
end
ns.ExpectDbError = function() hideDbErrorUntil = GetTime() + 1.5 end

local function ClearPending(t)
	if not t then return end
	for _, e in pairs(t) do e.pending = nil end
end

local coalesce = { collection = false, recipes = false, pets = false }
function coalesce.FlushCollection()
	coalesce.collection = false
	wipe(known.src)
	wipe(known.vis)
	Known.Reset("gear")
	dirty = true
	if ui and ui:IsShown() and not buy.state then Redraw() end
end
local function CollectionChanged()
	if coalesce.collection then return end
	coalesce.collection = true
	C_Timer.After(0, coalesce.FlushCollection)
end

-- A recipe learned or a skill point gained: the recipes are asked again.
function coalesce.FlushRecipes()
	coalesce.recipes = false
	profCache = nil
	Known.Reset("recipe")
	wipe(asyncVerify.failed)
	local recipeItems = mode == "recipe" and items or store.recipe.items or {}
	for _, e in pairs(recipeItems) do e.rs = nil end
	if mode == "recipe" then
		if asyncVerify.active and asyncVerify.mode == "recipe" then asyncVerify.Cancel() end
		dirty = true
		if ui and ui:IsShown() and not buy.state then Redraw() end
	end
end
local function RecipesChanged()
	if coalesce.recipes then return end
	coalesce.recipes = true
	C_Timer.After(0, coalesce.FlushRecipes)
end

-- A pet or mount learned (or released): the pets and mounts are asked again.
function coalesce.FlushPets()
	coalesce.pets = false
	Known.Reset("pet")
	wipe(asyncVerify.failed)
	local petItems = mode == "pet" and items or store.pet.items
	for _, e in pairs(petItems) do e.ps = nil end
	if mode == "pet" then
		if asyncVerify.active and asyncVerify.mode == "pet" then asyncVerify.Cancel() end
		dirty = true
		if ui and ui:IsShown() and not buy.state then Redraw() end
	end
end
function Pet.Changed()
	if coalesce.pets then return end
	coalesce.pets = true
	C_Timer.After(0, coalesce.FlushPets)
end

function handlers.ADDON_LOADED(name)
	if name ~= ADDON then return end
	TransmogSweepDB = TransmogSweepDB or {}
	db = TransmogSweepDB
	for k, v in pairs(defaults) do
		if db[k] == nil then db[k] = v end
	end
	db.hidden = db.hidden or {}
	db.bought = db.bought or {}
	db.setItems = db.setItems or {} -- itemID -> "setID\tname" for the Sets view (names do not change)
	-- itemID -> "source:look" for the sets of a learned look; without it (before 2.0.2) read once more
	local newBuild = false
	if type(db.setLooks) ~= "table" then db.setLooks, newBuild = {}, true end
	-- a new game build can bring items and looks: one whole read again
	local build = Sets.Build()
	if db.setsBuild and db.setsBuild ~= build then db.setLooks, newBuild = {}, true end
	db.setsBuild = build
	if newBuild then
		for k in pairs(db) do
			if type(k) == "string" and k:find("^setsReadAt") then db[k] = nil end
		end
	end
	Sets.UseCache()
	db.setsDone = type(db.setsDone) == "table" and db.setsDone or {} -- set key -> time() it was complete
	db.minimap = db.minimap or {}
	-- known items outside the auction house: places (all on) and tint colours (r, g, b, opacity)
	db.knownPlaces = type(db.knownPlaces) == "table" and db.knownPlaces or {}
	for _, place in ipairs(Known.PLACES) do
		if db.knownPlaces[place] == nil then db.knownPlaces[place] = true end
	end
	db.knownColors = type(db.knownColors) == "table" and db.knownColors or {}
	for state, c in pairs(Known.COLORS) do
		if type(db.knownColors[state]) ~= "table" then db.knownColors[state] = { c[1], c[2], c[3], c[4] } end
	end
	-- the player's style (Settings > Appearance) recolours C before any frame is built
	pcall(function() local UI = _G.LibStub("BencepoUI-1.0") UI:ApplyStyle(C, db.style, UI:Look(db)) end)
	-- Report a bug, What's new and settings strings (BencepoUI 33): the options and colours; no caches,
	-- purchases or hidden items
	pcall(function()
		local UI = _G.LibStub("BencepoUI-1.0")
		if not UI.Register then return end
		UI:Register(ADDON, { sv = db, theme = C, bugUrl = BUG_URL, site = "https://bencepo.github.io/transmogsweep/",
			whatsNew = ns.WhatsNew, share = { version = 1, db = function() return db end, keys = function()
				local list = { "knownPlaces", "knownColors", "look", "style" }
				for k in pairs(defaults) do
					if type(k) == "string" and not k:lower():find("pos") and not k:lower():find("point") then list[#list + 1] = k end
				end
				table.sort(list)
				return list
			end } })
	end)
	-- itemID -> "known": settled tooltip verdicts. Version 2: random suffix items were cached
	-- as known from a tooltip without collection line, so the old cache is dropped once.
	if db.tipCacheV ~= 2 then
		db.tipCache = {}
		db.tipCacheV = 2
	end
	for id, v in pairs(db.tipCache) do
		if v ~= "known" then db.tipCache[id] = nil end
	end
	db.recipeKnown = db.recipeKnown or {} -- character -> itemID -> true: recipes already learned
	ns.AltView.Setup({ db = function() return db end, C = C, Flat = Flat, Tip = Tip, charKey = CharKey,
		professions = MyProfessions, changed = Changed })
	db.lastFull = nil
	local now = time()
	for k, t in pairs(db.bought) do
		if now - t > KEEP_BOUGHT then db.bought[k] = nil end
	end
	-- the last scan comes back for an hour, so the tab is not empty until the next one
	local last = db.last
	if last and last.v == 2 and last.items and now - (last.at or 0) < KEEP_SCAN then
		items, listed, dataAt = last.items, last.listed or 0, last.at
		store.mog.src = last.src
		for _, e in pairs(items) do
			e.pending = nil
			e.nameLower = e.nameLower or (e.name or ""):lower()
		end
	else
		db.last = nil
	end
	store.mog.items, store.mog.listed, store.mog.dataAt = items, listed, dataAt
	-- the last recipe scan, if it was this character's
	local lr = db.lastRecipe
	if lr and lr.v == 1 and lr.items and lr.char == CharKey() and now - (lr.at or 0) < KEEP_SCAN then
		for _, e in pairs(lr.items) do
			e.pending, e.rs = nil, nil -- asked again: skill may have changed
			e.nameLower = e.nameLower or (e.name or ""):lower()
		end
		store.recipe.items, store.recipe.listed, store.recipe.dataAt = lr.items, lr.listed or 0, lr.at
		store.recipe.src, store.recipe.subs = lr.src, lr.subs
	else
		db.lastRecipe = nil
	end
	-- the last pet and mount scan (account-wide)
	local lp = db.lastPet
	if lp and lp.v == 1 and lp.items and now - (lp.at or 0) < KEEP_SCAN then
		for _, e in pairs(lp.items) do
			e.pending, e.ps = nil, nil -- asked again: something may have been learned
			e.nameLower = e.nameLower or (e.name or ""):lower()
		end
		store.pet.items, store.pet.listed, store.pet.dataAt = lp.items, lp.listed or 0, lp.at
		store.pet.src = lp.src
	else
		db.lastPet = nil
	end
	if db.mode == "recipe" or db.mode == "pet" then
		mode = db.mode
		items, listed, dataAt = store[mode].items, store[mode].listed, store[mode].dataAt
	else
		db.mode = "mog"
	end
	Sets.on = db.setsView and mode == "mog" or false
	RegisterMinimap()
	-- the set complete toast's place, moved in Edit Mode
	pcall(function()
		_G.LibStub("BencepoUI-1.0"):ToastAnchor({ addon = ADDON, db = db, key = "toastPos", theme = C,
			label = L["TransmogSweep: set complete"] })
	end)
	-- the whole auction house moves by its header; one spot shared with other Bencepo addons
	local UI = _G.LibStub and _G.LibStub("BencepoUI-1.0", true)
	if UI and UI.AHMovable then pcall(UI.AHMovable, UI, db, "ahPos") end
	if UI and UI.AHScaleShare then pcall(UI.AHScaleShare, UI, db, "winScale") end -- and one size
	local ok, err = pcall(RegisterSettings)
	if not ok then Print(err) end
	ok, err = pcall(Known.Hook)
	if not ok then Print(err) end
	if events then events:UnregisterEvent("ADDON_LOADED") end
end

-- every addon is loaded now: Baganator, if it is there, gets the tint as well
function handlers.PLAYER_LOGIN()
	if db then pcall(Known.Baganator) end
	ns.VF.Hook()
	-- this character for the others; a little later, when the skill lines are there
	C_Timer.After(5, function()
		ns.Alts.settled = true
		coalesce.ProfSig()
	end)
	-- no whole read of the collection yet on this account: one in the background (normal pace), so
	-- the set complete toast can judge name sets at once from then on (db.setsReadAt)
	if db and db.setToast and not db[Sets.readKey] then
		local function Read()
			if Sets.load.state then return end
			if InCombatLockdown() then C_Timer.After(20, Read) else Sets.Load() end
		end
		C_Timer.After(20, Read)
	end
end
function handlers.PLAYER_LEVEL_UP(level)
	Known.Reset()
	if db then pcall(ns.Alts.Snapshot, db, CharKey(), nil, level) end
end

function handlers.AUCTION_HOUSE_SHOW()
	ahOpen = true
	if events then pcall(events.RegisterEvent, events, "UI_ERROR_MESSAGE") end
	wipe(asyncVerify.failed)
	store[mode].items, store[mode].listed, store[mode].dataAt = items, listed, dataAt
	for _, st in pairs(store) do
		if st.dataAt and time() - st.dataAt >= KEEP_SCAN then
			st.items, st.listed, st.dataAt, st.src = {}, 0, nil, nil
			db[st.saveKey] = nil
			dirty = true
		end
	end
	items, listed, dataAt = store[mode].items, store[mode].listed, store[mode].dataAt
	C_Timer.After(0, CreateTab)
	C_Timer.After(0.3, CreateTab)
	ns.VF.Hook()
	ns.VF.Check()
end

function handlers.AUCTION_HOUSE_CLOSED()
	ahOpen = false
	if events then pcall(events.UnregisterEvent, events, "UI_ERROR_MESSAGE") end
	asyncVerify.Cancel()
	debounce.search.due, debounce.max.due = 0, 0
	wipe(buy)
	selected = nil
	ClearPending(items)
	ClearPending(scan.items)
	for _, st in pairs(store) do ClearPending(st.items) end
	if pick then pick:Hide() end
	if rowMenu then rowMenu:Hide() end
	if scan.active then
		wipe(scan)
		scan.active = false
		dirty = true
		SetStatus(L["Scan stopped: the auction house was closed."])
	end
	SyncTicker()
end

function handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
	if not (scan.active and scan.phase == "wait") then return end
	Process(AH.GetBrowseResults())
	Continue()
end

function handlers.AUCTION_HOUSE_BROWSE_RESULTS_ADDED(added)
	if not (scan.active and scan.phase == "wait") then return end
	Process(added)
	Continue()
end

function handlers.AUCTION_HOUSE_BROWSE_FAILURE()
	-- only while our own browse query waits: once the list is shown and being checked, another
	-- addon's failed browse must not drop it (rows still being checked would stay hidden)
	if scan.active and scan.phase == "wait" then FinishScan(true) end
end

function handlers.AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED()
	-- the query was dropped: send it again
	if scan.active and scan.phase == "wait" then scan.phase, scan.t = scan.read > 0 and "more" or "send", GetTime() end
	if buy.state == "wait" then buy.state, buy.t = "send", GetTime() end
end

function handlers.ITEM_SEARCH_RESULTS_UPDATED(key)
	-- answers to an earlier search can arrive late: only ours counts
	if buy.state == "wait" and (not key or not buy.key or key.itemID == buy.key.itemID) then
		buy.gotAt = buy.gotAt or GetTime()
	end
end
handlers.ITEM_SEARCH_RESULTS_ADDED = handlers.ITEM_SEARCH_RESULTS_UPDATED

function handlers.AUCTION_HOUSE_PURCHASE_COMPLETED(auctionID)
	Purchased(auctionID)
end

function handlers.UI_ERROR_MESSAGE(msgType, msg)
	if issecretvalue and issecretvalue(msg) then return end
	if ahOpen then Log("UI error %s: %s", tostring(msgType), tostring(msg)) end
	PurchaseFailed(msg)
end

local LEARN_PATTERN = LinePattern(ERR_LEARN_RECIPE_S, ".+")
function handlers.CHAT_MSG_SYSTEM(msg)
	if issecretvalue and issecretvalue(msg) then return end
	if LEARN_PATTERN and type(msg) == "string" and msg:find(LEARN_PATTERN) then C_Timer.After(0.5, RecipesChanged) end
	if ahOpen and type(msg) == "string" and msg:lower():find("auction") then Log("chat: %s", msg) end
	WonMessage(msg)
end

-- the auction house's own error channel (the red message in its window)
local DB_ERROR = Enum and Enum.AuctionHouseError and Enum.AuctionHouseError.DatabaseError or 10
function handlers.AUCTION_HOUSE_SHOW_ERROR(err)
	Log("AH error %s", tostring(err))
	if err == DB_ERROR and buy.state == "buying" then buy.dbErrorAt = GetTime() end
end
function handlers.AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION(note, text)
	Log("AH notice %s: %s", tostring(note), tostring(text))
end
function handlers.AUCTION_HOUSE_SHOW_NOTIFICATION(note)
	Log("AH notice %s", tostring(note))
end

handlers.TRANSMOG_COLLECTION_UPDATED = CollectionChanged
function handlers.TRANSMOG_COLLECTION_SOURCE_ADDED(source)
	local mogItems = mode == "mog" and items or store.mog.items or {}
	local learned = source and mogItems[source]
	local itemID = learned and learned.id
	local visualID = learned and learned.visual
	if source and (not itemID or not visualID) then
		local ok, info = pcall(TC.GetSourceInfo, source)
		if ok and type(info) == "table" then
			itemID = itemID or info.itemID
			visualID = visualID or info.visualID
		end
	end
	if db and source then
		db.bought[source] = nil
		if visualID then db.bought["v" .. visualID] = nil end
		if itemID then db.tipCache[itemID] = "known" end
	end
	if learned then
		learned.tip = "known"
		if not db.tipFallback and not buy.state then mogItems[source] = nil end
	end
	if visualID then
		for _, e in pairs(mogItems) do
			if e.visual and e.visual == visualID and e.tip == "unknown" then e.tip = "other" end
		end
	end
	CollectionChanged()
	if source then Sets.Learn(source, visualID) end
end

handlers.NEW_RECIPE_LEARNED = RecipesChanged
handlers.NEW_PET_ADDED = Pet.Changed
handlers.NEW_MOUNT_ADDED = Pet.Changed
handlers.COMPANION_LEARNED = Pet.Changed
handlers.COMPANION_UNLEARNED = Pet.Changed
handlers.PET_JOURNAL_PET_DELETED = Pet.Changed
handlers.TOYS_UPDATED = Pet.Changed
handlers.LEARNED_SPELL_IN_TAB = RecipesChanged
-- SKILL_LINES_CHANGED comes with every weapon or defense point as well: the recipes only change with a
-- profession's rank (or a new or dropped profession).
function coalesce.ProfSig()
	profCache = nil
	local parts = {}
	for sub, p in pairs(MyProfessions()) do parts[#parts + 1] = sub .. ":" .. (p.rank or 0) .. ":" .. (p.max or 0) end
	table.sort(parts)
	return table.concat(parts, ",")
end
function handlers.SKILL_LINES_CHANGED()
	local sig = coalesce.ProfSig()
	if sig == coalesce.profSig then return end
	coalesce.profSig = sig
	RecipesChanged()
end

do
	events = CreateFrame("Frame")
	events:Hide()
	for event in pairs(handlers) do
		if event ~= "UI_ERROR_MESSAGE" then pcall(events.RegisterEvent, events, event) end
	end
	events:SetScript("OnEvent", function(_, event, ...)
		local ok, err = pcall(handlers[event], ...)
		if not ok then Print(err) end
	end)

	local elapsed = 0
	local function Tick(now, runBuy)
		if scan.active then ScanTick(now) end
		if runBuy and buy.state then BuyTick(now) end
	end

	events:SetScript("OnUpdate", function(_, dt)
		if not SyncTicker() then
			elapsed = 0
			return
		end
		elapsed = elapsed + dt
		local verify = scan.active and (scan.phase == "verify" or scan.phase == "vf")
		local tick10 = elapsed >= 0.1
		if not verify and not tick10 then return end
		if tick10 then elapsed = 0 end
		local now = GetTime()
		local ok, err = pcall(Tick, now, tick10)
		if not ok then
			Print(err)
			ClearPending(scan.items)
			ClearPending(items)
			wipe(scan)
			scan.active = false
			wipe(buy)
			dirty = true
			if ui and ui:IsShown() then Redraw() end
		end
		if not SyncTicker() then elapsed = 0 end
	end)
end
