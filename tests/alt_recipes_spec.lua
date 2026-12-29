-- Recipes for alts (AltRecipes.lua), outside the game: lua5.1 tests/alt_recipes_spec.lua
-- luacheck: ignore 111 112 113 121 122 212
time = os.time
local who = { class = "MAGE", faction = "Alliance", level = 42 }
UnitClass = function() return "x", who.class end
UnitFactionGroup = function() return who.faction end
UnitLevel = function() return who.level end
C_Item = { GetItemInfoInstant = function() return 0, "", "", "", 0, 9, 2 end }

local ns = {}
assert(loadfile("AltRecipes.lua"))("TransmogSweep", ns)
local A = ns.Alts
local function Keys(list)
	local t = {}
	for i, e in ipairs(list) do t[i] = e.name end
	return table.concat(t, ",")
end

local db = { recipeKnown = {}, bought = {} }
local me = "Aria-Gehennas"
local TAILOR, SMITH = 2, 4
A.Update(db, me, who, { [TAILOR] = { rank = 100, max = 150 } }, 1)
A.Update(db, "Bren-Gehennas", { class = "WARRIOR", faction = "Alliance", level = 20 }, { [TAILOR] = { rank = 40, max = 75 } }, 1)
A.Update(db, "Cora-Gehennas", { class = "ROGUE", faction = "Horde", level = 60 }, { [TAILOR] = { rank = 300, max = 300 } }, 1)
A.Update(db, "Dain-Mirage Raceway", { class = "PRIEST", faction = "Alliance", level = 60 }, { [TAILOR] = { rank = 80, max = 150 } }, 1)
A.Update(db, "Edda-Gehennas", { class = "DRUID", faction = "Alliance", level = 9 }, nil, 1) -- never read
A.Update(db, "Finn-Gehennas", { class = "HUNTER", faction = "Alliance", level = 30 }, { [SMITH] = { rank = 200, max = 225 } }, 1)
assert(db.alts.v == 1)
assert(#A.List(db) == 6 and A.List(db)[4].realm == "Mirage Raceway" and A.List(db)[1].name == "Aria")

-- professions: an empty list is only believed once settled
A.Update(db, "Bren-Gehennas", { class = "WARRIOR" }, {}, 2)
assert(db.alts.chars["Bren-Gehennas"].p[TAILOR][1] == 40)
assert(db.alts.chars["Bren-Gehennas"].l == 20 and db.alts.chars["Bren-Gehennas"].f == "Alliance")

-- checked recipes: only of the character's professions; learning clears the mark
A.Note(db, "Bren-Gehennas", 1, TAILOR, false)
A.Note(db, "Bren-Gehennas", 2, SMITH, false)
assert(db.alts.chars["Bren-Gehennas"].s[1] and not db.alts.chars["Bren-Gehennas"].s[2])
A.Checked(db, "Cora-Gehennas", 1, false)
A.Checked(db, "Cora-Gehennas", 1, true)
assert(not db.alts.chars["Cora-Gehennas"].s[1])
db.recipeKnown["Cora-Gehennas"] = { [1] = true }

local r = A.Who(db, { id = 1, sub = TAILOR, skill = 75, bind = 0 }, me)
assert(Keys(r.now) == "Aria,Dain", Keys(r.now))
assert(Keys(r.later) == "Bren" and r.later[1].missing == 35 and r.later[1].sure)
assert(Keys(r.known) == "Cora")
assert(Keys(r.unknown) == "Edda")
assert(r.now[1].current and r.now[1].mail == nil and not r.now[1].sure)
assert(r.later[1].mail == true)
assert(r.known[1].mail == false and r.known[1].why == "faction")
assert(r.now[2].mail == false and r.now[2].why == "realm")

-- a specialisation line cannot be checked for anyone
r = A.Who(db, { id = 1, sub = TAILOR, skill = 1, bind = 0, req = "Requires Shadoweave Tailoring" }, me)
assert(r.req and not r.now[2].sure and r.now[2].name == "Bren")
-- recipe tooltip not read: nobody can be judged
r = A.Who(db, { id = 9, sub = TAILOR }, me)
assert(#r.now == 0 and #r.later == 0 and Keys(r.unknown) == "Aria,Bren,Cora,Dain,Edda")
-- bind on pickup: never relevant
r = A.Who(db, { id = 1, sub = TAILOR, skill = 1, bind = 1 }, me)
assert(#r.now + #r.later + #r.known + #r.unknown == 0)

-- settled: a dropped profession goes, with its checked recipes
A.settled = true
A.Update(db, "Bren-Gehennas", { class = "WARRIOR" }, {}, 3)
assert(not next(db.alts.chars["Bren-Gehennas"].p) and not db.alts.chars["Bren-Gehennas"].s)

-- the same name made again with another class starts empty
A.Update(db, "Cora-Gehennas", { class = "MAGE", faction = "Horde", level = 1 }, nil, 4)
assert(not db.alts.chars["Cora-Gehennas"].p and not db.recipeKnown["Cora-Gehennas"])

-- forget
db.recipeKnown["Bren-Gehennas"] = { [1] = true }
db.bought["7@Bren-Gehennas"], db.bought["7@" .. me], db.bought[7] = 1, 1, 1
A.Forget(db, "Bren-Gehennas")
assert(not db.alts.chars["Bren-Gehennas"] and not db.recipeKnown["Bren-Gehennas"])
assert(not db.bought["7@Bren-Gehennas"] and db.bought["7@" .. me] and db.bought[7])

-- the game side, and no name yet
A.Snapshot(db, "?", {})
assert(not db.alts.chars["?"])
A.Snapshot(db, me, nil, 43)
assert(db.alts.chars[me].l == 43 and db.alts.chars[me].p[TAILOR][1] == 100)

-- data of a newer version stays as it is
local newer = { alts = { v = 2, other = true } }
A.Update(newer, me, who, {}, 1)
A.Forget(newer, me)
assert(newer.alts.v == 2 and newer.alts.other and not newer.alts.chars and #A.List(newer) == 0)

-- what the list shows: who is listed, the dots' letters, who still needs a recipe
db = { recipeKnown = {}, bought = {} }
local function Add(name, class, faction, profs)
	A.Update(db, name, { class = class, faction = faction, level = 60 }, profs, 1)
end
Add(me, "MAGE", "Alliance", { [TAILOR] = { rank = 100, max = 150 } })
Add("Mira-Gehennas", "PRIEST", "Alliance", { [TAILOR] = { rank = 300, max = 300 } })
Add("Mirko-Gehennas", "PRIEST", "Alliance", { [TAILOR] = { rank = 10, max = 75 }, [SMITH] = { rank = 1, max = 75 } })
Add("Mara-Gehennas", "WARRIOR", "Alliance", nil)
Add("Tavi-Gehennas", "ROGUE", "Horde", { [TAILOR] = { rank = 300, max = 300 } })
Add("Kesh-Mirage Raceway", "HUNTER", "Alliance", { [TAILOR] = { rank = 300, max = 300 } })
local listed = A.Listed(db, me)
assert(Keys(listed) == "Aria,Mara,Mira,Mirko", Keys(listed)) -- other faction and realm left out
assert(listed[1].current and not listed[2].current)
assert(A.Subs(listed)[TAILOR] and A.Subs(listed)[SMITH])

local labels = A.Initials(listed)
assert(labels[me] == "A" and labels["Mara-Gehennas"] == "M") -- the warrior is the only "M" of its class
assert(labels["Mira-Gehennas"] == "Ma" and labels["Mirko-Gehennas"] == "Mk", labels["Mirko-Gehennas"])
labels = A.Initials({ { key = "1", name = "Mira", class = "PRIEST" }, { key = "2", name = "Milo", class = "PRIEST" },
	{ key = "3", name = "Örn", class = "MAGE" }, { key = "4", name = "Öle", class = "MAGE" }, { key = "5", name = "M", class = "PRIEST" } })
assert(labels["1"] == "Mr" and labels["2"] == "Ml" and labels["3"] == "Ör" and labels["4"] == "Öl" and labels["5"] == "M",
	labels["1"] .. labels["2"] .. labels["3"] .. labels["4"])

local recipe = { id = 1, sub = TAILOR, skill = 50, bind = 0, source = "r1" }
local c = A.Candidates(db, recipe, me, true)
assert(Keys(c.now) == "Aria,Mira" and Keys(c.later) == "Mirko" and Keys(c.lacking) == "Aria,Mira,Mirko", Keys(c.lacking))
assert(c.now[1].sure and not c.now[2].sure) -- this character's tooltip was just read
-- known on this character: still listed for the others
db.recipeKnown[me] = { [1] = true }
c = A.Candidates(db, recipe, me, true)
assert(Keys(c.lacking) == "Mira,Mirko" and Keys(c.known) == "Aria")
db.recipeKnown[me] = nil
-- bought for a character: not needed there again, unless bought ones are shown
db.bought["r1@Mira-Gehennas"] = 1
assert(Keys(A.Candidates(db, recipe, me, true).lacking) == "Aria,Mirko")
assert(Keys(A.Candidates(db, recipe, me, false).lacking) == "Aria,Mira,Mirko")
db.bought["r1@" .. me], db.bought["r1@Mirko-Gehennas"] = 1, 1
assert(#A.Candidates(db, recipe, me, true).lacking == 0)
db.bought = {}
-- a specialisation this character lacks: later, without a skill number
recipe.blocked = true
c = A.Candidates(db, recipe, me, true)
assert(Keys(c.now) == "Mira" and Keys(c.later) == "Mirko,Aria" and c.later[2].missing == nil)

print("alt_recipes_spec: ok")
