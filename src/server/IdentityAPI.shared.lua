--[[
	IdentityAPI.shared.lua

	Central API for the Identity package and its single public entry point. Every system that touches identity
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
	IdentityProvider.shared.lua is a thin forwarder that returns this module,
	so older requires keep working.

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
local ClientSync = require(internal:WaitForChild("ClientSync.shared"))
local Loadout = require(internal:WaitForChild("Loadout.shared"))
local Professions = require(internal:WaitForChild("Professions.shared"))
local Sessions = require(internal:WaitForChild("Sessions.shared"))
local Util = require(internal:WaitForChild("Util.shared"))

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants.shared"))

local BASE_KEY = Sessions.BASE_KEY
local rng = Random.new()

-- Types -------------------------------------------------------------------------

-- Overloaded profession argument accepted by AwardItem.
export type ProfessionArg = string | { string }

-- Configuration a profession script passes to RegisterProfession.
export type ProfessionConfig = {
	MaxLevel: number,
	ExpPerLevel: number?,
	GetExpRequirement: ((level: number) -> number)?,
	Stats: { [string]: any }?,
	[string]: any,
}

-- One owned identity item, as stored and as handed out (deep copy).
export type IdentityRecord = {
	ClassType: string,
	Level: number,
	Exp: number,
	Backpack: { string },
}

-- The persisted per-player schema.
export type SaveData = {
	ActiveIdentityUUID: string?,
	BaseProfession: {
		Level: number,
		Exp: number,
		Inventory: { string },
		Backpack: { string },
	},
	IdentityData: { [string]: IdentityRecord },
}

-- Read-only snapshot of the player's active profession.
export type Stats = {
	Profession: string,
	IsBaseProfession: boolean,
	UUID: string?,
	Level: number,
	Exp: number,
	ExpRequired: number?,
	MaxLevel: number,
}

local IdentityAPI = {}

-- Signals ---------------------------------------------------------------------

local identityEquippedEvent = Instance.new("BindableEvent")
local identityUnequippedEvent = Instance.new("BindableEvent")

-- Fired with (player, uuid, classType) after an identity becomes active.
IdentityAPI.IdentityEquipped = identityEquippedEvent.Event
-- Fired with (player, uuid, classType) after an identity stops being active.
IdentityAPI.IdentityUnequipped = identityUnequippedEvent.Event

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

-- Award selection -----------------------------------------------------------------

-- Normalizes AwardItem's overloaded profession argument into a candidate
-- list: nil means every registered profession. Returns nil for any other
-- argument type.
local function toAwardCandidates(professionArg: ProfessionArg?): { any }?
	if professionArg == nil then
		return Professions.names()
	elseif type(professionArg) == "string" then
		return { professionArg }
	elseif type(professionArg) == "table" then
		return professionArg
	end
	return nil
end

-- Keeps only registered, awardable profession names, sorted so the random
-- pick does not depend on the caller's order.
local function toAwardablePool(candidates: { any }): { string }
	local pool = {}
	for _, name in ipairs(candidates) do
		if type(name) == "string" and Professions.get(name) and name ~= Constants.BASE_PROFESSION_NAME then
			table.insert(pool, name)
		end
	end
	table.sort(pool)
	return pool
end

-- Identity injection ------------------------------------------------------------

-- Builds a schema-valid record from injected data whose ClassType was
-- already validated. Zero-trust: enforces the schema invariants (Level
-- within the cap and Exp below the current level's requirement) on
-- whatever comes in.
local function toSanitizedIdentity(data: { [string]: any }): IdentityRecord
	local config = Professions.getOrFallback(data.ClassType)
	local level = math.clamp(math.floor(tonumber(data.Level) or 1), 1, config.MaxLevel)
	local maxExp = if level >= config.MaxLevel then 0 else Professions.getExpRequirement(config, level) - 1
	return {
		ClassType = data.ClassType,
		Level = level,
		Exp = math.clamp(math.floor(tonumber(data.Exp) or 0), 0, math.max(maxExp, 0)),
		Backpack = Util.sanitizeNameList(data.Backpack),
	}
end

-- Access control ----------------------------------------------------------------

local function listContains(list: { any }, value: any): boolean
	for _, item in ipairs(list) do
		if item == value then
			return true
		end
	end
	return false
end

-- Decides whether a profession name passes an optional whitelist and
-- blacklist. The blacklist always wins; with no lists everything passes.
local function passesAccessLists(active: string, whitelist: { string }?, blacklist: { string }?): boolean
	if type(blacklist) == "table" and listContains(blacklist, active) then
		return false
	end
	if type(whitelist) == "table" then
		return listContains(whitelist, active)
	end
	return true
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
function IdentityAPI:RegisterProfession(name: string, config: ProfessionConfig): ProfessionConfig
	return Professions.register(name, config)
end

function IdentityAPI:GetProfessionConfig(name: string): ProfessionConfig?
	local config = Professions.get(name)
	return if config then Util.deepCopy(config) else nil
end

function IdentityAPI:GetRegisteredProfessions(): { string }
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
function IdentityAPI:AwardItem(player: Player, uuid: string?, professionArg: ProfessionArg?): string?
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

	-- Overloading: normalize the argument into a candidate list, then keep
	-- only registered, awardable professions and pick one at random.
	local candidates = toAwardCandidates(professionArg)
	if not candidates then
		warn("[IdentityProvider] AwardItem: professionArg must be nil, a string, or a table of strings")
		return nil
	end

	local pool = toAwardablePool(candidates)
	if #pool == 0 then
		warn("[IdentityProvider] AwardItem: no registered awardable profession matched the request")
		return nil
	end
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
function IdentityAPI:GetStats(player: Player): Stats?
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
function IdentityAPI:Equip(player: Player, uuid: string): boolean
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
function IdentityAPI:Unequip(player: Player): boolean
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
function IdentityAPI:AddExp(player: Player, uuid: string, amount: number): (boolean, number?)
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
function IdentityAPI:AddBaseExp(player: Player, amount: number): (boolean, number?)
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
function IdentityAPI:GetIdentityData(player: Player, uuid: string): IdentityRecord?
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
function IdentityAPI:RemoveIdentityData(player: Player, uuid: string): IdentityRecord?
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
function IdentityAPI:AddIdentityData(player: Player, uuid: string, data: IdentityRecord): boolean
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

	session.data.IdentityData[uuid] = toSanitizedIdentity(data)
	table.insert(session.data.BaseProfession.Inventory, uuid)
	return true
end

-- Public API: security & access control ---------------------------------------------------

--[[
	Checks the player's ACTIVE profession ("player" when nothing is equipped)
	against an optional whitelist and blacklist (arrays of profession names).
	The blacklist always wins over the whitelist. Returns a boolean.
]]
function IdentityAPI:IsProfessionAllowed(player: Player, whitelist: { string }?, blacklist: { string }?): boolean
	local session = Sessions.getOrWarn(player, "IsProfessionAllowed")
	if not session then
		return false -- zero-trust: no loaded data means no access
	end
	return passesAccessLists(Sessions.getActiveProfessionName(session), whitelist, blacklist)
end

-- Public API: session lifecycle (used only by PlayerSession.server.lua) --------------------

--[[
	Seeds the in-memory session from freshly loaded DataStore data and takes
	over the player's physical Backpack. The base profession's backpack is
	restored immediately; the session script then resumes any saved
	ActiveIdentityUUID by calling Equip.
]]
function IdentityAPI:InitSession(player: Player, data: SaveData)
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
function IdentityAPI:RegisterSaveHook(hook: (player: Player) -> ())
	Sessions.registerSaveHook(hook)
end

-- Returns a deep copy of the player's data, safe to hand to DataStore code.
function IdentityAPI:GetSaveData(player: Player): SaveData?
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
function IdentityAPI:EndSession(player: Player): SaveData?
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

return IdentityAPI
