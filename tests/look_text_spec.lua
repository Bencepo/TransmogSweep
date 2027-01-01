-- The names of the items behind a look are read a few milliseconds a frame (#19), a name that loads late is
-- read again, and lower case works outside A-Z. Run from the repo root: lua5.1 tests/look_text_spec.lua
-- luacheck: ignore 111 112 113 121 122
local ms, timers, calls, late, asked = 0, {}, 0, {}, {}
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
debugprofilestop = function() return ms end
C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
C_Item = { RequestLoadItemDataByID = function(id) asked[id] = true end }
C_TransmogCollection = {
	GetAllAppearanceSources = function(v)
		calls, ms = calls + 1, ms + 0.002
		local t = {}
		for i = 1, 30 do t[i] = v * 100 + i end
		return t
	end,
	GetSourceInfo = function(s)
		calls, ms = calls + 1, ms + 0.002
		if late[s] then return { itemID = s } end
		return { itemID = s, name = s == 777 * 100 + 5 and "Zebra Cloak" or "Plain Cloak" }
	end,
}
local ns = { english = true }
assert(loadfile("LookText.lua"))("TransmogSweep", ns)
local L = ns.Looks
local done, wanted = 0, true
L.Wanted = function() return wanted end
L.Done = function() done = done + 1 end
local worst = 0
local function frame()
	local t, before = timers, ms
	timers = {}
	for _, fn in ipairs(t) do fn() end
	worst = math.max(worst, ms - before)
end

-- 3,000 looks: nothing is asked while the list is built, then never more than the budget a frame
local list = {}
for i = 1, 3000 do list[i] = { visual = i, name = "Cloak " .. i, nameLower = "cloak " .. i } end
for _, e in ipairs(list) do assert(L.Text(e):find("cloak", 1, true)) end
assert(calls == 0, "no question to the game while the list is built")
L.Start()
local frames = 0
while #timers > 0 do frames = frames + 1 frame() end
assert(calls == 3000 * 31 and done == 1)
assert(worst <= L.BUDGET + 0.1, "over the budget: " .. worst)
assert(L.Text(list[777]):find("zebra", 1, true), "found by another item of the look")
L.Start()
assert(#timers == 0, "known looks are not read again")

-- a name that is not loaded yet: asked for, read again, then found
late[500105] = true
C_TransmogCollection.GetAllAppearanceSources = function() return { 500105 } end
local e = { visual = 5001, name = "Cloak" }
L.Text(e)
L.Start()
frame()
assert(asked[500105] and #timers == 1)
late[500105] = nil
frame()
frame()
assert(L.Text(e):find("plain", 1, true), "the late name is in")
assert(#timers == 0)

-- a name that never comes: a few tries, then quiet
late[500105] = true
L.Text({ visual = 5002, name = "Cloak" })
L.Start()
local n = 0
while #timers > 0 do n = n + 1 assert(n < 20, "endless") frame() end

-- the list closed while reading: stops, and the look is queued again the next time
L.Text({ visual = 5003, name = "Cloak" })
L.Start()
wanted = false
frame()
assert(#timers == 0)
wanted, late[500105] = true, nil
L.Text({ visual = 5003, name = "Cloak" })
L.Start()
frame()
assert(L.Text({ visual = 5003, name = "Cloak" }):find("plain", 1, true))

assert(ns.Lower("Плащ ЁЖА Ärmel ÜBER × Robe") == "плащ ёжа ärmel über × robe")
print(("look_text_spec: ok, %d frames, worst %.1f ms"):format(frames, worst))
