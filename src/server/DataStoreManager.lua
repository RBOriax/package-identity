--[[
	DataStoreManager.lua

	Defensive wrapper around DataStoreService for the Identity package. Owns
	the schema defaults, reconciliation of loaded data, and the retry logic.
	Only PlayerSession.server.lua may use this module; everything else goes
	through IdentityProvider.

	Schema (one key per UserId):
	  ActiveIdentityUUID  string?  UUID of the equipped identity, nil = base
	  BaseProfession      { Level, Exp, Inventory = {uuid}, Backpack = {toolName} }
	  IdentityData        { [uuid] = { ClassType, Level, Exp, Backpack = {toolName} } }
]]

local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

assert(RunService:IsServer(), "DataStoreManager is server-only")

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants"))

local DataStoreManager = {}

local store = nil
local storeFetched = false

local function getStore()
	if not storeFetched then
		storeFetched = true
		local ok, result = pcall(function()
			return DataStoreService:GetDataStore(Constants.DATASTORE_NAME)
		end)
		if ok then
			store = result
		else
			warn(("[Identity] DataStore %q is unavailable: %s"):format(Constants.DATASTORE_NAME, tostring(result)))
		end
	end
	return store
end

function DataStoreManager.getDefaultData()
	return {
		ActiveIdentityUUID = nil, -- nil while the base "player" profession is active
		BaseProfession = {
			Level = 1,
			Exp = 0,
			Inventory = {}, -- UUIDs of owned identity items
			Backpack = {}, -- tool names in the base profession's isolated backpack
		},
		IdentityData = {}, -- [uuid] = { ClassType, Level, Exp, Backpack }
	}
end

local function sanitizeNameList(list)
	local names, seen = {}, {}
	if type(list) == "table" then
		for _, name in ipairs(list) do
			if type(name) == "string" and name ~= "" and not seen[name] then
				seen[name] = true
				table.insert(names, name)
			end
		end
	end
	return names
end

-- Zero-trust reconciliation: whatever comes back from the DataStore is forced
-- into the schema; corrupt or foreign values are dropped, missing fields get
-- their defaults, and the Inventory is resynchronized with IdentityData.
function DataStoreManager.reconcile(data)
	local clean = DataStoreManager.getDefaultData()
	if type(data) ~= "table" then
		return clean
	end

	local base = if type(data.BaseProfession) == "table" then data.BaseProfession else {}
	clean.BaseProfession.Level = math.max(math.floor(tonumber(base.Level) or 1), 1)
	clean.BaseProfession.Exp = math.max(math.floor(tonumber(base.Exp) or 0), 0)
	clean.BaseProfession.Backpack = sanitizeNameList(base.Backpack)

	if type(data.IdentityData) == "table" then
		for uuid, identity in pairs(data.IdentityData) do
			if
				type(uuid) == "string"
				and uuid ~= ""
				and type(identity) == "table"
				and type(identity.ClassType) == "string"
				and identity.ClassType ~= ""
			then
				clean.IdentityData[uuid] = {
					ClassType = identity.ClassType,
					Level = math.max(math.floor(tonumber(identity.Level) or 1), 1),
					Exp = math.max(math.floor(tonumber(identity.Exp) or 0), 0),
					Backpack = sanitizeNameList(identity.Backpack),
				}
			end
		end
	end

	-- Inventory mirrors IdentityData: drop dangling UUIDs, restore missing ones.
	local inInventory = {}
	if type(base.Inventory) == "table" then
		for _, uuid in ipairs(base.Inventory) do
			if type(uuid) == "string" and clean.IdentityData[uuid] and not inInventory[uuid] then
				inInventory[uuid] = true
				table.insert(clean.BaseProfession.Inventory, uuid)
			end
		end
	end
	local orphaned = {}
	for uuid in pairs(clean.IdentityData) do
		if not inInventory[uuid] then
			table.insert(orphaned, uuid)
		end
	end
	table.sort(orphaned)
	for _, uuid in ipairs(orphaned) do
		table.insert(clean.BaseProfession.Inventory, uuid)
	end

	if type(data.ActiveIdentityUUID) == "string" and clean.IdentityData[data.ActiveIdentityUUID] then
		clean.ActiveIdentityUUID = data.ActiveIdentityUUID
	end

	return clean
end

local function withRetries(operationName, operation)
	local retryDelay = Constants.DATASTORE_RETRY_DELAY
	for attempt = 1, Constants.DATASTORE_RETRIES do
		local ok, result = pcall(operation)
		if ok then
			return true, result
		end
		warn(
			("[Identity] %s failed (attempt %d/%d): %s"):format(
				operationName,
				attempt,
				Constants.DATASTORE_RETRIES,
				tostring(result)
			)
		)
		if attempt < Constants.DATASTORE_RETRIES then
			task.wait(retryDelay)
			retryDelay *= 2
		end
	end
	return false, nil
end

-- Loads and reconciles a player's data. Returns (data, true) on success --
-- new players simply get the defaults -- or (nil, false) when every attempt
-- failed and the caller must NOT let this session overwrite stored data.
function DataStoreManager.load(userId)
	local dataStore = getStore()
	if not dataStore then
		return nil, false
	end
	local ok, raw = withRetries("Load " .. tostring(userId), function()
		return dataStore:GetAsync(tostring(userId))
	end)
	if not ok then
		return nil, false
	end
	return DataStoreManager.reconcile(raw), true
end

-- Saves a snapshot produced by IdentityProvider:GetSaveData or EndSession.
function DataStoreManager.save(userId, data)
	local dataStore = getStore()
	if not dataStore or type(data) ~= "table" then
		return false
	end
	local ok = withRetries("Save " .. tostring(userId), function()
		dataStore:UpdateAsync(tostring(userId), function()
			return data
		end)
	end)
	return ok
end

return DataStoreManager
