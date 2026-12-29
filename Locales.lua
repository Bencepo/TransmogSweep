-- TransmogSweep
-- Copyright (c) 2026 Bencepo. All rights reserved. See LICENSE.
--
-- Texts: English is the source. L[text] returns the text itself, so every text is written in English
-- where it is used. Translations (Locales.xxXX.lua, loaded right after this file) replace
-- entries on their client language; missing ones stay English.

local _, ns = ...

local L = setmetatable({}, { __index = function(_, key) return key end })
ns.L = L

-- Parts that read English words in item names (the colour filter, sets by name) only run on an
-- English client; everything else goes by IDs or the game's own texts.
local locale = GetLocale and GetLocale() or "enUS"
ns.english = locale == "enUS" or locale == "enGB"
