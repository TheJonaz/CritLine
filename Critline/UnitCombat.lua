local addonName, addon = ...

-- WoW: Forever port: the combat log is closed to addons, so hits are read from UNIT_COMBAT instead.
-- That event names neither the spell nor the attacker, so records are kept per damage school, and a hit
-- only counts while you are attacking (auto attack, auto repeat or a cast in the last few seconds).
-- Optionally (off by default) a hit is matched to the spell you just cast, to guess per-spell records.

local module = CreateFrame("Frame")
addon.unitCombat = module

local L = addon.L
local issecretvalue = issecretvalue
local GetTime = GetTime
local abs = math.abs
local GetSpellName = C_Spell.GetSpellName

-- seconds a hit may trail your cast (travel time)
local ACTION_WINDOW = 3
-- Thorns and damage shields strike back the moment you are hit
local REACTIVE_WINDOW = 0.2

-- per-spell guessing
local AUTO_ATTACK_ID = 6603
-- melee swings and ranged auto shots repeat on their own, without a cast event
local AUTO_REPEAT_IDS = {[6603] = true, [75] = true}
-- a spell gets its own records once this many casts were seen and enough of them hit
local CONFIRM_CASTS = 3
local CONFIRM_RATE = 0.5
-- counts are halved past this, so learned data adapts
local MAX_COUNT = 40
-- casts older than this are dropped regardless of the window setting
local MAX_WINDOW = 5
-- instant melee abilities hit right away; a physical hit later than this while auto attack is on is a swing
local MELEE_WINDOW = 0.4

local lastCastTime = -math.huge
local lastHitTakenTime = -math.huge
local meleeActive, autoRepeatActive = false, false

-- for /cl status
local lastEvent, lastEventTime, lastResult
-- tell the player once per session that the client hides combat values
local secretNoticeShown = false

local function isSecret(...)
	if not issecretvalue then
		return false
	end
	for i = 1, select("#", ...) do
		if issecretvalue((select(i, ...))) then
			return true
		end
	end
	return false
end

-- returns value, or fallback if the value is secret
local function readable(value, fallback)
	if isSecret(value) then
		return fallback
	end
	return value
end

-- keep the last hits and their results in CritlineDiag (SavedVariables)
local MAX_LOG = 60

local function logResult()
	if not (CritlineDiag and lastEvent) then return end
	local log = CritlineDiag.log
	log[#log + 1] = format("%s %s -> %s", date("%H:%M:%S"), lastEvent, lastResult or "?")
	if #log > MAX_LOG then
		tremove(log, 1)
	end
end

-- remember why a hit was not recorded
local function skip(reason)
	lastResult = "skipped: "..reason
	addon:Debug("Skipped hit. "..reason..".")
	logResult()
end

local function castRecently()
	return GetTime() - lastCastTime <= ACTION_WINDOW
end

local function isAttacking()
	return meleeActive or autoRepeatActive or castRecently()
end

-- your pet is attacking your target
local function petAttacking()
	if not readable(UnitExists("pet"), false) then
		return false
	end
	return readable(UnitIsUnit("pettarget", "target"), false) == true
end

-- mob tagged by someone outside your group: its damage isn't yours
local function tappedByOthers()
	return UnitIsTapDenied and readable(UnitIsTapDenied("target"), false) == true
end

--------------------------------------------------------------------------------
-- Per-spell guessing
--
-- UNIT_SPELLCAST_SUCCEEDED tells which spell you cast; UNIT_COMBAT tells that something hit your target.
-- A hit is matched to the oldest recent cast that hasn't hit yet and whose school (learned from earlier hits)
-- matches. A spell only gets its own records once most of its casts were followed by a hit, so casts that
-- deal no damage (Sunder Armor, Hunter's Mark) don't take the credit for your auto attacks.
--------------------------------------------------------------------------------

local recentCasts = {}
local channelCast

local function perSpellEnabled()
	return addon.db.profile.unitCombatPerSpell
end

local function learned()
	return addon.db.global.unitCombatSpells
end

local function getStats(spellID)
	local spells = learned()
	local stats = spells[spellID]
	if not stats then
		stats = {casts = 0, hits = 0}
		spells[spellID] = stats
	end
	return stats
end

local function halve(tbl)
	for k, v in pairs(tbl) do
		if type(v) == "number" then
			tbl[k] = floor(v / 2)
		end
	end
end

-- the school a spell's hits of this kind ("dmg" or "heal") most often had
local function learnedSchool(spellID, kind)
	local stats = learned()[spellID]
	local votes = stats and stats[kind]
	if not votes then return end
	local best, bestCount
	for mask, count in pairs(votes) do
		if not bestCount or count > bestCount then
			best, bestCount = mask, count
		end
	end
	return best
end

local function voteSchool(spellID, kind, schoolMask)
	local stats = getStats(spellID)
	local votes = stats[kind] or {}
	stats[kind] = votes
	votes[schoolMask] = (votes[schoolMask] or 0) + 1
	if votes[schoolMask] > MAX_COUNT then
		halve(votes)
	end
end

-- a spell is trusted with its own records when enough of its casts hit something
local function isConfirmed(spellID)
	local stats = learned()[spellID]
	return stats and stats.casts >= CONFIRM_CASTS and stats.hits / stats.casts >= CONFIRM_RATE
end

-- count a cast once it can no longer hit
local function closeCast(cast)
	local stats = getStats(cast.spellID)
	stats.casts = stats.casts + 1
	if cast.used then
		stats.hits = stats.hits + 1
	end
	if stats.casts > MAX_COUNT then
		halve(stats)
	end
end

local function pruneCasts(now)
	local window = min(addon.db.profile.unitCombatSpellWindow or 2.5, MAX_WINDOW)
	while recentCasts[1] and (recentCasts[1].used or now - recentCasts[1].time > window) do
		closeCast(tremove(recentCasts, 1))
	end
	-- used casts further down the list are closed when they reach the front
end

-- true if the client says the spell can be used on enemies (dmg) or friends (heal); unknown counts as yes
local function spellFits(spellID, kind)
	local name = GetSpellName(spellID)
	local isHarmful = C_Spell.IsSpellHarmful or (name and IsHarmfulSpell and function() return IsHarmfulSpell(name) end)
	local isHelpful = C_Spell.IsSpellHelpful or (name and IsHelpfulSpell and function() return IsHelpfulSpell(name) end)
	local okHarm, harmful = pcall(isHarmful or nop, spellID)
	local okHelp, helpful = pcall(isHelpful or nop, spellID)
	harmful = okHarm and readable(harmful) or nil
	helpful = okHelp and readable(helpful) or nil
	if harmful == nil and helpful == nil then
		return true
	end
	if kind == "heal" then
		return helpful and true or false
	end
	return harmful and true or false
end

local function addCast(spellID, now)
	if spellID == AUTO_ATTACK_ID then return end
	if channelCast and channelCast.spellID == spellID then return end
	pruneCasts(now)
	recentCasts[#recentCasts + 1] = {
		spellID = spellID,
		time = now,
		dmg = spellFits(spellID, "dmg"),
		heal = spellFits(spellID, "heal"),
	}
end

-- learned average seconds from cast to hit (travel time)
local function learnDelay(spellID, age)
	local stats = getStats(spellID)
	stats.delay = stats.delay and (stats.delay * 0.75 + age * 0.25) or age
end

-- how badly a cast fits a hit 'age' seconds after it: closest to the learned delay wins,
-- spells without a learned delay come after those, oldest first
local function castScore(cast, age)
	local stats = learned()[cast.spellID]
	if stats and stats.delay then
		return abs(age - stats.delay)
	end
	return MAX_WINDOW + (MAX_WINDOW - age)
end

-- find the cast that most likely caused this hit; returns spellID, periodic, seconds since the cast
local function matchHit(kind, schoolMask, now)
	pruneCasts(now)
	local maxAge = (kind == "dmg" and schoolMask == 1 and meleeActive) and MELEE_WINDOW or MAX_WINDOW
	local exact, exactScore, unknown
	for i, cast in ipairs(recentCasts) do
		local age = now - cast.time
		if not cast.used and cast[kind] and age <= maxAge then
			local school = learnedSchool(cast.spellID, kind)
			if school == schoolMask then
				local score = castScore(cast, age)
				if not exact or score < exactScore then
					exact, exactScore = cast, score
				end
			elseif school == nil and not unknown then
				unknown = cast
			end
		end
	end
	local cast = exact or unknown
	if cast then
		local age = now - cast.time
		cast.used = true
		voteSchool(cast.spellID, kind, schoolMask)
		learnDelay(cast.spellID, age)
		pruneCasts(now)
		return cast.spellID, 1, age
	end
	-- channelled spells hit several times while the channel lasts
	if channelCast and channelCast[kind] then
		local school = learnedSchool(channelCast.spellID, kind)
		if school == nil or school == schoolMask then
			channelCast.used = true
			voteSchool(channelCast.spellID, kind, schoolMask)
			return channelCast.spellID, 2, now - channelCast.time
		end
	end
end

-- a miss, dodge etc. still means a cast reached your target
local function consumeMiss(schoolMask)
	if type(schoolMask) ~= "number" or not isAttacking() then return end
	matchHit("dmg", schoolMask, GetTime())
end

function module:PrintLearnedSpells()
	local list = {}
	for spellID, stats in pairs(learned()) do
		list[#list + 1] = spellID
	end
	if #list == 0 then
		addon:Message("No spells learned yet. Turn on per-spell records and cast some spells at a target.")
		return
	end
	sort(list, function(a, b) return (GetSpellName(a) or "") < (GetSpellName(b) or "") end)
	for _, spellID in ipairs(list) do
		local stats = learned()[spellID]
		local dmgSchool, healSchool = learnedSchool(spellID, "dmg"), learnedSchool(spellID, "heal")
		addon:Message(format("%s (%d): %d of %d casts hit, %s%s%s", GetSpellName(spellID) or "?", spellID, stats.hits, stats.casts,
			isConfirmed(spellID) and "|cff00ff00own records|r" or "|cffffff00not confirmed yet|r",
			dmgSchool and ", damage: "..addon:GetSchoolName(dmgSchool) or "",
			healSchool and ", healing: "..addon:GetSchoolName(healSchool) or ""))
	end
end

function module:ForgetLearnedSpells()
	wipe(learned())
	wipe(recentCasts)
	channelCast = nil
	addon:Message("Forgot what per-spell records had learned about your spells. Your records are kept.")
end

-- options page; only used while the combat log is closed
do
	local config = addon.config:AddSubCategory(L["Per-spell records"], true)
	config:SetDescription(L["When the combat log is closed to addons (see /cl status), the game doesn't say which spell hit. These options let Critline guess it from the spell you just cast. Guesses can be wrong. With the combat log, records are per spell anyway."])

	local function perSpellOff()
		return not addon.db.profile.unitCombatPerSpell
	end

	-- Libra doesn't pass useProfile on to sub-pages, so read and write the profile directly
	local function get(self)
		return addon.db.profile[self.key]
	end

	local function set(self, value)
		addon.db.profile[self.key] = value
	end

	config:CreateOptions({
		{
			type = "Section",
			text = L["Per-spell records"],
		},
		{
			type = "CheckButton",
			text = L["Guess per-spell records"],
			tooltip = L["Match each hit to the spell you cast just before it, and keep records for that spell. Physical hits while auto attack is on and no spell matches are recorded as Auto Attack. Hits that can't be matched are recorded per school.\n\nA spell gets its own records after a few casts, once Critline has seen that its casts hit. DoT ticks, procs, your pet's hits and several spells in flight at once can be credited to the wrong spell. Type /cl spells to see what has been learned."],
			key = "unitCombatPerSpell",
			get = get,
			set = set,
		},
		{
			type = "CheckButton",
			text = L["Keep school records too"],
			tooltip = L["Also record hits matched to a spell in their school (Physical, Fire, ...), like when this option is off. Disable to only see per-spell records for matched hits."],
			key = "unitCombatKeepSchool",
			get = get,
			set = set,
			disabled = perSpellOff,
		},
		{
			type = "Slider",
			text = L["Match window (seconds)"],
			tooltip = L["How long after a cast a hit can still be credited to it. Raise it for slow spells with long travel time, lower it if hits are credited to the wrong spell."],
			key = "unitCombatSpellWindow",
			get = get,
			set = set,
			min = 0.5,
			max = MAX_WINDOW,
			step = 0.5,
			padding = 4,
			disabled = perSpellOff,
		},
	})

	-- not every client's Slider has SetEnabled
	local slider = config:GetControlByKey("unitCombatSpellWindow")
	if slider and not slider.SetEnabled then
		function slider:SetEnabled(enabled)
			if enabled then self:Enable() else self:Disable() end
		end
	end
end

--------------------------------------------------------------------------------
-- Damage meter records
--
-- Since WoW: Forever 1.60.1 every UNIT_COMBAT value is secret in combat, and stays secret afterwards.
-- The game's damage meter (C_DamageMeter) can be read once combat ends, but only gives each spell's
-- total for the fight. When a spell was cast once in the fight, its total is that one hit, so it can be
-- recorded. Auto Attack counts when your target saw exactly one event besides your casts (one swing).
-- Only the amount is secret: the crit flag and school of each hit on your target can be read, so a hit is
-- stored as a crit or a normal hit when the fight's hits of that spell's school agree, and skipped otherwise.
--------------------------------------------------------------------------------

-- casts this long before combat starts still belong to the fight (the opener)
local OPENER_WINDOW = 3
-- give up waiting for the damage meter to open after this many seconds
local MAX_WAIT = 20

-- an instant spell's hit reaches your target this soon after the cast (it may also come just before it)
local CAST_HIT_EARLY, CAST_HIT_LATE = 0.1, MELEE_WINDOW

-- spells that only deal damage over time: their total is never one hit (any rank, matched by name)
local PERIODIC_ONLY_IDS = {
	1943, -- Rupture
	703, -- Garrote
	772, -- Rend
	12721, -- Deep Wounds
	1978, -- Serpent Sting
	172, -- Corruption
	980, -- Curse of Agony
	603, -- Curse of Doom
	18265, -- Siphon Life
	589, -- Shadow Word: Pain
	2944, -- Devouring Plague
	5570, -- Insect Swarm
}
local periodicOnlyNames

local function isPeriodicOnly(spellID)
	if not periodicOnlyNames then
		periodicOnlyNames = {}
		for _, id in ipairs(PERIODIC_ONLY_IDS) do
			local name = GetSpellName(id)
			if name then
				periodicOnlyNames[name] = true
			end
		end
	end
	local name = GetSpellName(spellID)
	return name and periodicOnlyNames[name] or false
end

local fight -- data for the current fight
local castLog = {} -- {time, spellID, target} for casts just before combat
-- events on your target just before combat: an opener can hit before PLAYER_REGEN_DISABLED fires
local targetLog = {}
local channelled = {} -- spells seen channelling this session; they hit more than once per cast
local waitTicker

local function combatRestricted()
	if InCombatLockdown() then
		return true
	end
	if C_RestrictedActions and Enum.AddOnRestrictionType then
		local ok, state = pcall(C_RestrictedActions.GetAddOnRestrictionState, Enum.AddOnRestrictionType.Combat)
		return ok and type(state) == "number" and state > 0
	end
	return false
end

-- readable facts about your target, or nil if the target can't be read
local function targetInfo()
	if not readable(UnitExists("target"), false) then return end
	return {
		name = readable(UnitName("target"), UNKNOWN) or UNKNOWN,
		guid = readable(UnitGUID("target")),
		level = readable(UnitLevel("target"), 0) or 0,
		isPlayer = readable(UnitIsPlayer("target"), false) and true or false,
		canAttack = readable(UnitCanAttack("player", "target"), false) and true or false,
		tapped = tappedByOthers(),
	}
end

local function noteCast(spellID)
	if AUTO_REPEAT_IDS[spellID] then return end
	local target = targetInfo()
	local now = GetTime()
	if fight then
		fight.casts[spellID] = (fight.casts[spellID] or 0) + 1
		fight.castTargets[spellID] = target
		fight.castTimes[spellID] = now
	else
		while castLog[1] and now - castLog[1].time > OPENER_WINDOW do
			tremove(castLog, 1)
		end
		castLog[#castLog + 1] = {time = now, spellID = spellID, target = target}
	end
end

-- add one event on your target to a fight's data
local function addTargetEvent(data, ev)
	if ev.secret then
		data.secret = true
	end
	if ev.unknown then
		data.events = data.events + 1
		data.hitsUnknown = true
		data.unknownTimes[#data.unknownTimes + 1] = ev.time
	elseif ev.hit then
		data.events = data.events + 1
		data.hits[#data.hits + 1] = ev.hit
	end
	data.lastTarget = ev.target or data.lastTarget
	if ev.grouped then
		data.grouped = true
	end
end

-- only the amount is secret on WoW: Forever 1.60.1; the action, crit flag and school can still be read
local function noteTargetEvent(secret, action, flagText, schoolMask)
	local now = GetTime()
	local ev = {time = now, secret = secret, target = targetInfo(), grouped = IsInGroup()}
	if isSecret(action) then
		ev.unknown = true
	elseif action == "WOUND" then
		-- misses, dodges and parries deal no damage and don't count
		if isSecret(flagText, schoolMask) then
			ev.unknown = true
		else
			ev.hit = {crit = flagText == "CRITICAL", school = schoolMask, time = now}
		end
	end
	if fight then
		addTargetEvent(fight, ev)
	else
		while targetLog[1] and now - targetLog[1].time > OPENER_WINDOW do
			tremove(targetLog, 1)
		end
		targetLog[#targetLog + 1] = ev
	end
end

local function dmLog(text)
	lastEvent, lastEventTime, lastResult = "damage meter", GetTime(), text
	addon:Debug("Damage meter: "..text)
	logResult()
end

-- store one hit read from the damage meter; returns a short result
local function storeMeterHit(spellID, amount, target, critical)
	local profile = addon.db.profile
	if critical == nil then
		return "can't tell if it was a crit, skipped"
	end
	if not addon.percharDB.profile.dmg then
		return "not recording damage"
	end
	if not target then
		return "no target info"
	end
	if not target.canAttack then
		return "target can't be attacked"
	end
	if target.tapped then
		return "target tagged by someone else"
	end
	if target.isPlayer and not profile.PvP then
		return "PvP damage is not registered"
	end
	if not target.isPlayer and not profile.PvE then
		return "PvE damage is not registered"
	end
	local isFiltered
	if addon.filters then
		local passed
		passed, isFiltered = addon.filters:TargetPassesFilters("dmg", spellID, target.guid, target.name, target.level)
		if not passed then
			return "skipped by filters"
		end
	end
	addon:StoreRecord("dmg", spellID, 1, amount, critical, target.name, target.level, target.isPlayer, isFiltered)
	return critical and "recorded as crit" or "recorded"
end

-- was this spell's one hit a crit? true or false, or nil if the fight's hits don't tell
-- Hits are told apart by school: Auto Attack is physical, other spells use the school learned for them.
local function hitWasCrit(data, spellID)
	if data.hitsUnknown then return end
	local school = AUTO_REPEAT_IDS[spellID] and 1 or learnedSchool(spellID, "dmg")
	local crit
	for _, hit in ipairs(data.hits) do
		if not school or hit.school == school then
			if crit == nil then
				crit = hit.crit
			elseif crit ~= hit.crit then
				return
			end
		end
	end
	return crit
end

-- the spell takes time to cast, so it may fly to the target and land later than an instant hit
local function hasCastTime(spellID)
	local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
	local castTime = ok and type(info) == "table" and readable(info.castTime)
	return type(castTime) == "number" and castTime > 0
end

-- was the hit that landed when this spell was cast a crit? true or false, or nil if that can't be told
-- An instant spell hits right as it is cast, while your swings keep their own rhythm, so the hit at that
-- moment is the spell's. Should a swing land at the same moment, the two must agree on the crit.
local function castHitCrit(data, spellID)
	local castTime = data.castTimes[spellID]
	if not castTime then return end
	local school = AUTO_REPEAT_IDS[spellID] and 1 or learnedSchool(spellID, "dmg")
	-- a spell in flight would land later; without its school, a swing at the cast could be taken for it
	if not school and hasCastTime(spellID) then return end
	local from, to = castTime - CAST_HIT_EARLY, castTime + CAST_HIT_LATE
	for _, t in ipairs(data.unknownTimes) do
		if t >= from and t <= to then return end
	end
	local crit
	for _, hit in ipairs(data.hits) do
		if hit.time >= from and hit.time <= to and (not school or hit.school == school) then
			if crit == nil then
				crit = hit.crit
			elseif crit ~= hit.crit then
				return
			end
		end
	end
	return crit
end

-- learn a spell's school from a fight where it was the only thing that hit your target
local function learnMeterSchool(data, totals)
	if data.hitsUnknown or #data.hits == 0 then return end
	local onlySpell
	for spellID in pairs(totals) do
		if onlySpell or AUTO_REPEAT_IDS[spellID] then return end
		onlySpell = spellID
	end
	if not onlySpell or data.casts[onlySpell] ~= #data.hits then return end
	local school = data.hits[1].school
	for _, hit in ipairs(data.hits) do
		if hit.school ~= school then return end
	end
	if learnedSchool(onlySpell, "dmg") ~= school then
		addon:Debug(format("Damage meter: learned that %s is school %s.", GetSpellName(onlySpell) or onlySpell, tostring(school)))
	end
	voteSchool(onlySpell, "dmg", school)
end

local function readMeter(data)
	local ok, source = pcall(C_DamageMeter.GetCombatSessionSourceFromType, Enum.DamageMeterSessionType.Current, Enum.DamageMeterType.DamageDone, UnitGUID("player"))
	if not ok or type(source) ~= "table" or isSecret(source.combatSpells) or type(source.combatSpells) ~= "table" then
		dmLog("could not read the damage meter")
		return
	end
	local spells = source.combatSpells
	local totals = {}
	for i = 1, #spells do
		local spell = spells[i]
		local spellID, total, creature = spell.spellID, spell.totalAmount, spell.creatureName
		if isSecret(spellID, total, creature) then
			dmLog("damage meter values are still secret")
			return
		end
		-- your pet's spells carry its name
		if type(spellID) == "number" and type(total) == "number" and total > 0 and (creature == nil or creature == "") then
			totals[spellID] = (totals[spellID] or 0) + total
		end
	end

	-- only casts that dealt damage; buffs make no event on your target, and a missed cast makes the swing count
	-- too high, which only means Auto Attack is skipped
	local castCount = 0
	for spellID, count in pairs(data.casts) do
		if totals[spellID] then
			castCount = castCount + count
		end
	end
	local swings = data.events - castCount
	learnMeterSchool(data, totals)
	local results = {}
	local function add(spellID, text)
		results[#results + 1] = format("%s %s", GetSpellName(spellID) or tostring(spellID), text)
	end

	-- without auto attack every event on your target must be one of your casts; more means DoT ticks or procs
	local autoSpells = 0
	for spellID in pairs(AUTO_REPEAT_IDS) do
		if totals[spellID] then
			autoSpells = autoSpells + 1
		end
	end
	if autoSpells == 0 and swings > 0 then
		dmLog(format("%d events on target but %d casts, nothing recorded (DoT or proc?)", data.events, castCount))
		return
	end

	for spellID, total in pairs(totals) do
		if AUTO_REPEAT_IDS[spellID] then
			if swings == 1 and autoSpells == 1 then
				add(spellID, format("%d: %s", total, storeMeterHit(spellID, total, data.lastTarget, hitWasCrit(data, spellID))))
			else
				add(spellID, format("%d over ~%d swings, skipped", total, swings))
			end
		elseif channelled[spellID] then
			add(spellID, format("%d, channelled, skipped", total))
		elseif isPeriodicOnly(spellID) then
			add(spellID, format("%d, damage over time, skipped", total))
		elseif data.casts[spellID] == 1 then
			-- the hit at the moment of the cast tells; else all hits of the spell's school must agree
			local critical, how = castHitCrit(data, spellID), " (hit at the cast)"
			if critical == nil then
				critical, how = hitWasCrit(data, spellID), ""
			end
			local result = storeMeterHit(spellID, total, data.castTargets[spellID] or data.lastTarget, critical)
			add(spellID, format("%d: %s%s", total, result, critical ~= nil and result:find("^recorded") and how or ""))
		elseif data.casts[spellID] then
			add(spellID, format("%d over %d casts, skipped", total, data.casts[spellID]))
		else
			add(spellID, format("%d without a cast (proc or DoT), skipped", total))
		end
	end
	sort(results)
	dmLog(#results > 0 and table.concat(results, "; ") or "no damage in the damage meter")
end

local function endFight()
	local data = fight
	fight = nil
	if not (data and data.secret and C_DamageMeter) then return end
	if data.grouped and addon.db.profile.unitCombatSoloOnly then
		dmLog("in a group and 'Only record while solo' is enabled")
		return
	end
	local waited = 0
	local function try()
		if combatRestricted() and waited < MAX_WAIT then
			return false
		end
		readMeter(data)
		return true
	end
	if try() then return end
	waitTicker = C_Timer.NewTicker(1, function(ticker)
		waited = waited + 1
		if try() then
			ticker:Cancel()
			waitTicker = nil
		end
	end)
end

function module:PLAYER_REGEN_DISABLED()
	if waitTicker then
		waitTicker:Cancel()
		waitTicker = nil
	end
	fight = {casts = {}, castTargets = {}, castTimes = {}, events = 0, hits = {}, unknownTimes = {}}
	local now = GetTime()
	for _, cast in ipairs(castLog) do
		if now - cast.time <= OPENER_WINDOW then
			fight.casts[cast.spellID] = (fight.casts[cast.spellID] or 0) + 1
			fight.castTargets[cast.spellID] = cast.target
			fight.castTimes[cast.spellID] = cast.time
		end
	end
	wipe(castLog)
	for _, ev in ipairs(targetLog) do
		if now - ev.time <= OPENER_WINDOW then
			addTargetEvent(fight, ev)
		end
	end
	wipe(targetLog)
end

function module:PLAYER_REGEN_ENABLED()
	endFight()
end

function module:Enable()
	addon:DiagStep("UnitCombat enabled")
	self:RegisterUnitEvent("UNIT_COMBAT", "target", "player")
	self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
	self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player")
	self:RegisterEvent("PLAYER_ENTER_COMBAT")
	self:RegisterEvent("PLAYER_LEAVE_COMBAT")
	self:RegisterEvent("START_AUTOREPEAT_SPELL")
	self:RegisterEvent("STOP_AUTOREPEAT_SPELL")
	if C_DamageMeter then
		self:RegisterEvent("PLAYER_REGEN_DISABLED")
		self:RegisterEvent("PLAYER_REGEN_ENABLED")
	end
end

function module:PrintStatus()
	addon:Message(format("UNIT_COMBAT registered: %s; auto attack: %s, auto repeat: %s, cast in last %ds: %s",
		tostring(self:IsEventRegistered("UNIT_COMBAT")), tostring(meleeActive), tostring(autoRepeatActive), ACTION_WINDOW, tostring(castRecently())))
	local learnedCount, confirmedCount = 0, 0
	for spellID in pairs(learned()) do
		learnedCount = learnedCount + 1
		if isConfirmed(spellID) then
			confirmedCount = confirmedCount + 1
		end
	end
	addon:Message(format("Per-spell records: %s (window %.1fs, keep school records: %s); %d spells seen, %d with own records (/cl spells)",
		tostring(perSpellEnabled()), addon.db.profile.unitCombatSpellWindow or 0, tostring(addon.db.profile.unitCombatKeepSchool), learnedCount, confirmedCount))
	if lastEvent then
		addon:Message(format("Last hit event %ds ago: %s; %s", floor(GetTime() - lastEventTime), lastEvent, lastResult or "?"))
	else
		addon:Message("No hit events seen since login.")
	end
end

local function onError(err)
	err = tostring(err).."\n"..debugstack(2)
	if CritlineDiag then
		local errors = CritlineDiag.errors
		if #errors < 20 then
			errors[#errors + 1] = err
		end
	end
	return err
end

module:SetScript("OnEvent", function(self, event, ...)
	local ok, err = xpcall(self[event], onError, self, ...)
	if not ok then
		geterrorhandler()(err)
	end
end)

function module:UNIT_SPELLCAST_SUCCEEDED(unit, castGUID, spellID)
	if type(spellID) == "number" and not isSecret(spellID) then
		noteCast(spellID)
	end
	lastCastTime = GetTime()
	if perSpellEnabled() and type(spellID) == "number" and not isSecret(spellID) then
		addCast(spellID, lastCastTime)
	end
end

function module:UNIT_SPELLCAST_CHANNEL_START(unit, castGUID, spellID)
	lastCastTime = GetTime()
	if type(spellID) == "number" and not isSecret(spellID) then
		channelled[spellID] = true
	end
	if not perSpellEnabled() or type(spellID) ~= "number" or isSecret(spellID) then return end
	-- the channel's own SUCCEEDED event must not count as a separate cast
	for i = #recentCasts, 1, -1 do
		if recentCasts[i].spellID == spellID and not recentCasts[i].used then
			tremove(recentCasts, i)
		end
	end
	if channelCast then
		closeCast(channelCast)
	end
	channelCast = {
		spellID = spellID,
		time = lastCastTime,
		dmg = spellFits(spellID, "dmg"),
		heal = spellFits(spellID, "heal"),
	}
end

function module:UNIT_SPELLCAST_CHANNEL_STOP()
	-- the last tick may land just after the channel ends
	lastCastTime = GetTime()
	if channelCast then
		local cast = channelCast
		C_Timer.After(0.5, function()
			if channelCast == cast then
				closeCast(cast)
				channelCast = nil
			end
		end)
	end
end

function module:PLAYER_ENTER_COMBAT()
	meleeActive = true
end

function module:PLAYER_LEAVE_COMBAT()
	meleeActive = false
end

function module:START_AUTOREPEAT_SPELL()
	autoRepeatActive = true
end

function module:STOP_AUTOREPEAT_SPELL()
	autoRepeatActive = false
end

function module:UNIT_COMBAT(unit, action, flagText, amount, schoolMask)
	local secret = isSecret(action, flagText, amount, schoolMask)
	if unit == "target" then
		noteTargetEvent(secret, action, flagText, schoolMask)
	end
	if secret then
		-- not logged per hit: it would push the damage meter results out of CritlineDiag.log
		lastEvent, lastEventTime, lastResult = unit.." (secret values)", GetTime(), "skipped: Combat values are secret"
		if not secretNoticeShown then
			secretNoticeShown = true
			addon:Message(L["This game client hides hit amounts from addons. Critline reads the damage meter after each fight instead and records a spell when it hit only once in the fight."])
		end
		return
	end

	local isHeal = action == "HEAL"

	if unit == "player" then
		if action == "WOUND" then
			lastHitTakenTime = GetTime()
			return
		end
		-- heals on yourself count; damage you take does not
		if not isHeal then
			return
		end
	elseif action ~= "WOUND" and not isHeal then
		if perSpellEnabled() then
			consumeMiss(schoolMask)
		end
		return
	end

	lastEvent = format("%s %s %s %s school %s", unit, tostring(action), tostring(amount), tostring(flagText), tostring(schoolMask))
	lastEventTime = GetTime()
	lastResult = nil

	if type(amount) ~= "number" or amount <= 0 then
		skip("No amount")
		return
	end

	local profile = addon.db.profile
	local critical = flagText == "CRITICAL"
	local tree = isHeal and "heal" or "dmg"

	-- in a group the hit may come from someone else
	if profile.unitCombatSoloOnly and IsInGroup() then
		skip("In a group and 'Only record while solo' is enabled")
		return
	end

	local canAttack = readable(UnitCanAttack("player", unit), false)

	if isHeal then
		if not castRecently() then
			skip("Heal without a recent cast")
			return
		end
		if canAttack then
			skip("Healing a hostile target")
			return
		end
	else
		if not canAttack then
			skip("Target can't be attacked")
			return
		end
		if tappedByOthers() then
			skip("Target is tagged by someone else")
			return
		end
		-- while you attack, your pet's hits can't be told apart from yours and count as yours;
		-- while only your pet attacks your target, the hit is the pet's
		if not isAttacking() then
			if not petAttacking() then
				skip("Neither you nor your pet is attacking")
				return
			end
			tree = "pet"
		end
	end

	-- best guess which spell this was (not for your pet: its casts aren't seen)
	local guessedID, periodic, castAge
	if profile.unitCombatPerSpell and tree ~= "pet" then
		guessedID, periodic, castAge = matchHit(tree, schoolMask, GetTime())
	end

	if not isHeal then
		if not guessedID and profile.unitCombatIgnoreReactive and schoolMask ~= 1 and not critical and GetTime() - lastHitTakenTime <= REACTIVE_WINDOW then
			skip("Reactive damage")
			return
		end
	end

	if not addon.percharDB.profile[tree] then
		skip(format("Not recording %s", tree))
		return
	end

	local destName = readable(UnitName(unit), UNKNOWN) or UNKNOWN
	local destGUID = readable(UnitGUID(unit))
	local targetLevel = readable(UnitLevel(unit), 0) or 0
	local isPvPTarget = readable(UnitIsPlayer(unit), false) and unit ~= "player"

	if not (isPvPTarget or profile.PvE or isHeal) then
		skip(format("%s is an NPC and PvE damage is not registered", destName))
		return
	end

	if isPvPTarget and not (profile.PvP or isHeal) then
		skip(format("%s is a player and PvP damage is not registered", destName))
		return
	end

	local schoolID = -schoolMask

	-- the spell record, if a confirmed spell was matched (or Auto Attack for an unmatched melee swing)
	local spellID, how
	if profile.unitCombatPerSpell and tree == "dmg" and not guessedID and schoolMask == 1 and meleeActive then
		spellID, periodic, how = AUTO_ATTACK_ID, 1, "auto attack is on and no spell matched"
	elseif guessedID then
		if isConfirmed(guessedID) then
			spellID = guessedID
			how = format("cast %.1fs ago%s", castAge, periodic == 2 and ", channel tick" or "")
		else
			addon:Debug(format("Hit matched to %s (cast %.1fs ago), not confirmed yet; recorded per school.", GetSpellName(guessedID) or guessedID, castAge))
		end
	elseif profile.unitCombatPerSpell and tree ~= "pet" then
		addon:Debug(format("Hit %d (%s) matched no spell; recorded per school.", amount, addon:GetSchoolName(schoolMask)))
	end

	local results = {}

	local function store(id, periodic)
		local isFiltered
		if addon.filters then
			local passed
			passed, isFiltered = addon.filters:TargetPassesFilters(tree, id, destGUID, destName, targetLevel)
			if not passed then
				results[#results + 1] = format("skipped by filters (target level %s, level filter %s)", tostring(targetLevel), tostring(addon.filters.profile.levelFilter))
				return
			end
		end
		addon:StoreRecord(tree, id, periodic, amount, critical, destName, targetLevel, isPvPTarget, isFiltered)
		results[#results + 1] = format("recorded in %s as %s%s", tree, addon:GetSpellName(id) or tostring(id), isFiltered and " (filtered spell)" or "")
	end

	if spellID then
		addon:Debug(format("Hit %d credited to %s (%s).", amount, GetSpellName(spellID) or spellID, how))
		store(spellID, periodic)
	end
	if not spellID or profile.unitCombatKeepSchool then
		store(schoolID, 1)
	end

	lastResult = table.concat(results, "; ")
	logResult()
end
-- diagnostics: this file loaded to the end
do
	local ns = select(2, ...)
	ns.loadedFiles = ns.loadedFiles or {}
	ns.loadedFiles[#ns.loadedFiles + 1] = "UnitCombat"
end
