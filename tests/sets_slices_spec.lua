-- The first look learned in a session builds the whole set list from the cache. That work has to be
-- spread over frames (SpikeSpotter, Dec 30: 148 and 214 ms in one frame), and the set complete toast
-- still has to come once, also when the player opens nothing. Run from the repo root:
-- lua5.1 tests/sets_slices_spec.lua [TransmogSweep.lua of another version]
-- luacheck: ignore 111 112 113 121 122 143 212 213
local FILE = arg and arg[1] or "TransmogSweep.lua"
local SETS, SLOTS = 600, { { "Helm", "INVTYPE_HEAD" }, { "Boots", "INVTYPE_FEET" }, { "Gloves", "INVTYPE_HAND" }, { "Belt", "INVTYPE_WAIST" } }

local env = setmetatable({}, { __index = _G })
env._G = env
local ms, now, timers, frames, prints = 0, 100, {}, {}, {}
local function new(name)
	local f = { scripts = {}, shown = true }
	setmetatable(f, { __index = function(_, k)
		if type(k) == "string" and k:match("^%u") then return function() end end
	end })
	function f.SetScript(_, k, fn) f.scripts[k] = fn end
	function f.CreateTexture() return new() end
	function f.CreateFontString() return new() end
	function f.IsShown() return f.shown end
	function f.Hide() f.shown = false end
	function f.Show() f.shown = true end
	if name then env[name] = f end
	frames[#frames + 1] = f
	return f
end
env.CreateFrame = function(_, name) return new(name) end
env.UIParent, env.WorldFrame = new(), new()
env.hooksecurefunc = function() end
env.GetLocale = function() return "enUS" end
env.GetTime = function() return now end
env.GetBuildInfo = function() return "1.0", "7", "", 16001 end
env.time, env.date = os.time, os.date
env.debugprofilestop = function() return ms end
env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
env.tinsert, env.tremove, env.strmatch = table.insert, table.remove, string.match
env.UISpecialFrames, env.SlashCmdList = {}, {}
env.InCombatLockdown = function() return false end
env.PlaySound = function() end
env.print = function(m) prints[#prints + 1] = m end
env.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
env.UnitClass = function() return "Mage", "MAGE", 8 end
env.UnitName = function() return "Aria" end
env.GetRealmName = function() return "Gehennas" end
env.UnitFactionGroup = function() return "Alliance" end
env.UnitLevel = function() return 60 end
env.GetProfessions = function() end

-- items 1 .. SETS * 4: name sets of four slots each; only set 7 is known but for its helm
local items, setItems, setLooks, collected = {}, {}, {}, {}
for n = 1, SETS do
	local word = "Set" .. string.char(97 + n % 26, 97 + math.floor(n / 26)) .. "x"
	for i, slot in ipairs(SLOTS) do
		local id = (n - 1) * #SLOTS + i
		items[id] = { word .. " " .. slot[1], slot[2] }
		setItems[id] = "0\t" .. items[id][1]
		setLooks[id] = (id + 20000) .. ":" .. (id + 10000)
		collected[id] = n == 7 and i > 1
	end
end
env.C_Item = {
	GetItemInfoInstant = function(id) if items[id] then return id, "", "", items[id][2], 1, 4, 1 end end,
	GetItemInfo = function(id)
		if items[id] then return items[id][1], "[" .. id .. "]", 3, 1, 1, "", "", 1, items[id][2], 1, 5, 4, 1, 0 end
	end,
	RequestLoadItemDataByID = function() end,
	IsItemDataCachedByID = function() return true end,
	GetItemIconByID = function() return 1 end,
	GetItemSetInfo = function() end,
}
env.C_TransmogCollection = {
	GetSourceInfo = function(s) -- the game's answer takes its time
		ms = ms + 0.02
		return { itemID = s - 20000, visualID = s - 10000, isCollected = collected[s - 20000] or false }
	end,
	GetAllAppearanceSources = function(v) ms = ms + 0.02 return { v + 10000 } end,
	GetCategoryAppearances = function() return {} end,
	GetItemInfo = function(id) return id + 10000, id + 20000 end,
}
local function load(file, ...)
	local chunk = assert(loadfile(file))
	setfenv(chunk, env)
	return chunk(...)
end
load("Libs/LibStub/LibStub.lua")
load("Libs/BencepoUI/BencepoUI.lua", "TransmogSweep", {})
env.TransmogSweepDB = { setToast = true, setItems = setItems, setLooks = setLooks, setsReadAt = os.time(), setsBuild = "1.0.7" }
local ns = {}
for _, file in ipairs({ "Locales.lua", "Locales.deDE.lua", "WhatsNew.lua", "LookText.lua", "AltRecipes.lua", "AltView.lua", FILE }) do
	load(file, "TransmogSweep", ns)
end
local db = env.TransmogSweepDB
local events
for _, f in ipairs(frames) do if f.scripts.OnEvent and f.scripts.OnUpdate then events = f end end
events.scripts.OnEvent(events, "ADDON_LOADED", "TransmogSweep")
assert(next(db.setLooks), "the cache is kept for this build")

local worst, steps = 0, 0
local function flush()
	while #timers > 0 and steps < 5000 do
		local t = timers
		timers = {}
		now, steps = now + 0.1, steps + 1
		local before = ms
		for _, fn in ipairs(t) do fn() end
		worst = math.max(worst, ms - before)
	end
end
flush()

-- the last piece of set 7 is learned
collected[25] = true
events.scripts.OnEvent(events, "TRANSMOG_COLLECTION_SOURCE_ADDED", 20025)
worst = 0
flush()
local n = 0
for _ in pairs(db.setsDone) do n = n + 1 end
print(("sets_slices_spec: worst frame %.1f ms, %d steps, %d complete"):format(worst, steps, n))
assert(#timers == 0 and #prints == 0, table.concat(prints, "\n"))
assert(n == 1, "exactly set 7 is complete")
assert(worst <= 6, "too much work in one frame")
