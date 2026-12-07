local addonName, addon = ...

-- Records from combat log files. The game still writes the combat log to Logs\ (type /combatlog) on
-- clients where addons can't read it. tools/critline_log.py reads those files and writes your best hits
-- to the Critline_LogImport addon, which CritLine merges into your records here at login or /reload.

local L = addon.L

-- what a hit in CritlineLogImport holds, in order
local TREE, SPELL_ID, SPELL_NAME, PERIODIC, AMOUNT, CRIT, TARGET, LEVEL, IS_PVP, RESISTED = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10

local MAX_LISTED = 10

local function importHit(hit)
	local tree, spellName, periodic, amount = hit[TREE], hit[SPELL_NAME], hit[PERIODIC], hit[AMOUNT]
	local destName, targetLevel, isPvPTarget = hit[TARGET], hit[LEVEL] or 0, hit[IS_PVP]
	if not (addon.trees[tree] and type(hit[SPELL_ID]) == "number" and type(amount) == "number" and amount > 0) then
		return
	end
	if not addon.percharDB.profile[tree] then
		return
	end
	local profile = addon.db.profile
	if not (isPvPTarget or profile.PvE or tree == "heal") then
		return
	end
	if isPvPTarget and not (profile.PvP or tree == "heal") then
		return
	end

	local rawID = hit[SPELL_ID]
	local spellID = addon:GetMappedSpellID(addon:GetPlayerSpellID(rawID, spellName))

	if profile.ignoreVulnerability and type(hit[RESISTED]) == "number" and hit[RESISTED] < 0 then
		amount = amount + hit[RESISTED]
	end

	local isFiltered
	if addon.filters then
		if addon.filters:IsExcludedSpell(rawID, spellName) then
			return
		end
		local passed
		passed, isFiltered = addon.filters:TargetPassesFilters(tree, spellID, nil, destName, targetLevel)
		if not passed then
			return
		end
	end
	addon:StoreRecord(tree, spellID, periodic == 2 and 2 or 1, amount, hit[CRIT] == true, destName, targetLevel, isPvPTarget == true, isFiltered)
end

function addon:ImportLoggedRecords()
	local data = CritlineLogImport
	if type(data) ~= "table" or type(data.players) ~= "table" then return end
	local hits = data.players[UnitGUID("player")]
	if type(hits) ~= "table" then return end
	local perchar = self.percharDB.profile
	if perchar.logImportID == data.id then return end

	self.importedRecords = {}
	local ok, err = pcall(function()
		for _, hit in ipairs(hits) do
			if type(hit) == "table" then
				importHit(hit)
			end
		end
	end)
	local records = self.importedRecords
	self.importedRecords = nil
	perchar.logImportID = data.id
	if not ok then
		geterrorhandler()(err)
	end

	if #records == 0 then
		self:Message(L["No new records in the imported combat logs."])
		return
	end
	self:Message(format(L["%d new records imported from your combat logs:"], #records))
	for i = 1, min(#records, MAX_LISTED) do
		self:Message("  "..records[i])
	end
	if #records > MAX_LISTED then
		self:Message(format(L["  ...and %d more."], #records - MAX_LISTED))
	end
	PlaySoundFile(LibStub("LibSharedMedia-3.0"):Fetch("sound", self.db.profile.sound))
end

-- the combat log file is the only source of exact records where addons can't read the combat log
function addon:StartCombatLogFile()
	if self.trackingMode ~= "UNIT_COMBAT" or not self.db.profile.unitCombatAutoLog or not LoggingCombat then return end
	local ok, isOn = pcall(LoggingCombat)
	if not ok or isOn then return end
	if pcall(LoggingCombat, true) and select(2, pcall(LoggingCombat)) then
		self:Message(L["Combat log file turned on for tools/critline_log.py. You can turn this off in the options."])
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	-- your spells are known by now, which the spell ID lookup needs
	addon:ImportLoggedRecords()
	addon:StartCombatLogFile()
end)

-- diagnostics: this file loaded to the end
do
	local ns = select(2, ...)
	ns.loadedFiles = ns.loadedFiles or {}
	ns.loadedFiles[#ns.loadedFiles + 1] = "LogImport"
end
