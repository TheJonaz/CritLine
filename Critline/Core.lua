local Libra = LibStub("Libra")

local Critline, addonName = Libra:NewAddon(...)
_G.Critline = Critline
Libra:EmbedWidgets(Critline)

Critline.L = LibStub("AceLocale-3.0"):GetLocale(addonName)
local L = Critline.L
local LSM = LibStub("LibSharedMedia-3.0")

local _, playerClass = UnitClass("player")
local spellMappings, tooltipMappings, spellNameOverrides, spellIconOverrides
local debugging

-- debugging = true

-- local references to commonly used functions and variables for faster access
local floor, band, tonumber, format = floor, bit.band, tonumber, format
local CombatLogGetCurrentEventInfo = CombatLogGetCurrentEventInfo
local CombatLog_Object_IsA = CombatLog_Object_IsA
local issecretvalue = issecretvalue
local HasPetUI = HasPetUI
local GetSpellName = C_Spell.GetSpellName
local GetSpellLink = C_Spell.GetSpellLink
local IsPlayerSpell = IsPlayerSpell

local COMBATLOG_FILTER_MINE = COMBATLOG_FILTER_MINE
local COMBATLOG_FILTER_MY_PET = COMBATLOG_FILTER_MY_PET
local COMBATLOG_OBJECT_REACTION_FRIENDLY = COMBATLOG_OBJECT_REACTION_FRIENDLY
local COMBATLOG_OBJECT_REACTION_HOSTILE = COMBATLOG_OBJECT_REACTION_HOSTILE
local COMBATLOG_OBJECT_CONTROL_PLAYER = COMBATLOG_OBJECT_CONTROL_PLAYER
local COMBATLOG_OBJECT_TYPE_GUARDIAN = COMBATLOG_OBJECT_TYPE_GUARDIAN

-- auto attack spell
local AUTO_ATTACK_ID = 6603
local AUTO_ATTACK = GetSpellName(AUTO_ATTACK_ID)

local trees = {
	dmg  = {
		title = L["Damage"],
		label = L["damage"],
		icon = [[Interface\Icons\Ability_SteelMelee]],
	},
	heal = {
		title = L["Healing"],
		label = L["healing"],
		icon = [[Interface\Icons\Spell_Holy_FlashHeal]],
	},
	pet  = {
		title = L["Pet"],
		label = L["pet"],
		icon = [[Interface\Icons\Ability_Hunter_Pet_Bear]],
	},
}
Critline.trees = trees
Critline.treeIndex = {
	"dmg",
	"heal",
	"pet",
}

local RAID_BOSS_LEVELS = {
	[469] = 63, -- Blackwing Lair
	[409] = 63, -- Molten Core
	[509] = 63, -- Ruins of Ahn'Qiraj
	[531] = 63, -- Temple of Ahn'Qiraj

	[564] = 73, -- Black Temple
	[565] = 73, -- Gruul's Lair
	[534] = 73, -- Hyjal Summit
	[532] = 73, -- Karazhan
	[544] = 73, -- Magtheridon's Lair
	[548] = 73, -- Serpentshrine Cavern
	[580] = 73, -- Sunwell Plateau
	[550] = 73, -- The Eye

	[631] = 83, -- Icecrown Citadel
	[533] = 83, -- Naxxramas
	[249] = 83, -- Onyxia's Lair
	[616] = 83, -- The Eye of Eternity
	[615] = 83, -- The Obsidian Sanctum
	[724] = 83, -- The Ruby Sanctum
	[649] = 83, -- Trial of the Crusader
	[603] = 83, -- Ulduar
	[624] = 83, -- Vault of Archavon

	[757] = 88, -- Baradin Hold
	[669] = 88, -- Blackwing Descent
	[967] = 88, -- Dragon Soul
	[720] = 88, -- Firelands
	[671] = 88, -- The Bastion of Twilight
	[754] = 88, -- Throne of the Four Winds

	[1009] = 93, -- Heart of Fear
	[1008] = 93, -- Mogu'shan Vaults
	[1136] = 93, -- Siege of Orgrimmar
	[996]  = 93, -- Terrace of Endless Spring
	[1098] = 93, -- Throne of Thunder

	[1228] = 103, -- Highmaul
	[1205] = 103, -- Blackrock Foundry
	[1448] = 103, -- Hellfire Citadel

	[1520] = 113, -- The Emerald Nightmare
	[1648] = 113, -- Trial of Valor
	[1530] = 113, -- The Nighthold
	[1676] = 113, -- Tomb of Sargeras
	[1712] = 113, -- Antorus, the Burning Throne
}

local bossLevel

-- guardian type pets whose damage we may want to register
local classPets = {
	[89] = true, -- Infernal
	[11859] = true,	-- Doomguard
	[15438] = true,	-- Greater Fire Elemental
	[27829] = true, -- Ebon Gargoyle
	[29264] = true,	-- Spirit Wolf
}

local spellIDCache = {}

-- cache of spell ID -> spell name
local spellNameCache = {}

-- cache of spell textures
local spellTextureCache = {
	-- use a static icon for auto attack (otherwise uses your weapon's icon)
	[AUTO_ATTACK_ID] = [[Interface\Icons\INV_Sword_04]],
	[5019] = [[Interface\Icons\Ability_ShootWand]], -- Shoot (wand)
}

local swingDamage = function(amount, _, school, resisted, _, _, critical)
	return AUTO_ATTACK_ID, AUTO_ATTACK, amount, resisted, critical
end

local spellDamage = function(spellID, spellName, _, amount, _, school, resisted, _, _, critical)
	return spellID, spellName, amount, resisted, critical
end

local healing = function(spellID, spellName, _, amount, _, _, critical)
	return spellID, spellName, amount, 0, critical
end

local absorb = function(spellID, spellName, _, _, amount)
	return spellID, spellName, amount, 0, critical
end

local combatEvents = {
	SWING_DAMAGE = swingDamage,
	RANGE_DAMAGE = spellDamage,
	SPELL_DAMAGE = spellDamage,
	SPELL_PERIODIC_DAMAGE = spellDamage,
	SPELL_HEAL = healing,
	SPELL_PERIODIC_HEAL = healing,
	SPELL_AURA_APPLIED = absorb,
	SPELL_AURA_REFRESH = absorb,
}


-- alpha: sort by name
local alpha = function(a, b)
	if a == b then return end
	if a.name == b.name then
		if a.id == b.id then
			-- sort DoT entries after non DoT
			return a.periodic < b.periodic
		else
			return a.id < b.id
		end
	else
		return a.name < b.name
	end
end

-- normal: sort by normal > crit > name
local normal = function(a, b)
	if a == b then return end
	local normalA, normalB = (a.normal and a.normal.amount or 0), (b.normal and b.normal.amount or 0)
	if normalA == normalB then
		-- equal normal amounts, sort by crit amount instead
		local critA, critB = (a.crit and a.crit.amount or 0), (b.crit and b.crit.amount or 0)
		if critA == critB then
			-- equal crit amounts too, sort by name instead
			return alpha(a, b)
		else
			return critA > critB
		end
	else
		return normalA > normalB
	end
end

-- crit: sort by crit > normal > name
local crit = function(a, b)
	if a == b then return end
	local critA, critB = (a.crit and a.crit.amount or 0), (b.crit and b.crit.amount or 0)
	if critA == critB then
		return normal(a, b)
	else
		return critA > critB
	end
end

-- highest: sort by the bigger of normal and crit > normal > name
local highest = function(a, b)
	if a == b then return end
	local bestA = max(a.normal and a.normal.amount or 0, a.crit and a.crit.amount or 0)
	local bestB = max(b.normal and b.normal.amount or 0, b.crit and b.crit.amount or 0)
	if bestA == bestB then
		return normal(a, b)
	end
	return bestA > bestB
end

local recordSorters = {
	alpha = alpha,
	normal = normal,
	crit = crit,
	highest = highest,
}
Critline.recordSorters = recordSorters


local callbacks = LibStub("CallbackHandler-1.0"):New(Critline)
Critline.callbacks = callbacks


-- this will hold the text for the summary tooltip
local tooltips = {dmg = {}, heal = {}, pet = {}}

-- indicates whether a given tree will need to have its tooltip updated before next use
local doTooltipUpdate = {}

-- overall record for each tree
local topRecords = {
	dmg  = {normal = 0, crit = 0},
	heal = {normal = 0, crit = 0},
	pet  = {normal = 0, crit = 0},
}

-- sortable spell tables
local spellArrays = {dmg = {}, heal = {}, pet = {}}


LSM:Register("sound", "Level up", 567431) -- Sound\Interface\LevelUp.ogg


Critline.SlashCmdHandlers = {
	debug = function() Critline:ToggleDebug() end,
	combatlog = function() Critline:ToggleForceCombatLog() end,
	status = function() Critline:PrintStatus() end,
	spells = function() Critline.unitCombat:PrintLearnedSpells() end,
	forgetspells = function() Critline.unitCombat:ForgetLearnedSpells() end,
}

SlashCmdList.CRITLINE = function(msg)
	msg = msg:trim():lower()
	local slashCmdHandler = Critline.SlashCmdHandlers[msg]
	if slashCmdHandler then
		slashCmdHandler()
	else
		Critline:OpenConfig()
	end
end

SLASH_CRITLINE1 = "/critline"
SLASH_CRITLINE2 = "/cl"

if AddonCompartmentFrame then AddonCompartmentFrame:RegisterAddon({
	text = "Critline",
	icon = Critline.trees.dmg.icon,
	notCheckable = true,
	func = function()
		Critline:OpenConfig()
	end,
}) end


local config = Critline:CreateOptionsFrame(addonName)
Critline.config = config
config:SetLogo([[Interface\AddOns\Critline\Critline]])
do
	local GetMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
	local version = GetMetadata and GetMetadata(addonName, "Version")
	config:SetDescription(L["Remembers your highest hits and crits"]..(version and ("  ·  "..version) or ""))
end

do
	local function set(self, value)
		Critline.percharDB.profile[self.key] = value
	end

	local function get(self)
		return Critline.percharDB.profile[self.key]
	end

	local function toggleTree(self, checked)
		callbacks:Fire("OnTreeStateChanged", self.key, checked)
	end

	-- summary sort dropdown
	local menu = {
		{
			text = L["Spell name"],
			value = "alpha",
		},
		{
			text = L["Normal record"],
			value = "normal",
		},
		{
			text = L["Crit record"],
			value = "crit",
		},
	}

	local options = {
		{
			type = "Section",
			text = L["Recording"],
		},
		{
			type = "CheckButton",
			text = L["Record damage"],
			tooltip = L["Check to enable damage events to be recorded."],
			key = "dmg",
			set = set,
			get = get,
			func = toggleTree,
		},
		{
			type = "CheckButton",
			text = L["Record healing"],
			tooltip = L["Check to enable healing events to be recorded."],
			key = "heal",
			func = toggleTree,
			set = set,
			get = get,
		},
		{
			type = "CheckButton",
			text = L["Record pet damage"],
			tooltip = L["Check to enable pet damage events to be recorded."],
			key = "pet",
			func = toggleTree,
			set = set,
			get = get,
		},
		{
			type = "Section",
			text = L["Targets"],
		},
		{
			type = "CheckButton",
			text = L["Record PvE"],
			tooltip = L["Disable to ignore records where the target is an NPC."],
			key = "PvE",
		},
		{
			type = "CheckButton",
			text = L["Record PvP"],
			tooltip = L["Disable to ignore records where the target is a player."],
			key = "PvP",
		},
		{
			type = "CheckButton",
			text = L["Ignore vulnerability"],
			tooltip = L["Enable to ignore additional damage due to vulnerability."],
			key = "ignoreVulnerability",
		},
		{
			type = "Section",
			text = L["Without the combat log"],
		},
		{
			type = "CheckButton",
			text = L["Only record while solo"],
			tooltip = L["Without the combat log, hits on your target can't be told apart from your group's. Disable to record in groups anyway."],
			key = "unitCombatSoloOnly",
		},
		{
			type = "CheckButton",
			text = L["Ignore reactive damage"],
			tooltip = L["Without the combat log, ignore non-physical, non-critical damage that lands right after you were hit (Thorns, damage shields)."],
			key = "unitCombatIgnoreReactive",
		},
		{
			type = "CheckButton",
			text = L["Turn on the combat log file"],
			tooltip = L["Without the combat log, turn on the game's combat log file (like /combatlog) when you log in. tools/critline_log.py reads it to find your records."],
			key = "unitCombatAutoLog",
		},
		{
			newColumn = true,
			type = "Section",
			text = L["Tooltips"],
		},
		{
			type = "CheckButton",
			text = L["Shorten records"],
			tooltip = L["Use shorter format for record numbers."],
			key = "shortFormat",
			func = function(self, checked)
				callbacks:Fire("FormatChanged")
				Critline:UpdateTooltips()
			end,
		},
		{
			type = "CheckButton",
			text = L["Records in spell tooltips"],
			tooltip = L["Include (unfiltered) records in spell tooltips."],
			key = "spellTooltips",
		},
		{
			type = "CheckButton",
			text = L["Detailed tooltip"],
			tooltip = L["Use detailed format in the summary tooltip."],
			key = "detailedTooltip",
			func = "UpdateTooltips",
		},
		{
			type = "Dropdown",
			text = L["Sort tooltips by:"],
			key = "tooltipSort",
			width = 160,
			func = "UpdateTooltips",
			menuList = {
				"highest",
				"alpha",
				"normal",
				"crit",
			},
			properties = {
				text = {
					highest = L["Highest hit"],
					alpha = L["Spell name"],
					normal = L["Normal record"],
					crit = L["Crit record"],
				},
			},
		},
		{
			type = "Section",
			text = L["New records"],
		},
		{
			type = "CheckButton",
			text = L["Include old record"],
			tooltip = L["Includes previous record along with \"New record\" messages."],
			key = "oldRecord",
		},
		{
			type = "CheckButton",
			text = L["Chat output"],
			tooltip = L["Prints new record notifications to the chat frame."],
			key = "chatOutput",
		},
		{
			type = "CheckButton",
			text = L["Screenshot"],
			tooltip = L["Saves a screenshot on a new record."],
			key = "screenshot",
		},
		{
			type = "Dropdown",
			text = L["Sound effect"],
			key = "sound",
			func = function(self, value)
				-- hack not to play the sound when settings are loaded from a triggered event
				if not GetMouseButtonClicked() then return end
				PlaySoundFile(LSM:Fetch("sound", value))
			end,
			width = 160,
			menuList = function() return LSM:List("sound") end,
		},
	}

	config:CreateOptions(options)
end


local defaults = {
	profile = {
		PvE = true,
		PvP = true,
		ignoreVulnerability = true,
		shortFormat = false,
		spellTooltips = true,
		detailedTooltip = false,
		tooltipSort = "highest",
		oldRecord = false,
		chatOutput = false,
		screenshot = false,
		sound = "None",
		-- WoW: Forever port: UNIT_COMBAT tracking
		unitCombatSoloOnly = true,
		unitCombatIgnoreReactive = true,
		-- turn on the combat log file for tools/critline_log.py (LogImport.lua)
		unitCombatAutoLog = true,
		-- best guess per-spell records (UnitCombat.lua)
		unitCombatPerSpell = false,
		unitCombatKeepSchool = true,
		unitCombatSpellWindow = 2.5,
	},
	global = {
		spellMappings = {},
		tooltipMappings = {},
		spellNameOverrides = {
			-- pre-add form name to hybrid druid abilities, so the user can tell which is cat and which is bear
			-- [33878] = format("%s (%s)", GetSpellName(33878), GetSpellName(5487)), -- Mangle (Bear Form)
			-- [33876] = format("%s (%s)", GetSpellName(33876), GetSpellName(768)), -- Mangle (Cat Form)
			-- [779]   = format("%s (%s)", GetSpellName(779),   GetSpellName(5487)), -- Swipe (Bear Form)
			-- [62078] = format("%s (%s)", GetSpellName(62078), GetSpellName(768)), -- Swipe (Cat Form)
		},
		spellIconOverrides = {},
		-- WoW: Forever port: register for the combat log even when the client appears to block it
		forceCombatLog = false,
		-- WoW: Forever port: what per-spell guessing has learned, per spell ID
		unitCombatSpells = {},
	},
}

-- which trees are enabled by default for a given class
-- if not specified; defaults to only damage enabled
local treeDefaults = {
	DRUID	= {heal = true},
	HUNTER	= {pet  = true},
	MONK	= {heal = true},
	PALADIN	= {heal = true},
	PRIEST	= {heal = true},
	SHAMAN	= {heal = true},
	WARLOCK	= {pet  = true},
}

-- WoW: Forever port: per character diagnostics in SavedVariables, so problems can be read back after a session
function Critline:DiagStep(text)
	local steps = CritlineDiag.steps
	steps[#steps + 1] = text
end

function Critline:OnInitialize()
	CritlineDiag = {
		session = date("%Y-%m-%d %H:%M:%S"),
		version = C_AddOns.GetAddOnMetadata(addonName, "Version"),
		build = (select(4, GetBuildInfo())),
		project = WOW_PROJECT_ID,
		steps = {},
		log = {},
		errors = {},
	}
	self:DiagStep("OnInitialize")
	self:DiagStep("Files loaded: "..table.concat(self.loadedFiles or {}, ", "))

	local AceDB = LibStub("AceDB-3.0")
	local db = AceDB:New("CritlineDB", defaults, nil)
	self.db = db

	config:SetDatabase(self.db, true)
	config:SetHandler(self)

	local percharDefaults = {
		profile = treeDefaults[playerClass] or {},
	}
	-- everyone wants damage!
	percharDefaults.profile.dmg = true
	-- set these to false rather than nil if disabled, for consistency
	percharDefaults.profile.heal = percharDefaults.profile.heal or false
	percharDefaults.profile.pet = percharDefaults.profile.pet or false
	percharDefaults.profile.spells = {
		dmg  = {},
		heal = {},
		pet  = {},
	}

	local percharDB = AceDB:New("CritlinePerCharDB", percharDefaults)
	self.percharDB = percharDB

	-- dual spec support
	-- WoW: Forever port: another addon's newer LibDualSpec may take over; don't let it stop record tracking
	-- Classic Era: the library doesn't load outside Season of Discovery, so it may be missing
	local LibDualSpec = LibStub("LibDualSpec-1.0", true)
	if LibDualSpec then
		local ok, err = pcall(function()
			LibDualSpec:EnhanceDatabase(self.db, addonName)
			LibDualSpec:EnhanceDatabase(self.percharDB, addonName)
		end)
		if not ok then
			self.dualSpecError = err
			self:Message("Dual spec profiles are unavailable: "..tostring(err))
		end
		self:DiagStep("LibDualSpec "..(ok and "ok" or "error: "..tostring(err)))
	else
		self:DiagStep("LibDualSpec not available")
	end

	db.RegisterCallback(self, "OnProfileChanged", "LoadSettings")
	db.RegisterCallback(self, "OnProfileCopied", "LoadSettings")
	db.RegisterCallback(self, "OnProfileReset", "LoadSettings")

	percharDB.RegisterCallback(self, "OnProfileChanged", "LoadPerCharSettings")
	percharDB.RegisterCallback(self, "OnProfileCopied", "LoadPerCharSettings")
	percharDB.RegisterCallback(self, "OnProfileReset", "LoadPerCharSettings")

	if self:IsCombatLogAvailable() then
		-- some clients have the combat log API but refuse the event; fall back to UNIT_COMBAT then
		local ok, err = pcall(self.RegisterEvent, self, "COMBAT_LOG_EVENT_UNFILTERED")
		if ok then
			self.trackingMode = "combat log"
		else
			self:DiagStep("Combat log registration failed: "..tostring(err))
			tinsert(CritlineDiag.errors, tostring(err))
		end
	end
	if self.trackingMode then
		-- combat log registered
	elseif self.unitCombat then
		self.trackingMode = "UNIT_COMBAT"
		self.unitCombat:Enable()
		self:Message(L["The combat log is closed to addons on this game client. Records are kept per damage school, read from your target's combat events."])
	else
		self:Message(L["Combat log access is blocked by this game client. Existing records are shown, but no new records can be registered."])
	end
	self:DiagStep("Tracking: "..tostring(self.trackingMode))
	self:RegisterEvent("PLAYER_ENTERING_WORLD")

	spellMappings = db.global.spellMappings
	tooltipMappings = db.global.tooltipMappings
	spellNameOverrides = db.global.spellNameOverrides
	spellIconOverrides = db.global.spellIconOverrides

	-- purge invalid spell mappings
	for k, v in pairs(spellMappings) do
		if not GetSpellLink(v) then
			spellMappings[k] = nil
		end
	end

	self:LoadSettings()
	self:LoadPerCharSettings()
	self:DiagStep("OnInitialize done")
end

function Critline:LoadSettings()
	callbacks:Fire("SettingsLoaded")
	config:SetupControls()
end

function Critline:LoadPerCharSettings()
	self:FixSpells()
	self:BuildSpellArray()

	callbacks:Fire("PerCharSettingsLoaded")
	self:UpdateTopRecords()
	self:UpdateTooltips()

	config:SetupControls()
end

function Critline:FixSpells()
	for k, tree in pairs(self.percharDB.profile.spells) do
		for spellID, spell in pairs(tree) do
			-- merge any spell remnants that has gotten new mappings, into their new spell ID
			local spellMapping = spellMappings[spellID]
			if spellMapping and spellMapping ~= spellID then
				local map = tree[spellMapping] or spell
				for i = 1, 2 do
					map[i] = map[i] or spell[i]
				end
				tree[spellID] = nil
			end

			-- remove spells that have been taken out of the game (school entries have no spell)
			if not self:IsSchoolID(spellID) and not GetSpellLink(spellID) then
				tree[spellID] = nil
			end
		end
	end
end

local healEvents = {
	SPELL_HEAL = true,
	SPELL_PERIODIC_HEAL = true,
	SPELL_AURA_APPLIED = true,
	SPELL_AURA_REFRESH = true,
}

-- the spell ID you know for a spell seen in the combat log (another rank of it, for example)
function Critline:GetPlayerSpellID(spellID, spellName)
	local cachedID = spellIDCache[spellID]
	if cachedID then
		return cachedID
	elseif not IsPlayerSpell(spellID) then
		local spellLink = GetSpellLink(spellName)
		if spellLink then
			local id = tonumber(spellLink:match("spell:(%d+)"))
			if id and IsPlayerSpell(id) then
				spellIDCache[spellID] = id
				return id
			end
		end
	else
		-- cache either way so we don't have to check with IsPlayerSpell when we know that it is
		spellIDCache[spellID] = spellID
	end
	return spellID
end

-- the spell ID a record is kept under, after the user's spell mappings
function Critline:GetMappedSpellID(spellID)
	return spellMappings[spellID] or spellID
end

function Critline:COMBAT_LOG_EVENT_UNFILTERED()
	local timestamp, eventType, hideCaster, sourceGUID, sourceName, sourceFlags, sourceFlags2, destGUID, destName, destFlags, destFlags2,
		arg12, arg13, arg14, arg15, arg16, arg17, arg18, arg19, arg20, arg21 = CombatLogGetCurrentEventInfo()
	local isPet

	-- if sourceGUID is not us or our pet, we leave
	if not CombatLog_Object_IsA(sourceFlags, COMBATLOG_FILTER_MINE) then
		-- only register if it's a real pet, or a guardian tree pet that's included in the filter
		if self:IsMyPet(sourceFlags, sourceGUID) then
			isPet = true
			-- self:Debug(format("This is my pet (%s)", sourceName))
		else
			-- self:Debug("This is not me, my trap or my pet; return.")
			return
		end
	else
		-- self:Debug(format("This is me or my trap (%s)", sourceName))
	end

	local isPeriodic
	local periodic = 1
	local isHeal = healEvents[eventType]
	-- we don't care about healing done by the pet
	if isHeal and isPet then
		self:Debug("Pet healing. Return.")
		return
	end
	if eventType == "SPELL_PERIODIC_DAMAGE" or eventType == "SPELL_PERIODIC_HEAL" then
		isPeriodic = true
		periodic = 2
	end

	local combatEvent = combatEvents[eventType]
	if not combatEvent then
		return
	end

	-- get the relevants arguments
	local spellID, spellName, amount, resisted, critical = combatEvent(arg12, arg13, arg14, arg15, arg16, arg17, arg18, arg19, arg20, arg21)

	local rawID = spellID
	spellID = self:GetPlayerSpellID(spellID, spellName)

	-- if we don't have a destName (who we hit or healed) and we don't have a sourceName (us or our pets) then we leave
	if not destName then
		self:Debug(format("No target info for %s (%d).", spellName, spellID))
		return
	end

	-- return if the event has no amount (non-absorbing aura applied)
	if not amount then
		return
	end

	local spellMapping = spellMappings[spellID]
	if spellMapping then
		spellID = spellMapping
	end

	-- some absorb effects seem to have a floating point amount
	amount = floor(amount)

	if amount <= 0 then
		self:Debug(format("Amount <= 0. (%s) Return.", self:GetFullSpellName(spellName, periodic)))
		return
	end

	local tree = "dmg"

	if isPet then
		tree = "pet"
	elseif isHeal then
		tree = "heal"
	end

	-- exit if not recording tree dmg
	if not self.percharDB.profile[tree] then
		self:Debug(format("Not recording %s spells. Return.", tree))
		return
	end

	local targetLevel = self:GetLevelFromGUID(destGUID)
	local passed, isFiltered
	if self.filters then
		passed, isFiltered = self.filters:SpellPassesFilters(tree, spellName, spellID, isPeriodic, destGUID, destName, targetLevel, rawID)
		if not passed then
			return
		end
	end

	local isPvPTarget = band(destFlags, COMBATLOG_OBJECT_CONTROL_PLAYER) ~= 0
	local friendlyFire = band(destFlags, COMBATLOG_OBJECT_REACTION_FRIENDLY) ~= 0
	local hostileTarget = band(destFlags, COMBATLOG_OBJECT_REACTION_HOSTILE) ~= 0

	if not (isPvPTarget or self.db.profile.PvE or isHeal) then
		self:Debug(format("%s is an NPC and PvE damage is not registered.", destName))
		return
	end

	if isPvPTarget and not (self.db.profile.PvP or isHeal or friendlyFire) then
		self:Debug(format("%s is a player and PvP damage is not registered.", destName))
		return
	end

	-- ignore damage done to friendly targets
	if friendlyFire and not isHeal then
		self:Debug(format("Skipped %s @ %s. Friendly fire.", GetSpellLink(rawID), destName))
		return
	end

	-- ignore healing done to hostile targets
	if hostileTarget and isHeal then
		self:Debug(format("Skipped %s @ %s. Healing hostile target", GetSpellLink(rawID), destName))
		return
	end

	-- ignore vulnerability damage if necessary
	if self.db.profile.ignoreVulnerability and resisted and resisted < 0 then
		amount = amount + resisted
		self:Debug(format("%d vulnerability damage ignored for a real value of %d.", abs(resisted), amount))
	end

	self:StoreRecord(tree, spellID, periodic, amount, critical, destName, targetLevel, isPvPTarget, isFiltered)
end

-- store a hit if it beats the current record; shared by the combat log and UNIT_COMBAT (WoW: Forever) handlers
function Critline:StoreRecord(tree, spellID, periodic, amount, critical, destName, targetLevel, isPvPTarget, isFiltered)
	local hitType = critical and "crit" or "normal"
	local data = self:GetSpellInfo(tree, spellID, periodic)
	local arrayData

	local spellName = self:GetSpellName(spellID)

	-- create spell database entries as required
	if not data then
		self:Debug(format("Creating data for %s (%s)", self:GetFullSpellName(spellName, periodic), tree))
		data, arrayData = self:AddSpell(tree, spellID, periodic, spellName, isFiltered)
		self:UpdateSpells(tree)
	end

	if not data[hitType] then
		data[hitType] = {amount = 0}
		(arrayData or self:GetSpellArrayEntry(tree, spellID, periodic))[hitType] = data[hitType]
	end

	data = data[hitType]

	-- if new amount is larger than the stored amount we'll want to store it
	if amount > data.amount then
		self:NewRecord(tree, spellID, spellName, periodic, amount, critical, data, isFiltered)

		if not isFiltered then
			-- update the highest record if needed
			local topRecords = topRecords[tree]
			if amount > topRecords[hitType] then
				topRecords[hitType] = amount
				callbacks:Fire("OnNewTopRecord", tree)
			end
		end

		data.amount = amount
		data.target = destName
		data.targetLevel = targetLevel
		data.isPvPTarget = isPvPTarget

		self:UpdateRecords(tree, isFiltered)
	end
end

function Critline:PLAYER_ENTERING_WORLD()
	local name, instanceType, difficultyID, difficultyName, maxPlayers, dynamicDifficulty, isDynamic, instanceMapID = GetInstanceInfo()
	bossLevel = RAID_BOSS_LEVELS[instanceMapID] or -1
end

function Critline:IsMyPet(flags, guid)
	local _, _, _, _, _, npcID = strsplit("-", guid)
	local isMyPet = CombatLog_Object_IsA(flags, COMBATLOG_FILTER_MY_PET)
	local isGuardian = band(flags, COMBATLOG_OBJECT_TYPE_GUARDIAN) ~= 0
	return isMyPet and ((not isGuardian and HasPetUI()) or classPets[npcID])
end

local levelCache = {}

-- not every client has all of these tooltip strings (Classic Era lacks some)
local levelStrings = {}
for _, pattern in ipairs({
	{TOOLTIP_UNIT_LEVEL, "(%d+)"},
	{TOOLTIP_UNIT_LEVEL_RACE, "(%d+)", ".+"},
	{TOOLTIP_UNIT_LEVEL_RACE_TYPE, "(%d+)", ".+", ".+"},
	{TOOLTIP_UNIT_LEVEL_TYPE, "(%d+)", ".+"},
	{TOOLTIP_UNIT_LEVEL_CLASS, "(%d+)", ".+"},
}) do
	if type(pattern[1]) == "string" then
		levelStrings[#levelStrings + 1] = pattern[1]:format(unpack(pattern, 2))
	end
end

function Critline:GetLevelFromGUID(destGUID)
	if levelCache[destGUID] then
		return levelCache[destGUID]
	end

	local level = bossLevel

	-- the target's level is known without a tooltip
	if UnitGUID("target") == destGUID then
		local targetLevel = UnitLevel("target")
		if type(targetLevel) == "number" and targetLevel > 0 then
			return targetLevel
		end
	end

	local tooltipData = C_TooltipInfo and C_TooltipInfo.GetHyperlink("unit:"..destGUID)
	if not (tooltipData and tooltipData.lines) then
		return level
	end

	for i, line in ipairs(tooltipData.lines) do
		local text = line.leftText
		for i, v in ipairs(levelStrings) do
			local level = text and text:match(v)
			if level then
				level = tonumber(level) or bossLevel
				levelCache[destGUID] = level
				return level
			end
		end
	end
	return level
end

function Critline:Message(...)
	print("|cffffff00Critline:|r", ...)
end

function Critline:Debug(...)
	if debugging then
		print("|cff56a3ffCritlineDebug:|r", ...)
	end
end

function Critline:ToggleDebug()
	debugging = not debugging
	self:Message("Debugging "..(debugging and "enabled" or "disabled"))
end

-- WoW: Forever shares Midnight's addon restrictions: the combat log is closed to addons, and registering
-- COMBAT_LOG_EVENT_UNFILTERED raises ADDON_ACTION_FORBIDDEN. The secret value API is the tell, but Classic Era
-- (1.15.x) has that API too with an open combat log, so it only counts on Forever (16xxx) and Midnight (12xxxx+).
function Critline:IsCombatLogAvailable()
	if self.db and self.db.global.forceCombatLog then
		return true
	end
	if CombatLogGetCurrentEventInfo == nil then
		return false
	end
	if issecretvalue == nil then
		return true
	end
	local toc = select(4, GetBuildInfo()) or 0
	local restricted = toc >= 120000 or (toc >= 16000 and toc < 20000)
	return not restricted
end

-- WoW: Forever port: one command that shows why records may not be registered
function Critline:PrintStatus()
	local profile = self.db.profile
	local trees = self.percharDB.profile
	self:Message(format("%s, tracking: %s", C_AddOns.GetAddOnMetadata(addonName, "Version") or "?", self.trackingMode or "|cffff0000not started|r"))
	self:Message(format("Record damage: %s, healing: %s, pet: %s; PvE: %s, PvP: %s", tostring(trees.dmg), tostring(trees.heal), tostring(trees.pet), tostring(profile.PvE), tostring(profile.PvP)))
	self:Message(format("In group: %s, only record while solo: %s", tostring(IsInGroup()), tostring(profile.unitCombatSoloOnly)))
	if self.filters then
		self:Message(format("Level filter: %s, ignore outdoor bosses: %s", tostring(self.filters.profile.levelFilter), tostring(self.filters.profile.ignoreOutdoorBosses)))
	end
	if self.dualSpecError then
		self:Message("Dual spec error: "..tostring(self.dualSpecError))
	end
	if self.unitCombat then
		self.unitCombat:PrintStatus()
	end
end

function Critline:ToggleForceCombatLog()
	local global = self.db.global
	global.forceCombatLog = not global.forceCombatLog
	self:Message(format("Forced combat log tracking %s. Type /reload to apply.", global.forceCombatLog and "enabled" or "disabled"))
end

function Critline:OpenConfig()
	config:Open()
end

function Critline:NewRecord(tree, spellID, spellName, periodic, amount, critical, prevRecord, isFiltered)
	-- records imported from combat log files are listed once afterwards, without a splash or sound each
	if self.importedRecords then
		if not isFiltered then
			tinsert(self.importedRecords, format("%s%s %s", critical and "|cffff0000"..L["critical "].."|r" or "", self:GetFullSpellName(spellName, periodic, true), self:ShortenNumber(amount)))
		end
		return
	end
	callbacks:Fire("NewRecord", tree, spellID, spellName, periodic, amount, critical, prevRecord, isFiltered)

	if isFiltered then
		return
	end

	amount = self:ShortenNumber(amount)

	if self.db.profile.oldRecord and prevRecord.amount > 0 then
		amount = format("%s (%s)", amount, self:ShortenNumber(prevRecord.amount))
	end

	if self.db.profile.chatOutput then
		self:Message(format(L["New %s%s record - %s"], critical and "|cffff0000"..L["critical "].."|r" or "", self:GetFullSpellName(spellName, periodic, true), amount))
	end

	if self.db.profile.screenshot then
		Screenshot()
	end

	PlaySoundFile(LSM:Fetch("sound", self.db.profile.sound))
end

local FIRST_NUMBER_CAP = FIRST_NUMBER_CAP:lower()

function Critline:ShortenNumber(amount)
	if tonumber(amount) and self.db.profile.shortFormat then
		if amount >= 1e7 then
			amount = (floor(amount / 1e5) / 10)..(SECOND_NUMBER_CAP or "M")
		elseif amount >= 1e6 then
			amount = (floor(amount / 1e4) / 100)..(SECOND_NUMBER_CAP or "M")
		elseif amount >= 1e4 then
			amount = (floor(amount / 100) / 10)..FIRST_NUMBER_CAP
		end
	end
	return amount
end

function Critline:BuildSpellArray(tree)
	if not tree then
		for tree in pairs(trees) do
			self:BuildSpellArray(tree)
		end
		return
	end

	local array = spellArrays[tree]
	wipe(array)
	for spellID, spell in pairs(self.percharDB.profile.spells[tree]) do
		for i, v in pairs(spell) do
			array[#array + 1] = {
				id = spellID,
				name = self:GetSpellName(spellID) or tostring(spellID),
				filtered = v.filtered,
				periodic = i,
				normal = v.normal,
				crit = v.crit,
			}
		end
	end
end

function Critline:GetSpellArrayEntry(tree, spellID, periodic)
	for i, spell in ipairs(spellArrays[tree]) do
		if spell.id == spellID and spell.periodic == periodic then
			return spell
		end
	end
end

-- local previousTree
-- local previousSort

function Critline:GetSpellArray(tree, useProfileSort)
	local array = spellArrays[tree]
	if useProfileSort ~= false then
		local sortMethod = useProfileSort and self.db.profile.tooltipSort or "alpha"
		-- no need to sort if it's already sorted the way we want it
		-- if sortMethod ~= previousSort or tree ~= previousTree then
			sort(array, recordSorters[sortMethod])
			-- previousTree = tree
			-- previousSort = sortMethod
		-- end
	end
	return array
end

-- return spell table from database, given tree, spell name and isPeriodic value
function Critline:GetSpellInfo(tree, spellID, periodic)
	local spell = self.percharDB.profile.spells[tree][spellID]
	return spell and spell[periodic]
end

-- WoW: Forever port: records read from UNIT_COMBAT are stored per damage school, under the negated school mask
local SCHOOL_ICONS = {
	[1]  = [[Interface\Icons\INV_Sword_04]],
	[2]  = [[Interface\Icons\Spell_Holy_HolyBolt]],
	[4]  = [[Interface\Icons\Spell_Fire_FlameBolt]],
	[8]  = [[Interface\Icons\Spell_Nature_Lightning]],
	[16] = [[Interface\Icons\Spell_Frost_FrostBolt02]],
	[32] = [[Interface\Icons\Spell_Shadow_ShadowBolt]],
	[64] = [[Interface\Icons\Spell_Nature_StarFall]],
}

local SCHOOL_NAMES = {
	[1]  = STRING_SCHOOL_PHYSICAL,
	[2]  = STRING_SCHOOL_HOLY,
	[4]  = STRING_SCHOOL_FIRE,
	[8]  = STRING_SCHOOL_NATURE,
	[16] = STRING_SCHOOL_FROST,
	[32] = STRING_SCHOOL_SHADOW,
	[64] = STRING_SCHOOL_ARCANE,
}

function Critline:IsSchoolID(spellID)
	return type(spellID) == "number" and spellID < 0
end

function Critline:GetSchoolName(schoolMask)
	local GetSchoolString = C_Spell.GetSchoolString or GetSchoolString
	if GetSchoolString then
		local ok, name = pcall(GetSchoolString, schoolMask)
		if ok and type(name) == "string" and name ~= "" then
			return name
		end
	end
	return SCHOOL_NAMES[schoolMask] or format("%s (%d)", UNKNOWN, schoolMask)
end

function Critline:GetSpellName(spellID, raw)
	if self:IsSchoolID(spellID) then
		return (not raw and spellNameOverrides[spellID]) or self:GetSchoolName(-spellID)
	end
	local spellName = spellNameCache[spellID] or GetSpellName(spellID)
	spellNameCache[spellID] = spellName
	return (not raw and spellNameOverrides[spellID]) or spellName
end

function Critline:GetSpellTexture(spellID)
	if self:IsSchoolID(spellID) then
		return spellIconOverrides[spellID] or SCHOOL_ICONS[-spellID] or [[Interface\Icons\INV_Misc_QuestionMark]]
	end
	local spellTexture = spellIconOverrides[spellID] or spellTextureCache[spellID] or C_Spell.GetSpellTexture(spellID)
	spellTextureCache[spellID] = spellTexture
	return spellTexture
end

function Critline:GetFullSpellName(spellName, periodic, verbose)
	if periodic == 2 then
		spellName = format("%s (%s)", spellName, verbose and L["tick"] or "*")
	end
	return spellName
end

function Critline:GetFullTargetName(spell)
	local suffix = ""
	if spell.isPvPTarget then
		suffix = format(" (%s)", PVP)
	end
	return format("%s%s", spell.target, suffix)
end

-- retrieves the top, non filtered record amounts and spell names for a given tree
function Critline:UpdateTopRecords(tree)
	if not tree then
		for tree in pairs(topRecords) do
			self:UpdateTopRecords(tree)
		end
		return
	end

	local normalRecord, critRecord = 0, 0

	for spellID, spell in pairs(self.percharDB.profile.spells[tree]) do
		for i, v in pairs(spell) do
			if not (self.filters and v.filtered) then
				local normal = v.normal
				if normal then
					normalRecord = max(normal.amount, normalRecord)
				end
				local crit = v.crit
				if crit then
					critRecord = max(crit.amount, critRecord)
				end
			end
		end
	end
	local topRecords = topRecords[tree]
	topRecords.normal = normalRecord
	topRecords.crit = critRecord

	callbacks:Fire("OnNewTopRecord", tree)
end

-- retrieves the top, non filtered record amounts and spell names for a given tree
function Critline:GetHighest(tree)
	local topRecords = topRecords[tree]
	return topRecords.normal, topRecords.crit
end

function Critline:AddSpell(tree, spellID, periodic, spellName, filtered)
	local spells = self.percharDB.profile.spells[tree]

	local spell = spells[spellID] or {}
	spells[spellID] = spell
	spell[periodic] = {filtered = filtered}

	local spellArray = spellArrays[tree]
	local arrayData = {
		id = spellID,
		name = spellName,
		filtered = filtered,
		periodic = periodic,
	}
	spellArray[#spellArray + 1] = arrayData

	return spell[periodic], arrayData
end

function Critline:DeleteSpell(tree, spellID, periodic)
	do
		local tree = self.percharDB.profile.spells[tree]
		local spell = tree[spellID]
		spell[periodic] = nil

		-- remove this entire spell entry if neither direct nor tick entries remain
		if not spell[3 - periodic] then
			tree[spellID] = nil
		end
	end

	for i, v in ipairs(spellArrays[tree]) do
		if v.id == spellID and v.periodic == periodic then
			tremove(spellArrays[tree], i)
			self:Message(format(L["Reset %s (%s) records."], self:GetFullSpellName(v.name, v.periodic), trees[tree].label))
			break
		end
	end

	self:UpdateTopRecords(tree)
end

-- this "fires" when spells are added to/removed from the database
function Critline:UpdateSpells(tree)
	if tree then
		doTooltipUpdate[tree] = true
		callbacks:Fire("SpellsChanged", tree)
	else
		for k in pairs(tooltips) do
			self:UpdateSpells(k)
		end
	end
end

-- this "fires" when a new record has been registered
function Critline:UpdateRecords(tree, isFiltered)
	if tree then
		doTooltipUpdate[tree] = true
		callbacks:Fire("RecordsChanged", tree, isFiltered)
	else
		for k in pairs(tooltips) do
			self:UpdateRecords(k, isFiltered)
		end
	end
end

function Critline:UpdateTooltips()
	for k in pairs(tooltips) do
		doTooltipUpdate[k] = true
	end
end

local LETHAL_LEVEL = "??"
local leftFormat = "|cffc0c0c0%s:|r %s"
local leftFormatIndent = leftFormat
local rightFormat = format("%s%%s|r (%%s)", HIGHLIGHT_FONT_COLOR_CODE)
local recordFormat = format("%s%%s|r", GREEN_FONT_COLOR_CODE)
local r, g, b = HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b

function Critline:ShowTooltip(tree)
	if doTooltipUpdate[tree] then
		self:UpdateTooltip(tree)
	end
	local r, g, b = r, g, b
	local rR, gR, bR
	GameTooltip:AddLine("Critline "..trees[tree].label, r, g, b)
	if not self.db.profile.detailedTooltip then
		-- advanced tooltip uses different text color
		rR, gR, bR = r, g, b
		r, g, b = nil
	end
	local tooltip = tooltips[tree]
	for i = 1, #tooltips[tree] do
		local v = tooltip[i]
		-- v is either an array containing the left and right tooltip strings, or a single string
		if type(v) == "table" then
			local left, right = unpack(v)
			GameTooltip:AddDoubleLine(left, right, r, g, b, rR, gR, bR)
		else
			GameTooltip:AddLine(v)
		end
	end
	GameTooltip:Show()
end

function Critline:UpdateTooltip(tree)
	local tooltip = tooltips[tree]
	wipe(tooltip)

	local normalRecord, critRecord = self:GetHighest(tree)
	local n = 1

	for _, v in ipairs(self:GetSpellArray(tree, true)) do
		if not (self.filters and self:GetSpellInfo(tree, v.id, v.periodic).filtered) then
			local spellName = self:GetFullSpellName(v.name, v.periodic)

			-- if this is a DoT/HoT, and a direct entry exists, add the proper suffix
			-- if v.periodic == 2 and not (self.filters and self.filters:IsFilteredSpell(tree, v.spellID, 1)) then
				-- spellName = self:GetFullSpellName(v.spellID, 2)
			-- end

			if self.db.profile.detailedTooltip then
				tooltip[n] = spellName
				n = n + 1
				tooltip[n] = {self:GetTooltipLine(v, "normal", tree)}
				n = n + 1
				tooltip[n] = {self:GetTooltipLine(v, "crit", tree)}
			else
				local normalAmount, critAmount = 0, 0

				-- color the top score amount green
				local normal = v.normal
				if normal then
					normalAmount = self:ShortenNumber(normal.amount)
					normalAmount = normal.amount == normalRecord and GREEN_FONT_COLOR_CODE..normalAmount..FONT_COLOR_CODE_CLOSE or normalAmount
				end

				local crit = v.crit
				if crit then
					critAmount = self:ShortenNumber(crit.amount)
					critAmount = crit.amount == critRecord and GREEN_FONT_COLOR_CODE..critAmount..FONT_COLOR_CODE_CLOSE or critAmount
				end

				tooltip[n] = {spellName, crit and format("%s / %s", normalAmount, critAmount) or normalAmount}
			end

			n = n + 1
		end
	end

	if #tooltip == 0 then
		tooltip[1] = L["No records"]
	end

	doTooltipUpdate[tree] = nil
end

local hitTypes = {
	normal = L["Normal"],
	crit = L["Crit"],
}

function Critline:GetTooltipLine(data, hitType, tree)
	local leftFormat = tree and "   "..leftFormat or leftFormat
	data = data and data[hitType]
	if data then
		local amount = self:ShortenNumber(data.amount)
		if tree and data.amount == topRecords[tree][hitType] then
			amount = format(recordFormat, amount)
		end
		local level = data.targetLevel
		level = level > 0 and level or LETHAL_LEVEL
		return format(leftFormat, hitTypes[hitType], amount), format(rightFormat, self:GetFullTargetName(data), level), r, g, b
	end
end

function Critline:AddTooltipLine(data, tree)
	GameTooltip:AddDoubleLine(self:GetTooltipLine(data, "normal", tree))
	GameTooltip:AddDoubleLine(self:GetTooltipLine(data, "crit", tree))
end

local funcset = {}

for k in pairs(trees) do
	funcset[k] = function(spellID)
		local spell = Critline.percharDB.profile.spells[k][spellID]
		if not spell then
			return
		end
		local direct = spell[1]
		local tick = spell[2]
		if Critline.filters then
			direct = direct and not direct.filtered and direct
			tick = tick and not tick.filtered and tick
		end
		return direct, tick
	end
end

local function addLine(header, nonTick, tick)
	if header then
		GameTooltip:AddLine(header)
	end
	Critline:AddTooltipLine(nonTick)
	if tick and nonTick then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(L["Tick"])
	end
	Critline:AddTooltipLine(tick)
end

local function onSpellTooltip(self)
	if self ~= GameTooltip then
		return
	end

	if self.Critline then
		return
	end

	self.Critline = true

	-- older clients return name, rank, ID
	local spellName, spellID, oldSpellID = self:GetSpell()
	if type(spellID) ~= "number" then
		spellID = oldSpellID
	end
	if type(spellID) ~= "number" then
		return
	end

	if debugging then
		self:AddLine(format("Spell ID: |cffffffff%d|r", spellID))
	end

	if not Critline.db.profile.spellTooltips then
		return
	end

	spellID = tooltipMappings[spellID] or spellID

	local dmg1, dmg2 = funcset.dmg(spellID)
	local dmg = dmg1 or dmg2

	local heal1, heal2 = funcset.heal(spellID)
	local heal = heal1 or heal2

	-- ignore pet auto attack records here, since that's handled by another function
	local pet1, pet2 = spellID ~= AUTO_ATTACK_ID and funcset.pet(spellID)
	local pet = pet1 or pet2

	if dmg or heal or pet then
		self:AddLine(" ")
	end

	if dmg then
		addLine((heal or pet) and L["Damage"], dmg1, dmg2)
	end

	if heal then
		if dmg then
			GameTooltip:AddLine(" ")
		end
		addLine((dmg or pet) and L["Healing"], heal1, heal2)
	end

	if pet then
		if dmg or heal then
			GameTooltip:AddLine(" ")
		end
		addLine((dmg or heal) and L["Pet"], pet1, pet2)
	end
end

-- TooltipDataProcessor is missing on older clients (Classic Era); they have OnTooltipSetSpell instead
if TooltipDataProcessor and Enum.TooltipDataType then
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, onSpellTooltip)
elseif GameTooltip:HasScript("OnTooltipSetSpell") then
	GameTooltip:HookScript("OnTooltipSetSpell", onSpellTooltip)
end

GameTooltip:HookScript("OnTooltipCleared", function(self)
	self.Critline = nil
end)

hooksecurefunc(GameTooltip, "SetPetAction", function(self, action)
	if not Critline.db.profile.spellTooltips then
		return
	end

	if GetPetActionInfo(action) == "PET_ACTION_ATTACK" then
		addLine(" ", (funcset.pet(AUTO_ATTACK_ID)))
		self:Show()
	end
end)
-- diagnostics: this file loaded to the end
do
	local ns = select(2, ...)
	ns.loadedFiles = ns.loadedFiles or {}
	ns.loadedFiles[#ns.loadedFiles + 1] = "Core"
end
