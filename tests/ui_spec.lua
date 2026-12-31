-- Smoke test of the window with mocked frames, on an English and a German client:
-- recipes for all characters (list, gallery, tooltip, switch, scan, buying, settings tab) and what
-- is off outside English. Run from the repo root: lua5.1 tests/ui_spec.lua
-- luacheck: ignore 111 112 113 121 122 143 212 213

local function plain(text)
	return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "xx"))
end

local function run(locale)
	local env = setmetatable({}, { __index = _G })
	env._G = env
	local frames, timers, prints = {}, {}, {}
	local now = 100

	-- frames: scripts, texts, points, shown; every other method (a capital name) does nothing
	local methods = {}
	local function new(kind, name, parent)
		local f = setmetatable({ kind = kind, scripts = {}, shown = true, text = "", parent = parent, points = {}, kids = {} },
			{ __index = function(_, k)
				if methods[k] then return methods[k] end
				if type(k) == "string" and k:match("^%u") and not (k == "Left" or k == "Right" or k == "Middle" or k == "Mid") then return function() end end
			end })
		if name then env[name] = f end
		if parent and parent.kids then parent.kids[#parent.kids + 1] = f end
		frames[#frames + 1] = f
		return f
	end
	function methods.CreateFontString(f) return new("font", nil, f) end
	function methods.CreateTexture(f) return new("texture", nil, f) end
	function methods.GetFontString(f) f.fs = f.fs or new("font", nil, f) return f.fs end
	function methods.SetFontString(f, fs) f.fs = fs end
	function methods.SetScript(f, k, fn) f.scripts[k] = fn end
	function methods.GetScript(f, k) return f.scripts[k] end
	function methods.HookScript(f, k, fn)
		local old = f.scripts[k]
		f.scripts[k] = function(...) if old then old(...) end fn(...) end
	end
	function methods.IsShown(f) return f.shown end
	function methods.IsVisible(f) return f.shown end
	function methods.Show(f)
		if f.shown then return end
		f.shown = true
		if f.scripts.OnShow then f.scripts.OnShow(f) end
	end
	function methods.Hide(f)
		if not f.shown then return end
		f.shown = false
		if f.scripts.OnHide then f.scripts.OnHide(f) end
	end
	function methods.SetShown(f, on) if on then f:Show() else f:Hide() end end
	function methods.SetText(f, t)
		if f.fs then f.fs.text = t else f.text = t end
	end
	function methods.GetText(f) if f.fs then return f.fs.text end return f.text end
	function methods.SetTexture(f, t) f.tex = t end
	function methods.SetSize(f, w, h) f.w, f.h = w, h end
	function methods.SetWidth(f, w) f.w = w end
	function methods.SetHeight(f, h) f.h = h end
	function methods.GetWidth(f) return f.w or 100 end
	function methods.GetHeight(f) return f.h or (f.kind == "Frame" and 340 or 20) end
	-- about the game's small font: 6 px a letter
	function methods.GetStringWidth(f) return 6 * #(plain(f:GetText()):gsub("[\128-\191]", "")) end
	methods.GetUnboundedStringWidth = methods.GetStringWidth
	function methods.GetStringHeight() return 12 end
	function methods.IsTruncated() return false end
	function methods.GetFont() return "font", 12, "" end
	function methods.SetPoint(f, ...) f.points[#f.points + 1] = { ... } end
	function methods.ClearAllPoints(f) f.points = {} end
	function methods.GetPoint(f, i) return unpack(f.points[i or 1] or {}) end
	function methods.GetNumPoints(f) return #f.points end
	function methods.GetParent(f) return f.parent end
	function methods.GetChildren() return end
	function methods.GetRegions() return end
	function methods.GetFrameLevel() return 1 end
	function methods.GetEffectiveScale() return 1 end
	function methods.GetScale() return 1 end
	function methods.GetLeft() return 0 end
	function methods.GetTop() return 600 end
	function methods.GetRight() return 800 end
	function methods.GetBottom() return 0 end
	function methods.IsEnabled(f) return f.enabled ~= false end
	function methods.SetEnabled(f, on) f.enabled = on and true or false end
	function methods.Enable(f) f.enabled = true end
	function methods.Disable(f) f.enabled = false end
	function methods.HasFocus() return false end
	function methods.GetThumbTexture(f) f.thumb = f.thumb or new("texture") return f.thumb end

	env.CreateFrame = function(kind, name, parent) return new(kind, name, parent) end
	env.UIParent = new("Frame")
	env.UIParent.w, env.UIParent.h = 1920, 1080
	env.WorldFrame = new("Frame")
	env.AuctionHouseFrame = new("Frame")
	env.AuctionHouseFrame.w, env.AuctionHouseFrame.h = 800, 538
	env.AuctionHouseFrame.Tabs = {}
	env.AuctionHouseFrame.CloseButton = new("Button")

	-- the tooltip keeps its lines
	local tip = new("GameTooltip", "GameTooltip")
	tip.lines = {}
	function tip.GetName() return "GameTooltip" end
	local function addLine(text, right)
		local n = #tip.lines + 1
		tip.lines[n] = plain(text) .. (right and right ~= "" and (" || " .. plain(right)) or "")
		env["GameTooltipTextLeft" .. n] = env["GameTooltipTextLeft" .. n] or new("font")
	end
	function tip.NumLines() return #tip.lines end
	function tip.AddLine(_, text) addLine(text) end
	function tip.AddDoubleLine(_, a, b) addLine(a, b) end
	local function cleared()
		tip.lines = {}
		if tip.scripts.OnTooltipCleared then tip.scripts.OnTooltipCleared(tip) end
	end
	function tip.SetOwner() cleared() end
	function tip.SetItemByID() end
	function tip.SetHyperlink() end

	env.GameFontHighlightExtraSmall = {}
	env.hooksecurefunc = function() end
	env.GetLocale = function() return locale end
	env.GetTime = function() return now end
	env.GetBuildInfo = function() return "1.0", "7", "", 16001 end
	env.time = os.time
	env.date = os.date
	env.debugprofilestop = function() return 0 end
	env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
	env.tinsert, env.tremove, env.unpack = table.insert, table.remove, unpack
	env.strmatch = string.match
	env.UISpecialFrames, env.SlashCmdList, env.StaticPopupDialogs = {}, {}, {}
	env.InCombatLockdown = function() return false end
	env.IsModifiedClick = function() return false end
	env.IsAltKeyDown = function() return false end
	env.GetMoney = function() return 10000000 end
	env.GetCursorPosition = function() return 0, 0 end
	env.PlaySound = function() end
	env.print = function(m) prints[#prints + 1] = m end
	env.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
	local function flush()
		for _ = 1, 200 do
			local t = timers
			if #t == 0 then return end
			timers = {}
			now = now + 0.5
			for _, fn in ipairs(t) do fn() end
		end
	end

	env.UnitClass = function() return "Mage", "MAGE", 8 end
	env.UnitName = function() return "Aria" end
	env.GetRealmName = function() return "Gehennas" end
	env.UnitFactionGroup = function() return "Alliance" end
	env.UnitLevel = function() return 60 end
	env.GetProfessions = function() return 1 end
	env.GetProfessionInfo = function() return "Tailoring", 1, 100, 150, 0, 0, 197 end

	-- items: recipes 1 (skill 90), 2 (skill 120), 3 (blacksmithing 50); set pieces 501-503
	local items = {
		[1] = { "Pattern: Runecloth Bag", 9, 2, "", 90 }, [2] = { "Pattern: Mooncloth Bag", 9, 2, "", 120 },
		[3] = { "Plans: Mithril Spurs", 9, 4, "", 50 },
		[501] = { "Hero's Helm", 4, 1, "INVTYPE_HEAD" }, [502] = { "Hero's Boots", 4, 1, "INVTYPE_FEET" },
		[503] = { "Hero's Gloves", 4, 1, "INVTYPE_HAND" },
	}
	env.C_Item = {
		GetItemInfoInstant = function(id)
			local it = items[id]
			if not it then return end
			return id, "", "", it[4], 134400, it[2], it[3]
		end,
		GetItemInfo = function(id)
			local it = items[id]
			if not it then return end
			return it[1], "|cffffffff|Hitem:" .. id .. "|h[" .. it[1] .. "]|h|r", 1, 1, 1, "", "", 1, it[4], 134400, 5, it[2], it[3], 0
		end,
		GetItemSubClassInfo = function(_, sub) return ({ [2] = "Tailoring", [4] = "Blacksmithing" })[sub] end,
		RequestLoadItemDataByID = function() end,
		IsItemDataCachedByID = function() return true end,
		GetItemIconByID = function() return 134400 end,
		GetItemSetInfo = function() end,
	}
	env.ITEM_MIN_SKILL = "Requires %s (%d)"
	env.C_TooltipInfo = {
		GetItemByID = function(id)
			local it = items[id]
			if not it then return end
			return { lines = { { leftText = it[1] }, { leftText = ("Requires %s (%d)"):format(id == 3 and "Blacksmithing" or "Tailoring", it[5] or 1) } } }
		end,
	}
	env.C_TransmogCollection = {
		GetCategoryAppearances = function(cat)
			return cat == 1 and { { visualID = 1501 }, { visualID = 1502 }, { visualID = 1503 } } or {}
		end,
		GetAllAppearanceSources = function(v) return { v + 1000 } end,
		GetSourceInfo = function(s) return { itemID = s - 2000, visualID = s - 1000, isCollected = false } end,
		GetItemInfo = function(id) return id + 1000, id + 2000 end,
	}
	local browse, bids
	env.C_AuctionHouse = {
		IsThrottledMessageSystemReady = function() return true end,
		SendBrowseQuery = function(q) browse = q end,
		SendSearchQuery = function() end,
		HasSearchResults = function() return true end,
		GetNumItemSearchResults = function() return 1 end,
		GetItemSearchResultInfo = function(key) return { auctionID = 77, buyoutAmount = 500, itemKey = key } end,
		PlaceBid = function(id) bids = id end,
		MakeItemKey = function(id) return { itemID = id } end,
	}

	-- the auction house tab library: only what CreateTab needs
	local function load(file, ...)
		local chunk = assert(loadfile(file))
		setfenv(chunk, env)
		return chunk(...)
	end
	load("Libs/LibStub/LibStub.lua")
	local tabs = env.LibStub:NewLibrary("LibAHTab-1-0", 1)
	function tabs.DoesIDExist() return false end
	function tabs.CreateTab() end
	function tabs.GetButton() return nil end
	load("Libs/BencepoUI/BencepoUI.lua", "TransmogSweep", {})

	local function char(class, faction, profs)
		return { c = class, f = faction, l = 60, t = os.time(), p = profs }
	end
	local function entry(id)
		return { kind = "recipe", source = "r" .. id, id = id, key = { itemID = id }, link = "[" .. items[id][1] .. "]",
			name = items[id][1], icon = 134400, quality = 1, class = 9, sub = items[id][3], req = 0, price = 100 * id, vendor = 0, n = 1 }
	end
	env.TransmogSweepDB = {
		recipeAlts = true, mode = "recipe", gallery = false, learnableOnly = false, setToast = true,
		recipeKnown = {},
		alts = { v = 1, chars = {
			["Aria-Gehennas"] = char("MAGE", "Alliance", { [2] = { 100, 150 } }),
			["Mira-Gehennas"] = char("PRIEST", "Alliance", { [2] = { 300, 300 } }),
			["Mirko-Gehennas"] = char("PRIEST", "Alliance", { [2] = { 80, 150 }, [4] = { 200, 225 } }),
			["Tavi-Gehennas"] = char("ROGUE", "Horde", { [2] = { 300, 300 } }),
		} },
		last = { v = 2, at = os.time(), listed = 1, items = { [7001] = { source = 7001, visual = 6001, id = 501, key = { itemID = 501 },
			link = "[Plain Cap]", name = "Plain Cap", icon = 134400, quality = 2, class = 4, sub = 1, inv = "INVTYPE_HEAD", req = 0,
			price = 100, vendor = 0, n = 1, tip = "missing" } } },
		lastRecipe = { v = 1, at = os.time(), char = "Aria-Gehennas", listed = 2, src = "own", subs = { [2] = true },
			items = { r1 = entry(1), r2 = entry(2) } },
		setItems = { [999] = "0\tOld English Name" },
	}

	local ns = {}
	for _, file in ipairs({ "Locales.lua", "Locales.deDE.lua", "WhatsNew.lua", "LookText.lua", "AltRecipes.lua", "AltView.lua",
		"TransmogSweep.lua" }) do
		load(file, "TransmogSweep", ns)
	end
	local L, db = ns.L, env.TransmogSweepDB

	local events
	for _, f in ipairs(frames) do
		if f.scripts.OnEvent and f.scripts.OnUpdate then events = f end
	end
	local function fire(event, ...) events.scripts.OnEvent(events, event, ...) end
	local function tick(n)
		for _ = 1, n or 1 do
			now = now + 1
			events.scripts.OnUpdate(events, 1)
			flush()
		end
	end
	fire("ADDON_LOADED", "TransmogSweep")
	ns.Alts.settled = true
	fire("AUCTION_HOUSE_SHOW")
	flush()
	local ui = env.TransmogSweepFrame
	ui.shown = false
	ui.list.w, ui.list.h = 784, 340
	ui:Show()
	flush()
	assert(#prints == 0, table.concat(prints, "\n"))

	local function rows()
		local out = {}
		for _, f in ipairs(ui.rows) do
			if f.shown and f.e then out[#out + 1] = f end
		end
		return out
	end
	local function names()
		local out = {}
		for _, r in ipairs(rows()) do out[#out + 1] = r.e.source end
		return table.concat(out, ",")
	end
	local function letters(holder)
		local out = {}
		for _, d in ipairs(holder.dots) do
			if d.shown then out[#out + 1] = d.letter:GetText() .. (d.q.shown and "?" or "") end
		end
		if holder.more.shown then out[#out + 1] = holder.more:GetText() end
		return table.concat(out, " ")
	end

	-- the list: who needs what, the other faction left out
	assert(names() == "r1,r2", names())
	local first, second = rows()[1], rows()[2]
	assert(first.who.shown and letters(first.who) == "A Ma? Mk?", letters(first.who))
	assert(letters(second.who) == "Ma? A Mk?", letters(second.who))
	assert(second.who.miss[1]:GetText() == "20" and second.who.miss[2]:GetText() == "40")
	assert(first.who.w <= 112 and second.who.w <= 112, second.who.w)
	assert(first.level:GetText() == "" and ui.headers.level.label:GetText() == L["For"])
	assert(ui.info:GetText():find(L["Scan again for %s"]:format("Blacksmithing"), 1, true), ui.info:GetText())

	-- tooltip block
	first.scripts.OnEnter(first)
	local text = table.concat(tip.lines, "\n")
	assert(text:find(L["Who can learn it"], 1, true) and text:find("Mira", 1, true) and not text:find("Tavi", 1, true), text)
	assert(text:find(L["Not checked yet: open the Recipes list on %s"]:format("Mirko"), 1, true), text)
	assert(not text:find(L["Recipe not learned"], 1, true))

	-- gallery: at most two dots, from three one and "+n"
	db.gallery = true
	ui.scripts.OnSizeChanged(ui)
	local tile
	for _, t in ipairs(ui.tiles) do
		if t.shown and t.e and t.e.source == "r1" then tile = t end
	end
	assert(tile and tile.who.shown and letters(tile.who) == "A +2", tile and letters(tile.who))
	assert(tile.who.w <= 40, tile.who.w)
	db.gallery = false
	ui.scripts.OnSizeChanged(ui)

	-- scan: the professions of all characters listed
	ui.scan.scripts.OnClick(ui.scan)
	tick(1)
	local subs = {}
	for _, c in ipairs(browse.itemClassFilters) do subs[#subs + 1] = c.subClassID end
	table.sort(subs)
	assert(table.concat(subs, ",") == "2,4", table.concat(subs, ","))
	env.C_AuctionHouse.GetBrowseResults = function()
		local out = {}
		for id = 1, 3 do out[#out + 1] = { itemKey = { itemID = id }, minPrice = 100 * id, totalQuantity = 1 } end
		return out
	end
	env.C_AuctionHouse.GetItemKeyInfo = function(key) return { itemName = items[key.itemID][1] } end
	env.C_AuctionHouse.HasFullBrowseResults = function() return true end
	db.recipeKnown["Aria-Gehennas"] = { [1] = true } -- known here, the others still need it
	fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	tick(5)
	assert(#prints == 0, table.concat(prints, "\n"))
	assert(names() == "r1,r2,r3", names())
	assert(letters(rows()[1].who) == "Ma? Mk?", letters(rows()[1].who))
	assert(db.lastRecipe.subs[4] and db.lastRecipe.items.r1 and db.lastRecipe.items.r1.who == nil)

	-- "Learnable now": someone can learn it now
	db.learnableOnly = true
	ui.scripts.OnSizeChanged(ui)
	ns.SetRecipeAlts(false)
	assert(names() == "", names()) -- this character: 1 known, 2 needs more skill
	ns.SetRecipeAlts(true)
	assert(names() == "r1,r2,r3", names())

	-- buying: one copy is for one character; the row is gone until the next scan
	local row = rows()[1]
	row.scripts.OnClick(row, "LeftButton")
	tick(1)
	fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 1 })
	tick(2)
	ui.buy.scripts.OnClick(ui.buy)
	assert(bids == 77, tostring(bids))
	fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
	assert(db.bought["r1@Mira-Gehennas"] and not db.bought["r1@Mirko-Gehennas"] and not db.bought["r1@Aria-Gehennas"])
	assert(not db.bought["r1@Tavi-Gehennas"])
	assert(prints[#prints]:find("Mira", 1, true) and not prints[#prints]:find("Mirko", 1, true), prints[#prints])
	ns.SetRecipeAlts(false)
	ns.SetRecipeAlts(true)
	assert(names() == "r2,r3", names())

	-- settings tab "Characters": all characters, this one cannot be forgotten
	env.SlashCmdList.TRANSMOGSWEEP("menu")
	local win = env.TransmogSweepSettingsFrame
	win:SelectTab("chars")
	win:Refresh()
	local list = ns.AltView.settingsRows
	assert(#list == 4 and win.w >= 520, #list)
	assert(plain(list[1].name:GetText()) == "Aria 60" and list[1].del.enabled == false and list[1].seen:GetText() == L["this one"])
	assert(list[2].del.enabled == true and list[2].seen:GetText() == L["today"])
	assert(list[4].c.key == "Tavi-Gehennas") -- other faction: listed here
	list[4].del.scripts.OnClick(list[4].del)
	local ok
	for _, f in ipairs(frames) do
		if f.okButton and f.shown then ok = f.okButton end
	end
	ok.scripts.OnClick(ok)
	assert(not db.alts.chars["Tavi-Gehennas"] and not list[4].shown)

	-- the colour filter and name sets need English names
	local english = locale == "enUS"
	ui.modeMog.scripts.OnClick(ui.modeMog)
	assert(ui.color.shown == english)
	-- the search finds a look by another item that has it, a moment later (LookText.lua, #19)
	local info = env.C_TransmogCollection.GetSourceInfo
	env.C_TransmogCollection.GetSourceInfo = function(s) return { itemID = 1, name = "Zebra Cap", visualID = s - 1000, isCollected = false } end
	db.classOnly, db.unique, db.search = false, false, "zebra"
	ui.scripts.OnSizeChanged(ui)
	ui.modePet.scripts.OnClick(ui.modePet)
	ui.modeMog.scripts.OnClick(ui.modeMog)
	assert(names() == "", names())
	for _ = 1, 5 do flush() end
	assert(names() == "7001", "found by the other item's name: " .. names())
	db.search = ""
	env.C_TransmogCollection.GetSourceInfo = info
	db.color = "red"
	ui.modeSet.scripts.OnClick(ui.modeSet)
	for _ = 1, 20 do flush() end
	ui.scripts.OnSizeChanged(ui)
	local set
	for _, r in ipairs(ui.rows) do
		if r.shown and r.e and r.e.kind == "set" then set = r.e end
	end
	assert(db.color == "red")
	if english then
		assert(db.setItems[501] == "0\tHero's Helm" and db.setsReadAt and not db.setItemsOther)
		-- the set is judged and complete: the toast comes on English only
	else
		assert(not set, "no name set outside English")
		assert(db.setItems[999] == "0\tOld English Name" and db.setItems[501] == nil and not db.setsReadAt)
		assert(db.setItemsOther.deDE[501] and db.setsReadAt_deDE)
	end
	-- the last pieces learned
	env.C_TransmogCollection.GetSourceInfo = function(s) return { itemID = s - 2000, visualID = s - 1000, isCollected = true } end
	for _, source in ipairs({ 2501, 2502, 2503 }) do fire("TRANSMOG_COLLECTION_SOURCE_ADDED", source) end
	for _ = 1, 10 do flush() end
	local toasted = next(db.setsDone) ~= nil
	assert(toasted == english, "set complete only with English names")
	assert(#prints == 1, table.concat(prints, "\n")) -- the purchase line only: no Lua error
end

run("enUS")
run("deDE")
print("ui_spec: ok")
