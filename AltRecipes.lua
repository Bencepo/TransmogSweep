-- TransmogSweep: recipes for alts (data only, nothing of it is shown yet)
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
