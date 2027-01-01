-- TransmogSweep: the names of all items that share a look (search and colour filter)
-- Copyright (c) 2026 Bencepo. All rights reserved.
--
-- The search also finds a look by the names of the other items that have it. Asking the game for them takes
-- up to 31 calls a look: a list of 3,000 looks did over 90,000 in one frame (#19). Now the search shows what
-- matches by its own name at once and the rest is read a few milliseconds a frame.

local _, ns = ...

-- Lua's lower() only knows A-Z: Cyrillic and accented capitals (UTF-8) by hand, so a search finds them in
-- either case.
local LOW = { ["\208\129"] = "\209\145" } -- Ё
for b = 144, 159 do LOW["\208" .. string.char(b)] = "\208" .. string.char(b + 32) end
for b = 160, 175 do LOW["\208" .. string.char(b)] = "\209" .. string.char(b - 32) end
for b = 128, 158 do
	if b ~= 151 then LOW["\195" .. string.char(b)] = "\195" .. string.char(b + 32) end -- (151: the times sign)
end
function ns.Lower(s)
	return (s:lower():gsub("[\195\208][\128-\175]", LOW))
end

local Looks = {}
ns.Looks = Looks
Looks.BUDGET = 3.5  -- milliseconds a frame
Looks.SOURCES = 30  -- items of one look that are asked for
Looks.TRIES = 4     -- how often a look with a name still loading is read
Looks.AGAIN = 1.5   -- seconds until then

local text = {}     -- look -> " word1 word2 " of all items sharing the look
local queued = {}   -- look -> waits in list
local list, at = {}, 0
local later = {}    -- looks with a name still loading: { look, own name, tries }
local active = false

local function Words(parts)
	-- outside English only punctuation goes: %a would cut letters like umlauts out of the names
	return " " .. table.concat(parts, " "):gsub(ns.english and "[^%a]" or "%p", " ") .. " "
end

-- Reads one look; false: a name is still loading.
local function Read(look, own)
	local parts, complete = { own }, true
	local TC = C_TransmogCollection
	local ok, sources = pcall(TC.GetAllAppearanceSources, look)
	if ok and type(sources) == "table" then
		for i, src in ipairs(sources) do
			if i > Looks.SOURCES then break end
			local ok2, info = pcall(TC.GetSourceInfo, src)
			if ok2 and type(info) == "table" then
				if info.name then
					parts[#parts + 1] = ns.Lower(info.name)
				else
					complete = false
					if info.itemID and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(info.itemID) end
				end
			end
		end
	end
	text[look] = Words(parts)
	return complete
end

-- The words of an entry's look; its own name as long as the others are not read (then it is queued).
function Looks.Text(e)
	local look = e.visual
	local known = text[look or e.source]
	if known then return known end
	local own = e.nameLower or ns.Lower(e.name or "")
	if not look then
		known = Words({ own })
		text[e.source] = known
		return known
	end
	if not queued[look] then
		queued[look] = true
		list[#list + 1] = { look, own, 0 }
	end
	return Words({ own })
end

local function Clear()
	wipe(list)
	wipe(queued)
	at = 0
end

local function Again()
	if active then return end -- the reading under way takes them along at its end
	for i = 1, #later do list[#list + 1] = later[i] end
	wipe(later)
	Looks.Start()
end

local function Tick()
	if not Looks.Wanted() then -- another list, a scan, closed: asked for again when this list is built
		active = false
		Clear()
		return
	end
	local stop = debugprofilestop() + Looks.BUDGET
	while at < #list and debugprofilestop() < stop do
		at = at + 1
		local l = list[at]
		if not Read(l[1], l[2]) then
			l[3] = l[3] + 1
			if l[3] < Looks.TRIES then later[#later + 1] = l end
		end
	end
	if at < #list then
		C_Timer.After(0, Tick)
		return
	end
	active = false
	Clear()
	if later[1] then C_Timer.After(Looks.AGAIN, Again) end
	Looks.Done()
end

-- Starts reading what Text() queued.
function Looks.Start()
	if active or not list[1] then return end
	active = true
	C_Timer.After(0, Tick)
end

-- Set by TransmogSweep.lua: is the list shown that needs the names, and what to do once they are read.
function Looks.Wanted() return false end
function Looks.Done() end
