-- TransmogSweep: recipes for alts, what is shown: the switch, the dots, the tooltip block and the
-- settings tab "Characters". The data is in AltRecipes.lua (ns.Alts).
-- Copyright (c) 2026 Bencepo. All rights reserved. See LICENSE.

local _, ns = ...
local L = ns.L
local A = ns.Alts

local V = { list = {}, labels = {}, byKey = {},
	-- list entry -> who it is for; not on the entries: those are saved with the scan
	of = setmetatable({}, { __mode = "k" }) }
ns.AltView = V

local ICONS = "Interface\\AddOns\\TransmogSweep\\Icons\\"
local ART = "Interface\\AddOns\\TransmogSweep\\Libs\\BencepoUI\\art\\"
local RECIPE_CLASS = 9
local CELL_WIDTH = 112 -- the "For" column

local function Global(name) return _G[name] end

local CLASS_COLORS = {
	WARRIOR = { 0.78, 0.61, 0.43 }, PALADIN = { 0.96, 0.55, 0.73 }, HUNTER = { 0.67, 0.83, 0.45 },
	ROGUE = { 1, 0.96, 0.41 }, PRIEST = { 1, 1, 1 }, SHAMAN = { 0, 0.44, 0.87 },
	MAGE = { 0.25, 0.78, 0.92 }, WARLOCK = { 0.53, 0.53, 0.93 }, DRUID = { 1, 0.49, 0.04 },
}

local function ClassColor(class)
	local all = Global("RAID_CLASS_COLORS")
	local c = all and class and all[class]
	if c then return c.r, c.g, c.b end
	local own = class and CLASS_COLORS[class] or nil
	if own then return own[1], own[2], own[3] end
	return 0.65, 0.65, 0.65
end

local function Hex(r, g, b)
	return ("|cff%02x%02x%02x"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

-- env: { db = function, C = colours, Flat, Tip, charKey = function, professions = function, changed = function }
function V.Setup(env) V.env = env end

-- Is the list "all my characters"? Not with data written by a newer version.
function V.On()
	local db = V.env.db()
	return db.recipeAlts == true and A.Store(db) ~= nil
end

-- The characters listed, read again (once per list build).
function V.Refresh()
	V.list = A.Listed(V.env.db(), V.env.charKey())
	V.labels = A.Initials(V.list)
	wipe(V.byKey)
	for _, c in ipairs(V.list) do V.byKey[c.key] = c end
end

-- The recipe subclasses the list and its scan cover.
function V.Subs()
	local subs = {}
	for sub in pairs(V.env.professions()) do subs[sub] = true end
	if V.On() then
		V.Refresh()
		for sub in pairs(A.Subs(V.list)) do subs[sub] = true end
	end
	return subs
end

-- A profession's name in the client's language, by its item subclass.
function V.ProfName(sub)
	local mine = V.env.professions()[sub]
	if mine then return mine.name end
	local get = (C_Item and C_Item.GetItemSubClassInfo) or Global("GetItemSubClassInfo")
	return (get and get(RECIPE_CLASS, sub)) or "?"
end

-- Professions wanted that a scan of subs did not read, as names; nil: all read.
function V.NotScanned(subs)
	if not subs then return nil end
	local names = {}
	for sub in pairs(V.Subs()) do
		if not subs[sub] then names[#names + 1] = V.ProfName(sub) end
	end
	if not names[1] then return nil end
	table.sort(names)
	return table.concat(names, ", ")
end

-- Who a list entry is for (kept in V.of[e]). e.rs: its tooltip as this character read it.
function V.Who(e)
	local db = V.env.db()
	if e.bind == nil then e.bind = select(14, C_Item.GetItemInfo(e.id)) end
	local rs = e.rs
	local mine = V.env.professions()[e.sub]
	local who = A.Candidates(db, { id = e.id, sub = e.sub, skill = rs.skill or 0, bind = e.bind, req = rs.req,
		source = e.source, blocked = mine ~= nil and not rs.canLearn and not rs.known },
		V.env.charKey(), db.hideBought)
	V.of[e] = who
	return who
end

-- For sorting the "For" column: learnable now first, then by the least skill missing.
function V.SortValue(e)
	local who = V.of[e]
	if not who then return math.huge end
	if who.now[1] then return 0 end
	local first = who.later[1]
	return first and first.missing or math.huge
end

---------------------------------------------------------------------------
-- A dot: class colour with the initial, filled (can learn now) or a dashed ring (later), with "?"
-- while the character has not checked the recipe itself.
---------------------------------------------------------------------------

local function Font(fs, size, flags)
	fs:SetFont(Global("STANDARD_TEXT_FONT") or "Fonts\\FRIZQT__.TTF", size, flags or "")
end

local function NewDot(parent, size)
	local d = CreateFrame("Frame", nil, parent)
	d:SetSize(size, size)
	d.size = size
	d.tex = d:CreateTexture(nil, "ARTWORK")
	d.tex:SetAllPoints()
	d.letter = d:CreateFontString(nil, "OVERLAY")
	d.letter:SetPoint("CENTER", 0, 0)
	d.qbg = d:CreateTexture(nil, "OVERLAY", nil, 1)
	d.qbg:SetTexture(ICONS .. "dot")
	d.qbg:SetVertexColor(0, 0, 0, 1)
	d.qbg:SetSize(11, 11)
	d.qbg:SetPoint("CENTER", d, "TOPRIGHT", -1, -2)
	d.q = d:CreateFontString(nil, "OVERLAY")
	d.q:SetDrawLayer("OVERLAY", 2) -- above its dark circle
	Font(d.q, 10)
	d.q:SetPoint("CENTER", d.qbg, "CENTER", 0, 0)
	d.q:SetTextColor(1, 0.82, 0)
	d.q:SetText("?")
	return d
end

-- state: "now", "later" or "known" (a tick)
local function PaintDot(d, who, state)
	local c = V.byKey[who.key]
	local r, g, b = ClassColor(c and c.class or who.class)
	local label = V.labels[who.key] or "?"
	if state == "known" then
		d.tex:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
		d.tex:SetDesaturated(true)
		d.tex:SetVertexColor(1, 1, 1, 0.8)
		d.letter:SetText("")
	else
		d.tex:SetDesaturated(false)
		d.tex:SetTexture(ICONS .. (state == "now" and "dot" or "dot_later"))
		d.tex:SetVertexColor(r, g, b, 1)
		-- two letters a point smaller, so they stay inside the dot
		Font(d.letter, #label > 1 and label:find("^[%z\1-\127\194-\244][\128-\191]*.") and 9 or 10)
		if state == "now" then d.letter:SetTextColor(0.08, 0.06, 0.1) else d.letter:SetTextColor(r, g, b) end
		d.letter:SetText(label)
	end
	local unsure = state ~= "known" and not who.sure
	d.qbg:SetShown(unsure)
	d.q:SetShown(unsure)
	d:Show()
end

local function NewHolder(parent)
	local h = CreateFrame("Frame", nil, parent)
	h.dots, h.glass, h.miss = {}, {}, {}
	h.more = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	h.more:SetTextColor(unpack(V.env.C.muted))
	return h
end

local function HideAll(h)
	for _, d in ipairs(h.dots) do d:Hide() end
	for i, t in ipairs(h.glass) do
		t:Hide()
		h.miss[i]:Hide()
	end
	h.more:Hide()
end

-- The dots of who lacks the recipe, from x = 0; returns their width. max: more than that many
-- show max - 1 and "+n". hourglass: how many of the later ones get "hourglass, skill missing".
local function Layout(h, who, size, max, hourglass)
	HideAll(h)
	local list = who.lacking
	local shown = #list > max and max - 1 or #list
	local x, glasses = 0, 0
	for i = 1, shown do
		local e = list[i]
		local d = h.dots[i]
		if not d then
			d = NewDot(h, size)
			h.dots[i] = d
		end
		PaintDot(d, e, i <= #who.now and "now" or "later")
		d:ClearAllPoints()
		d:SetPoint("LEFT", h, "LEFT", x, 0)
		x = x + size + (e.sure and 2 or 4)
		if e.missing and glasses < hourglass then
			glasses = glasses + 1
			local t, fs = h.glass[glasses], h.miss[glasses]
			if not t then
				t = h:CreateTexture(nil, "ARTWORK")
				t:SetTexture(ART .. "hourglass")
				t:SetSize(11, 11)
				t:SetVertexColor(unpack(V.env.C.muted))
				fs = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
				fs:SetTextColor(unpack(V.env.C.muted))
				h.glass[glasses], h.miss[glasses] = t, fs
			end
			t:ClearAllPoints()
			t:SetPoint("LEFT", h, "LEFT", x, 0)
			fs:SetText(tostring(e.missing))
			fs:ClearAllPoints()
			fs:SetPoint("LEFT", t, "RIGHT", 1, 0)
			t:Show()
			fs:Show()
			x = x + 12 + math.ceil(fs:GetStringWidth()) + 4
		end
	end
	if #list > shown then
		h.more:SetText("+" .. (#list - shown))
		h.more:ClearAllPoints()
		h.more:SetPoint("LEFT", h, "LEFT", x, 0)
		h.more:Show()
		x = x + math.ceil(h.more:GetStringWidth()) + 2
	end
	return math.max(x - 2, 1)
end

-- The "For" cell of a row, centred in the column whose right edge is at `right` (from the row's).
-- who nil: hidden.
function V.DrawCell(row, who, right)
	local h = row.who
	if not who then
		if h then h:Hide() end
		return
	end
	if not h then
		h = NewHolder(row)
		h:SetHeight(20)
		row.who = h
	end
	-- four and more: the first two and "+n"; every waiting one with its number, as far as they fit
	local glasses = 3
	local width = Layout(h, who, 18, 3, glasses)
	while width > CELL_WIDTH and glasses > 0 do
		glasses = glasses - 1
		width = Layout(h, who, 18, 3, glasses)
	end
	h:SetWidth(width)
	h:ClearAllPoints()
	h:SetPoint("CENTER", row, "RIGHT", right - CELL_WIDTH / 2, 0)
	h:Show()
end

-- The dots at the top left of a gallery tile: at most two (from three: one and "+n").
function V.DrawTile(tile, who)
	local h = tile.who
	if not who then
		if h then h:Hide() end
		return
	end
	if not h then
		h = NewHolder(tile)
		h:SetHeight(17)
		h:SetPoint("TOPLEFT", 4, -4)
		tile.who = h
	end
	h:SetWidth(Layout(h, who, 17, 2, 0))
	h:Show()
end

---------------------------------------------------------------------------
-- The tooltip block "Who can learn it"
---------------------------------------------------------------------------

-- the dots sit on the tooltip's own lines, over a transparent spacer; hidden with the tooltip
local tipDots, tipUsed, tipHooked = {}, 0, false

local function HideTipDots()
	for _, d in ipairs(tipDots) do d:Hide() end
	tipUsed = 0
end

local function TipDot(tip, who, state)
	tipUsed = tipUsed + 1
	local d = tipDots[tipUsed]
	if not d then
		d = NewDot(tip, 15)
		tipDots[tipUsed] = d
	end
	local name, n = tip:GetName(), tip:NumLines()
	local line = name and n and Global(name .. "TextLeft" .. n)
	if not line then return end
	PaintDot(d, who, state)
	d:ClearAllPoints()
	d:SetPoint("LEFT", line, "LEFT", 0, 0)
end

function V.Tooltip(tip, who)
	if not who then return end
	if not tipHooked then
		tipHooked = true
		tip:HookScript("OnTooltipCleared", HideTipDots)
		tip:HookScript("OnHide", HideTipDots)
	end
	HideTipDots()
	local muted = V.env.C.muted
	local space = "|T" .. ICONS .. "blank:14:18|t "
	tip:AddLine(" ")
	tip:AddLine(L["Who can learn it"], 0.80, 0.50, 1)
	local function Add(e, state, text)
		local c = V.byKey[e.key]
		local r, g, b = ClassColor(c and c.class or e.class)
		tip:AddDoubleLine(space .. Hex(r, g, b) .. e.name .. "|r  " .. text, e.rank and tostring(e.rank) or "",
			1, 1, 1, muted[1], muted[2], muted[3])
		TipDot(tip, e, state)
		if state ~= "known" and not e.sure then
			tip:AddLine(space .. (who.req and L["Not checked: %s"]:format(who.req) or L["Not checked yet: open the Recipes list on %s"]:format(e.name)),
				muted[1], muted[2], muted[3])
		end
	end
	for _, e in ipairs(who.now) do Add(e, "now", L["now"]) end
	for _, e in ipairs(who.later) do
		Add(e, "later", e.missing and L["%d skill to go"]:format(e.missing) or L["cannot learn it yet"])
	end
	for _, e in ipairs(who.known) do Add(e, "known", L["knows it"]) end
end

---------------------------------------------------------------------------
-- The switch "this character / all my characters": a pill with two symbols
---------------------------------------------------------------------------

local function Pill(parent, layer, sub, x, y, w, h)
	local p = {}
	local coords = { { 0, 0.25 }, { 0.25, 0.75 }, { 0.75, 1 } }
	for i = 1, 3 do
		local t = parent:CreateTexture(nil, layer, nil, sub)
		t:SetTexture(ART .. "pill")
		t:SetTexCoord(coords[i][1], coords[i][2], 0, 1)
		t:SetHeight(h)
		p[i] = t
	end
	local cap = h / 2
	p[1]:SetWidth(cap)
	p[3]:SetWidth(cap)
	p[2]:SetWidth(w - h)
	local pill = {}
	function pill.Move(at)
		for i = 1, 3 do p[i]:ClearAllPoints() end
		p[1]:SetPoint("TOPLEFT", parent, "TOPLEFT", at, y)
		p[2]:SetPoint("TOPLEFT", parent, "TOPLEFT", at + cap, y)
		p[3]:SetPoint("TOPLEFT", parent, "TOPLEFT", at + w - cap, y)
	end
	function pill.Color(c)
		for i = 1, 3 do p[i]:SetVertexColor(c[1], c[2], c[3], 1) end
	end
	pill.Move(x)
	return pill
end

-- onPick(alts) on a click of the other side. sw:Sync(alts, enabled) paints it.
function V.Switch(parent, onPick)
	local C = V.env.C
	local sw = CreateFrame("Frame", nil, parent)
	sw:SetSize(84, 26)
	local rim = Pill(sw, "BACKGROUND", 1, 0, 0, 84, 26)
	local track = Pill(sw, "BACKGROUND", 2, 1, -1, 82, 24)
	local ring = Pill(sw, "BACKGROUND", 3, 2, -2, 40, 22)
	local thumb = Pill(sw, "BACKGROUND", 4, 3, -3, 38, 20)
	local sides = {}
	local function Paint()
		rim.Color(C.line)
		track.Color(C.panel)
		ring.Color(C.accent)
		thumb.Color(C.accentDim)
		for _, s in ipairs(sides) do
			local c = (s.alts == sw.alts and C.accent) or (s.hover and C.text) or C.muted
			s.icon:SetVertexColor(c[1], c[2], c[3], 1)
		end
	end
	for i, def in ipairs({
		{ alts = false, icon = ICONS .. "person", tip = L["This character"], text = L["Recipes this character has not learned yet."] },
		{ alts = true, icon = ART .. "users", tip = L["All my characters"],
			text = L["Recipes one of your characters still needs: same realm and faction, so you can mail them. A character appears after logging in on it once."] },
	}) do
		local b = CreateFrame("Button", nil, sw)
		b:SetSize(42, 26)
		b:SetPoint("LEFT", sw, "LEFT", (i - 1) * 42, 0)
		local icon = b:CreateTexture(nil, "ARTWORK")
		icon:SetTexture(def.icon)
		icon:SetSize(16, 16)
		icon:SetPoint("CENTER")
		local side = { alts = def.alts, icon = icon, b = b }
		sides[i] = side
		V.env.Tip(b, def.tip, def.text)
		b:HookScript("OnEnter", function() side.hover = true Paint() end)
		b:HookScript("OnLeave", function() side.hover = false Paint() end)
		b:SetScript("OnClick", function()
			if def.alts ~= sw.alts then onPick(def.alts) end
		end)
	end
	sw.sides = sides
	function sw:Sync(alts, enabled)
		self.alts = alts and true or false
		ring.Move(self.alts and 42 or 2)
		thumb.Move(self.alts and 43 or 3)
		for _, s in ipairs(sides) do s.b:SetEnabled(enabled and true or false) end
		self:SetAlpha(enabled and 1 or 0.45)
		Paint()
	end
	sw:Sync(false, true)
	return sw
end

---------------------------------------------------------------------------
-- Settings: the tab "Characters"
---------------------------------------------------------------------------

local function Seen(t)
	local days = math.floor((time() - (t or time())) / 86400)
	if days < 1 then return L["today"] end
	if days < 2 then return L["yesterday"] end
	if days < 14 then return L["%d days"]:format(days) end
	if days < 60 then return L["%d weeks"]:format(math.floor(days / 7)) end
	return L["%d months"]:format(math.floor(days / 30))
end

local function Professions(c)
	if not c.profs then return nil end
	local parts = {}
	for sub = 1, 11 do
		local p = c.profs[sub]
		if p then parts[#parts + 1] = V.ProfName(sub) .. " " .. (p[1] or 0) end
	end
	return parts[1] and table.concat(parts, " · ") or L["No profession with recipes"]
end

-- The question before a character is forgotten.
function V.AskForget(c)
	local UI = _G.LibStub("BencepoUI-1.0")
	local f
	local function Left() if f then f.text:SetJustifyH("LEFT") end end
	f = UI:Confirm(V.env.C, {
		key = "TransmogSweepForget",
		title = L["Forget %s?"]:format(c.name),
		text = L["Removes its professions and known recipes from TransmogSweep. It comes back when you log in on %s again."]:format(c.name),
		accept = L["Forget"],
		onAccept = function()
			Left()
			A.Forget(V.env.db(), c.key)
			V.env.changed()
		end,
		onCancel = Left,
	})
	-- centred as sketched; the frame is shared, so set back once answered
	if f then f.text:SetJustifyH("CENTER") end
	return f
end

local ROW_MIN = 38

-- w: the settings window (BencepoUI), with its tab "chars" selected for new sections.
function V.Settings(w, width)
	local C = V.env.C
	local sec = w:Section("characters", L["Characters"], 100, "users")
	local cardW = width - 24
	local card = CreateFrame("Frame", nil, sec, "BackdropTemplate")
	card:SetPoint("TOPLEFT", sec, "TOPLEFT", 12, -6)
	card:SetWidth(cardW)
	V.env.Flat(card, C.panel, C.line)
	local note = sec:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	note:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 0, -8)
	note:SetWidth(cardW)
	note:SetJustifyH("CENTER")
	note:SetTextColor(unpack(C.muted))
	note:SetText(L["A character appears after logging in on it once."])
	local rows = {}
	local function NewRow(i)
		local row = CreateFrame("Frame", nil, card)
		row:SetWidth(cardW - 2)
		row.dot = NewDot(row, 24)
		row.dot:SetPoint("LEFT", 9, 0)
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.name:SetPoint("LEFT", 43, 7)
		row.name:SetWidth(136)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.realm = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.realm:SetPoint("LEFT", 43, -8)
		row.realm:SetWidth(136)
		row.realm:SetJustifyH("LEFT")
		row.realm:SetWordWrap(false)
		row.realm:SetTextColor(unpack(C.muted))
		row.profs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.profs:SetPoint("LEFT", 186, 0)
		row.profs:SetWidth(cardW - 186 - 112)
		row.profs:SetJustifyH("LEFT")
		row.seen = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.seen:SetPoint("RIGHT", -40, 0)
		row.seen:SetWidth(68)
		row.seen:SetJustifyH("RIGHT")
		row.seen:SetTextColor(unpack(C.muted))
		row.del = CreateFrame("Button", nil, row, "BackdropTemplate")
		row.del:SetSize(24, 24)
		row.del:SetPoint("RIGHT", -8, 0)
		V.env.Flat(row.del, C.panel, C.line)
		local ic = row.del:CreateTexture(nil, "ARTWORK")
		ic:SetTexture(ART .. "trash")
		ic:SetSize(14, 14)
		ic:SetPoint("CENTER")
		ic:SetVertexColor(unpack(C.muted))
		row.del:HookScript("OnEnter", function() ic:SetVertexColor(unpack(C.accent)) end)
		row.del:HookScript("OnLeave", function() ic:SetVertexColor(unpack(C.muted)) end)
		V.env.Tip(row.del, L["Forget"], nil)
		row.del:SetScript("OnClick", function()
			if row.c then V.AskForget(row.c) end
		end)
		if i > 1 then
			local line = row:CreateTexture(nil, "ARTWORK")
			line:SetColorTexture(C.line[1], C.line[2], C.line[3], 0.45)
			line:SetHeight(1)
			line:SetPoint("TOPLEFT")
			line:SetPoint("TOPRIGHT")
		end
		rows[i] = row
		return row
	end
	local function Fill()
		local list = A.List(V.env.db())
		local current = V.env.charKey()
		local keep, labels, byKey = V.list, V.labels, V.byKey
		V.list, V.labels, V.byKey = list, A.Initials(list), {}
		local y = 1
		for i, c in ipairs(list) do
			local row = rows[i] or NewRow(i)
			row.c = c
			V.byKey[c.key] = c
			PaintDot(row.dot, { key = c.key, class = c.class, sure = true }, "now")
			local r, g, b = ClassColor(c.class)
			row.name:SetText(Hex(r, g, b) .. c.name .. "|r " .. Hex(C.muted[1], C.muted[2], C.muted[3]) .. (c.level or "") .. "|r")
			local faction = c.faction and (Global("FACTION_" .. c.faction:upper()) or c.faction)
			-- the game can give no realm name
			local realm = c.realm or ""
			row.realm:SetText(realm .. (faction and ((realm ~= "" and " · " or "") .. faction) or ""))
			ns.FitLine(row.realm)
			local text = Professions(c)
			row.profs:SetText(text or L["Professions not read yet"])
			row.profs:SetTextColor(unpack(text and C.text or C.muted))
			row.seen:SetText(c.key == current and L["this one"] or Seen(c.seen))
			local own = c.key == current
			row.del:SetEnabled(not own)
			row.del:SetAlpha(own and 0.25 or 1)
			local h = math.max(ROW_MIN, math.ceil(row.profs:GetStringHeight() or 0) + 12)
			row:SetHeight(h)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -y)
			row:Show()
			y = y + h
		end
		for i = #list + 1, #rows do
			rows[i]:Hide()
			rows[i].c = nil
		end
		V.list, V.labels, V.byKey = keep, labels, byKey
		card:SetHeight(y + 1)
		card:SetShown(#list > 0)
		local height = y + 1 + 36
		if sec.h ~= height then
			sec.h = height
			w:Relayout()
		end
	end
	V.settingsRows = rows
	w:OnRefresh(Fill)
	return sec
end
