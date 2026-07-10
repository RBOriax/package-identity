--[[
	IdentityProvider.lua

	Central API for the Identity package. Every system that touches identity
	data -- profession scripts, EXP modules, and external packages such as
	Trade or Admin tools -- MUST require this module and go through its
	methods. Nothing else may read or mutate identity data directly.

	The implementation lives in the focused modules under ./internal:
	  Professions  registry, EXP requirements, level-up math
	  Sessions     per-player state, record lookup, save hooks
	  Loadout      physical backpack, holding folders, humanoid stats
	  ClientSync   read-only stat snapshots and the client remote surface
	  Util         generic helpers
	This module is the single public facade that orchestrates them.

	Zero-trust rules enforced here:
	* Server-only: requiring this module on a client raises an error.
	* Every public method validates its arguments before touching state.
	* Clients only ever receive read-only deep copies of their own stats.
]]

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

assert(RunService:IsServer(), "IdentityProvider is server-only; it must never run on a client")

local internal = script.Parent:WaitForChild("internal")
local ClientSync = require(internal:WaitForChild("ClientSync"))
local Loadout = require(internal:WaitForChild("Loadout"))
local Professions = require(internal:WaitForChild("Professions"))
local Sessions = require(internal:WaitForChild("Sessions"))
local Util = require(internal:WaitForChild("Util"))

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants"))

local BASE_KEY = Sessions.BASE_KEY
local rng = Random.new()

local IdentityProvider = {}

-- Signals ---------------------------------------------------------------------

local identityEquippedEvent = Instance.new("BindableEvent")
local identityUnequippedEvent = Instance.new("BindableEvent")

-- Fired with (player, uuid, classType) after an identity becomes active.
IdentityProvider.IdentityEquipped = identityEquippedEvent.Event
-- Fired with (player, uuid, classType) after an identity stops being active.
IdentityProvider.IdentityUnequipped = identityUnequippedEvent.Event

-- Backpack switching -------------------------------------------------------------

local function switchTo(player, session, targetKey)
	-- 1. Persist the currently live backpack into its identity record.
	Loadout.store(player, session)
	-- 2. Update the active pointer (nil means the base profession is active).
	session.data.ActiveIdentityUUID = if targetKey ~= BASE_KEY then targetKey else nil
	-- 3. Clear whatever physically remains.
	Loadout.clear(player)
	-- 4. Load the target identity's isolated backpack.
	session.liveKey = targetKey
	Loadout.restore(player, session, targetKey)
	-- 5. Apply the target profession's stats to the Humanoid.
	Loadout.applyStatsForKey(player, session, targetKey)
end

-- Public API: profession registry ------------------------------------------------------

--[[
	Registers a profession configuration. Every file in src/server/profession
	MUST call this. Config fields:
	  MaxLevel          number (required) -- hard level cap, respected by AddExp
	  ExpPerLevel       number            -- flat EXP requirement per level
	  GetExpRequirement function(level)   -- dynamic requirement; overrides ExpPerLevel
	  Stats             table             -- Humanoid properties applied on equip
]]
function IdentityProvider:RegisterProfession(name, config)
	return Professions.register(name, config)
end

function IdentityProvider:GetProfessionConfig(name)
	local config = Professions.get(name)
	return if config then Util.deepCopy(config) else nil
end

function IdentityProvider:GetRegisteredProfessions()
	return Professions.names()
end

-- Public API: core methods ---------------------------------------------------------------

--[[
	Creates a new identity item and stores its UUID in the base "player"
	profession's inventory. Overloads (professionArg):
	  nil                -> random pick across ALL registered professions
	  "Walker"           -> that specific profession
	  { "A", "B", ... }  -> random pick strictly from the provided list
	Pass uuid = nil to have one generated. Returns the UUID, or nil on failure.
]]
function IdentityProvider:AwardItem(player, uuid, professionArg)
	local session = Sessions.getOrWarn(player, "AwardItem")
	if not session then
		return nil
	end

	if uuid ~= nil and (type(uuid) ~= "string" or uuid == "") then
		warn("[IdentityProvider] AwardItem: uuid must be nil or a non-empty string")
		return nil
	end
	uuid = uuid or HttpService:GenerateGUID(false)
	if session.data.IdentityData[uuid] then
		warn(("[IdentityProvider] AwardItem: %s already owns identity %s"):format(player.Name, uuid))
		return nil
	end

	local pool = {}
	local argType = typeof(professionArg)
	if argType == "nil" then
		for _, name in ipairs(Professions.names()) do
			if name ~= Constants.BASE_PROFESSION_NAME then
				table.insert(pool, name)
			end
		end
	elseif argType == "string" then
		if Professions.get(professionArg) and professionArg ~= Constants.BASE_PROFESSION_NAME then
			table.insert(pool, professionArg)
		else
			warn(("[IdentityProvider] AwardItem: %q is not a registered awardable profession"):format(professionArg))
			return nil
		end
	elseif argType == "table" then
		for _, name in ipairs(professionArg) do
			if type(name) == "string" and Professions.get(name) and name ~= Constants.BASE_PROFESSION_NAME then
				table.insert(pool, name)
			end
		end
	else
		warn("[IdentityProvider] AwardItem: professionArg must be nil, a string, or a table of strings")
		return nil
	end

	if #pool == 0 then
		warn("[IdentityProvider] AwardItem: no registered profession matched the request")
		return nil
	end
	table.sort(pool)
	local classType = pool[rng:NextInteger(1, #pool)]

	session.data.IdentityData[uuid] = {
		ClassType = classType,
		Level = 1,
		Exp = 0,
		Backpack = {},
	}
	table.insert(session.data.BaseProfession.Inventory, uuid)
	return uuid
end

-- Returns a read-only snapshot of the player's ACTIVE profession stats.
function IdentityProvider:GetStats(player)
	local session = Sessions.getOrWarn(player, "GetStats")
	if not session then
		return nil
	end
	return ClientSync.buildStats(session)
end

--[[
	Equips an owned identity:
	  1. saves the live physical Backpack into the currently active identity,
	  2. updates ActiveIdentityUUID,
	  3. clears the physical Backpack,
	  4. loads the target identity's isolated Backpack,
	  5. applies the new class stats to the Humanoid.
]]
function IdentityProvider:Equip(player, uuid)
	local session = Sessions.getOrWarn(player, "Equip")
	if not session then
		return false
	end
	if type(uuid) ~= "string" or uuid == "" then
		warn("[IdentityProvider] Equip requires an identity UUID; use Unequip to return to the base profession")
		return false
	end

	local identity = session.data.IdentityData[uuid]
	if not identity then
		warn(("[IdentityProvider] Equip: %s does not own identity %s"):format(player.Name, uuid))
		return false
	end

	if session.liveKey == uuid then
		session.data.ActiveIdentityUUID = uuid
		return true -- already equipped
	end

	local previousKey = session.liveKey
	local _, previousName = Sessions.getRecordForKey(session, previousKey)

	switchTo(player, session, uuid)

	if previousKey ~= BASE_KEY and previousName then
		identityUnequippedEvent:Fire(player, previousKey, previousName)
	end
	identityEquippedEvent:Fire(player, uuid, identity.ClassType)
	ClientSync.push(player)
	return true
end

-- Returns to the base "player" profession (the reverse of Equip).
function IdentityProvider:Unequip(player)
	local session = Sessions.getOrWarn(player, "Unequip")
	if not session then
		return false
	end

	local previousKey = session.liveKey
	if previousKey == BASE_KEY then
		session.data.ActiveIdentityUUID = nil
		return true -- already on the base profession
	end
	local _, previousName = Sessions.getRecordForKey(session, previousKey)

	switchTo(player, session, BASE_KEY)

	identityUnequippedEvent:Fire(player, previousKey, previousName)
	ClientSync.push(player)
	return true
end

-- Adds EXP to a specific identity, respecting its profession's MaxLevel.
-- Returns (changed, newLevel).
function IdentityProvider:AddExp(player, uuid, amount)
	local session = Sessions.getOrWarn(player, "AddExp")
	if not session then
		return false
	end
	if type(uuid) ~= "string" then
		warn("[IdentityProvider] AddExp requires an identity UUID")
		return false
	end
	local identity = session.data.IdentityData[uuid]
	if not identity then
		warn(("[IdentityProvider] AddExp: %s does not own identity %s"):format(player.Name, uuid))
		return false
	end

	local changed = Professions.grantExp(identity, Professions.getOrFallback(identity.ClassType), amount)
	if changed and session.data.ActiveIdentityUUID == uuid then
		ClientSync.push(player)
	end
	return changed, identity.Level
end

-- Adds EXP to the base "player" profession. Returns (changed, newLevel).
function IdentityProvider:AddBaseExp(player, amount)
	local session = Sessions.getOrWarn(player, "AddBaseExp")
	if not session then
		return false
	end
	local base = session.data.BaseProfession
	local changed = Professions.grantExp(base, Professions.getOrFallback(Constants.BASE_PROFESSION_NAME), amount)
	if changed and session.data.ActiveIdentityUUID == nil then
		ClientSync.push(player)
	end
	return changed, base.Level
end

-- Public API: external package integrations (Trade / Admin) ------------------------------

-- Returns a deep copy of one identity's data, or nil when it does not exist.
function IdentityProvider:GetIdentityData(player, uuid)
	local session = Sessions.getOrWarn(player, "GetIdentityData")
	if not session then
		return nil
	end
	if type(uuid) ~= "string" then
		return nil
	end
	local identity = session.data.IdentityData[uuid]
	return if identity then Util.deepCopy(identity) else nil
end

--[[
	Safely removes an identity from the player's inventory and data table,
	unequipping it first when it is active. Returns a deep copy of the removed
	data (hand it to AddIdentityData on the receiving player when trading),
	or nil when nothing was removed.
]]
function IdentityProvider:RemoveIdentityData(player, uuid)
	local session = Sessions.getOrWarn(player, "RemoveIdentityData")
	if not session then
		return nil
	end
	if type(uuid) ~= "string" then
		return nil
	end
	local identity = session.data.IdentityData[uuid]
	if not identity then
		return nil
	end

	if session.data.ActiveIdentityUUID == uuid or session.liveKey == uuid then
		self:Unequip(player)
	end

	local removed = Util.deepCopy(identity)
	session.data.IdentityData[uuid] = nil

	local inventory = session.data.BaseProfession.Inventory
	for index = #inventory, 1, -1 do
		if inventory[index] == uuid then
			table.remove(inventory, index)
		end
	end

	Loadout.destroyHolding(player, uuid)
	return removed
end

--[[
	Injects existing identity data (from a Trade or Admin package) into the
	player. The data is sanitized against the schema before being stored.
	Returns true on success.
]]
function IdentityProvider:AddIdentityData(player, uuid, data)
	local session = Sessions.getOrWarn(player, "AddIdentityData")
	if not session then
		return false
	end
	if type(uuid) ~= "string" or uuid == "" then
		warn("[IdentityProvider] AddIdentityData requires a non-empty uuid string")
		return false
	end
	if session.data.IdentityData[uuid] then
		warn(("[IdentityProvider] AddIdentityData: %s already owns identity %s"):format(player.Name, uuid))
		return false
	end
	if type(data) ~= "table" or type(data.ClassType) ~= "string" or data.ClassType == "" then
		warn("[IdentityProvider] AddIdentityData requires a data table with a ClassType string")
		return false
	end
	if data.ClassType == Constants.BASE_PROFESSION_NAME then
		warn("[IdentityProvider] AddIdentityData: the base profession cannot exist as an identity item")
		return false
	end

	local config = Professions.getOrFallback(data.ClassType)
	local backpack, seen = {}, {}
	if type(data.Backpack) == "table" then
		for _, name in ipairs(data.Backpack) do
			if type(name) == "string" and name ~= "" and not seen[name] then
				seen[name] = true
				table.insert(backpack, name)
			end
		end
	end

	session.data.IdentityData[uuid] = {
		ClassType = data.ClassType,
		Level = math.clamp(math.floor(tonumber(data.Level) or 1), 1, config.MaxLevel),
		Exp = math.max(math.floor(tonumber(data.Exp) or 0), 0),
		Backpack = backpack,
	}
	table.insert(session.data.BaseProfession.Inventory, uuid)
	return true
end

-- Public API: security & access control ---------------------------------------------------

--[[
	Checks the player's ACTIVE profession ("player" when nothing is equipped)
	against an optional whitelist and blacklist (arrays of profession names).
	The blacklist always wins over the whitelist. Returns a boolean.
]]
function IdentityProvider:IsProfessionAllowed(player, whitelist, blacklist)
	local session = Sessions.getOrWarn(player, "IsProfessionAllowed")
	if not session then
		return false -- zero-trust: no loaded data means no access
	end
	local active = Sessions.getActiveProfessionName(session)

	if type(blacklist) == "table" then
		for _, name in ipairs(blacklist) do
			if name == active then
				return false
			end
		end
	end
	if type(whitelist) == "table" then
		for _, name in ipairs(whitelist) do
			if name == active then
				return true
			end
		end
		return false
	end
	return true
end

-- Public API: session lifecycle (used only by PlayerSession.server.lua) --------------------

--[[
	Seeds the in-memory session from freshly loaded DataStore data and takes
	over the player's physical Backpack. The base profession's backpack is
	restored immediately; the session script then resumes any saved
	ActiveIdentityUUID by calling Equip.
]]
function IdentityProvider:InitSession(player, data)
	assert(Util.isPlayer(player), "InitSession requires a Player")
	assert(type(data) == "table", "InitSession requires the loaded data table")
	if Sessions.get(player) then
		warn(("[IdentityProvider] %s already has an active session"):format(player.Name))
		return
	end

	-- Drop a saved pointer to an identity that no longer exists.
	local savedUuid = data.ActiveIdentityUUID
	if savedUuid ~= nil and data.IdentityData[savedUuid] == nil then
		warn(
			("[IdentityProvider] Discarding unknown ActiveIdentityUUID %s for %s"):format(
				tostring(savedUuid),
				player.Name
			)
		)
		data.ActiveIdentityUUID = nil
	end

	local session = Sessions.create(player, data)

	table.insert(
		session.connections,
		player.CharacterAdded:Connect(function(character)
			Loadout.onCharacterSpawned(player, session, character)
		end)
	)
	if player.Character then
		Loadout.onCharacterSpawned(player, session, player.Character)
	end
	ClientSync.push(player)
end

--[[
	Registers a function(player) that runs synchronously right before a save
	snapshot is taken (autosave, quit, teleport, shutdown). Profession scripts
	use this to flush pending bulk updates such as passive EXP.
]]
function IdentityProvider:RegisterSaveHook(hook)
	Sessions.registerSaveHook(hook)
end

-- Returns a deep copy of the player's data, safe to hand to DataStore code.
function IdentityProvider:GetSaveData(player)
	local session = Sessions.getOrWarn(player, "GetSaveData")
	if not session then
		return nil
	end
	Sessions.runSaveHooks(player)
	Loadout.snapshotNames(player, session)
	return Util.deepCopy(session.data)
end

--[[
	Flushes save hooks, takes the final backpack snapshot, tears the session
	down and returns the data to be saved. Called by the session script on
	PlayerRemoving and on server shutdown.
]]
function IdentityProvider:EndSession(player)
	local session = Sessions.get(player)
	if not session then
		return nil
	end
	Sessions.runSaveHooks(player)
	Loadout.snapshotNames(player, session)

	Sessions.destroy(player)
	Loadout.destroyAll(player)
	return Util.deepCopy(session.data)
end

return IdentityProvider
