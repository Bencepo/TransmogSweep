-- TransmogSweep: recipes for alts, the data (shown by AltView.lua)
-- Copyright (c) 2026 Bencepo. All rights reserved. See LICENSE.
--
-- db.alts = { v = 1, chars = { ["Name-Realm"] = {
--     c = class file, f = faction, l = level, t = time() last seen,
--     p = { [recipe subclass] = { rank, max } },   -- nil: professions not read yet
--     s = { [itemID] = true },                     -- recipes its tooltip did not call known
-- } } }
-- Recipes a character knows stay where they were: db.recipeKnown["Name-Realm"][itemID].

local _, ns = ...

local A = { VERSION = 1 }
ns.Alts = A
-- true from a few seconds after login: only then "no profession" is believed (skill lines load late)
A.settled = false

local BIND_ON_PICKUP = 1

-- The stored characters. nil: written by a newer version, left untouched.
function A.Store(db)
	local s = db.alts
	if type(s) ~= "table" or type(s.v) ~= "number" or (s.v <= A.VERSION and type(s.chars) ~= "table") then
		s = { v = A.VERSION, chars = {} }
		db.alts = s
	end
	if s.v > A.VERSION then return nil end
	return s.chars
end

-- "Name-Realm" -> name, realm (character names have no hyphen, realm names can)
local function Split(key)
	local name, realm = key:match("^([^-]+)%-(.*)$")
	return name or key, realm or ""
end

-- info: { class, faction, level }. profs: recipe subclass -> { rank, max } (as MyProfessions gives
-- them), nil: not read. An empty list replaces stored professions only once settled.
function A.Update(db, key, info, profs, now)
	local chars = A.Store(db)
	if not chars or not key or key == "?" then return end
	local c = chars[key]
	-- deleted and made again under the same name: nothing of the old one holds
	if c and c.c and info.class and c.c ~= info.class then
		c = nil
		if db.recipeKnown then db.recipeKnown[key] = nil end
	end
	if not c then
		c = {}
		chars[key] = c
	end
	c.c, c.f, c.t = info.class or c.c, info.faction or c.f, now
	if info.level and info.level > 0 then c.l = info.level end
	if profs and (next(profs) or A.settled) then
		local p = {}
		for sub, prof in pairs(profs) do p[sub] = { prof.rank or 0, prof.max or 0 } end
		-- a dropped profession takes its checked recipes along
		for sub in pairs(c.p or {}) do
			if not p[sub] then
				c.s = nil
				break
			end
		end
		c.p = p
	end
	return c
end

-- A recipe's tooltip was read on this character. Only recipes of its own professions are noted.
function A.Note(db, key, itemID, sub, known)
	local chars = A.Store(db)
	local c = chars and chars[key]
	if not (c and c.p and c.p[sub]) then return end
	if known then
		if c.s then c.s[itemID] = nil end
	else
		c.s = c.s or {}
		c.s[itemID] = true
	end
end

function A.Forget(db, key)
	local chars = A.Store(db)
	if chars then chars[key] = nil end
	if db.recipeKnown then db.recipeKnown[key] = nil end
	-- bought recipes are kept per character ("itemID@Name-Realm")
	local suffix = "@" .. key
	for k in pairs(db.bought or {}) do
		if type(k) == "string" and k:sub(-#suffix) == suffix then db.bought[k] = nil end
	end
end

-- Stored characters, by name: { key, name, realm, class, faction, level, seen, profs }
function A.List(db)
	local list = {}
	for key, c in pairs(A.Store(db) or {}) do
		local name, realm = Split(key)
		list[#list + 1] = { key = key, name = name, realm = realm, class = c.c, faction = c.f, level = c.l,
			seen = c.t, profs = c.p }
	end
	table.sort(list, function(a, b) return a.key < b.key end)
	return list
end

-- Can the current character mail this one? Same realm and faction only. Connected realms and
-- account-wide mail of this client are not checked (untested in game).
local function Mail(from, fromKey, to, toKey)
	if not from or fromKey == toKey then return nil end
	local _, a = Split(fromKey)
	local _, b = Split(toKey)
	if a ~= b then return false, "realm" end
	if not (from.f and to.f) then return nil end
	if from.f ~= to.f then return false, "faction" end
	return true
end

-- Who could learn a recipe item. recipe: { id = itemID, sub = recipe subclass, skill = required
-- rank (nil: tooltip not read), bind = bind type, req = specialisation or reputation line }.
-- Returns { now, later, known, unknown }, arrays of { key, name, class, faction, level, rank,
-- missing, sure, current, mail, why }. sure = false: that character's tooltip was never read for
-- this recipe (it may know it already), or recipe.req cannot be checked for it.
-- unknown: professions never read, or the recipe's skill not known yet.
-- Characters without the profession are in no list; a bind-on-pickup recipe has empty lists.
function A.Who(db, recipe, currentKey)
	local out = { now = {}, later = {}, known = {}, unknown = {}, req = recipe.req }
	local chars = A.Store(db)
	if not chars or recipe.bind == BIND_ON_PICKUP then return out end
	local from = currentKey and chars[currentKey]
	for key, c in pairs(chars) do
		local prof = c.p and c.p[recipe.sub]
		local knows = db.recipeKnown and db.recipeKnown[key] and db.recipeKnown[key][recipe.id]
		if prof or knows or not c.p then
			local name = Split(key)
			local e = { key = key, name = name, class = c.c, faction = c.f, level = c.l,
				rank = prof and prof[1], current = key == currentKey }
			e.mail, e.why = Mail(from, currentKey, c, key)
			local list
			if knows then
				list, e.sure = out.known, true
			elseif not prof or not recipe.skill then
				list, e.sure = out.unknown, false
			else
				e.sure = c.s ~= nil and c.s[recipe.id] == true and not recipe.req
				if prof[1] >= recipe.skill then
					list = out.now
				else
					list, e.missing = out.later, recipe.skill - prof[1]
				end
			end
			list[#list + 1] = e
		end
	end
	local function ByName(a, b) return a.key < b.key end
	table.sort(out.now, ByName)
	table.sort(out.known, ByName)
	table.sort(out.unknown, ByName)
	table.sort(out.later, function(a, b)
		if a.missing ~= b.missing then return a.missing < b.missing end
		return a.key < b.key
	end)
	return out
end

---------------------------------------------------------------------------
-- What the list, the dots and the tooltip show
---------------------------------------------------------------------------

-- Can what the current character buys reach this one? Itself, or same realm and faction.
local function Reachable(chars, key, currentKey)
	if key == currentKey then return true end
	local _, a = Split(key)
	local _, b = Split(currentKey or "")
	if a ~= b then return false end
	local from, to = chars[currentKey], chars[key]
	return not (from and from.f and to and to.f and from.f ~= to.f)
end

-- The characters the recipes are listed for, by name (entries as A.List gives them).
function A.Listed(db, currentKey)
	local chars = A.Store(db)
	local list = {}
	if not chars then return list end
	for _, c in ipairs(A.List(db)) do
		if Reachable(chars, c.key, currentKey) then
			c.current = c.key == currentKey
			list[#list + 1] = c
		end
	end
	return list
end

-- The letters on each character's dot, key -> text: the initial; characters of one class with the
-- same initial get a second letter, the first one that tells them apart ("Ma", "Mi").
function A.Initials(list)
	local out, groups, letters = {}, {}, {}
	for _, c in ipairs(list) do
		local t = {}
		-- letters, not bytes (UTF-8)
		for ch in c.name:gmatch("[%z\1-\127\194-\244][\128-\191]*") do t[#t + 1] = ch end
		letters[c.key] = t
		local first = t[1] or "?"
		out[c.key] = first
		local group = tostring(c.class) .. " " .. first
		groups[group] = groups[group] or {}
		table.insert(groups[group], c.key)
	end
	for _, keys in pairs(groups) do
		if #keys > 1 then
			for _, key in ipairs(keys) do
				local mine = letters[key]
				-- the first position at which this name differs from each of the others
				local at = 2
				for _, other in ipairs(keys) do
					if other ~= key then
						local i = 2
						while mine[i] and mine[i] == letters[other][i] do i = i + 1 end
						if i > at then at = i end
					end
				end
				out[key] = out[key] .. (mine[at] or "")
			end
		end
	end
	return out
end

-- The recipe subclasses of a list of characters, sub -> true.
function A.Subs(list)
	local subs = {}
	for _, c in ipairs(list) do
		for sub in pairs(c.profs or {}) do subs[sub] = true end
	end
	return subs
end

-- Who a recipe is for, among the characters that can be mailed. recipe: as for A.Who, plus
-- source (the list's key, for bought marks) and blocked (the current character cannot learn it
-- although its skill is high enough, e.g. a specialisation). hideBought: characters the recipe was
-- bought for are left out.
-- Returns { now, later, known, lacking }; lacking: now and later, the ones that still need it.
function A.Candidates(db, recipe, currentKey, hideBought)
	local chars = A.Store(db) or {}
	local who = A.Who(db, recipe, currentKey)
	local out = { now = {}, later = {}, known = {}, lacking = {}, req = recipe.req }
	local function Wanted(e)
		if not Reachable(chars, e.key, currentKey) then return false end
		return not (hideBought and db.bought and db.bought[recipe.source .. "@" .. e.key])
	end
	local blocked
	-- this character's tooltip has just been read: nothing of it is left to check
	for _, list in ipairs({ who.now, who.later }) do
		for _, e in ipairs(list) do
			if e.current then e.sure = true end
		end
	end
	for _, e in ipairs(who.now) do
		if Wanted(e) then
			if e.current and recipe.blocked then blocked = e else out.now[#out.now + 1] = e end
		end
	end
	for _, e in ipairs(who.later) do
		if Wanted(e) then out.later[#out.later + 1] = e end
	end
	out.later[#out.later + 1] = blocked
	for _, e in ipairs(who.known) do
		if Reachable(chars, e.key, currentKey) then out.known[#out.known + 1] = e end
	end
	for _, list in ipairs({ out.now, out.later }) do
		for _, e in ipairs(list) do out.lacking[#out.lacking + 1] = e end
	end
	return out
end

---------------------------------------------------------------------------
-- The game side
---------------------------------------------------------------------------

function A.Snapshot(db, key, profs, level)
	local _, class = UnitClass("player")
	A.Update(db, key, { class = class, faction = (UnitFactionGroup("player")), level = level or UnitLevel("player") },
		profs, time())
end

function A.Checked(db, key, itemID, known)
	local sub = select(7, C_Item.GetItemInfoInstant(itemID))
	if sub then A.Note(db, key, itemID, sub, known) end
end
