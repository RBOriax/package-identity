--[[
	IdentityProvider.lua

	Central API for the Identity package. Every system that touches identity
	data -- profession scripts, EXP modules, and external packages such as
	Trade or Admin tools -- MUST require this module and go through its
	methods. Nothing else may read or mutate identity data directly.

	Zero-trust rules enforced here:
	* Server-only: requiring this module on a client raises an error.
	* Every public method validates its arguments before touching state.
	* Clients only ever receive read-only deep copies of their own stats.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

assert(RunService:IsServer(), "IdentityProvider is server-only; it must never run on a client")

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants"))
local Remotes = require(sharedRoot:WaitForChild("Remotes"))

local BASE_KEY = "__base" -- internal backpack key for the base "player" profession

local IdentityProvider = {}

-- Signals ---------------------------------------------------------------------

local identityEquippedEvent = Instance.new("BindableEvent")
local identityUnequippedEvent = Instance.new("BindableEvent")

-- Fired with (player, uuid, classType) after an identity becomes active.
IdentityProvider.IdentityEquipped = identityEquippedEvent.Event
-- Fired with (player, uuid, classType) after an identity stops being active.
IdentityProvider.IdentityUnequipped = identityUnequippedEvent.Event

-- Internal state ---------------------------------------------------------------

local sessions = {} -- [Player] = { data, liveKey, connections }
local professions = {} -- [name] = registered profession config
local saveHooks = {} -- functions(player) run synchronously before save snapshots
local statsCooldown = {} -- [Player] = os.clock() of the last RequestStats call
local rng = Random.new()

local FALLBACK_CONFIG = {
	MaxLevel = math.huge,
	ExpPerLevel = Constants.DEFAULT_EXP_PER_LEVEL,
}

-- Generic helpers ---------------------------------------------------------------

local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, child in pairs(value) do
		copy[key] = deepCopy(child)
	end
	return copy
end

local function isPlayer(value)
	return typeof(value) == "Instance" and value:IsA("Player")
end

local function getSession(player, methodName)
	if not isPlayer(player) then
		warn(("[IdentityProvider] %s called without a valid Player"):format(methodName))
		return nil
	end
	local session = sessions[player]
	if not session then
		warn(("[IdentityProvider] %s called for %s before their data finished loading"):format(methodName, player.Name))
		return nil
	end
	return session
end

-- Profession helpers -------------------------------------------------------------

local function getConfigByName(name)
	return professions[name] or FALLBACK_CONFIG
end

local function getExpRequirement(config, level)
	if type(config.GetExpRequirement) == "function" then
		local ok, result = pcall(config.GetExpRequirement, level)
		if ok and type(result) == "number" and result > 0 then
			return result
		end
	end
	return config.ExpPerLevel or Constants.DEFAULT_EXP_PER_LEVEL
end

-- Returns (record, professionName) for a backpack key (identity UUID or BASE_KEY).
local function getRecordForKey(session, key)
	if key == BASE_KEY then
		return session.data.BaseProfession, Constants.BASE_PROFESSION_NAME
	end
	local identity = session.data.IdentityData[key]
	return identity, identity and identity.ClassType or nil
end

local function getActiveKey(session)
	return session.data.ActiveIdentityUUID or BASE_KEY
end

local function getActiveProfessionName(session)
	local _, name = getRecordForKey(session, getActiveKey(session))
	return name or Constants.BASE_PROFESSION_NAME
end

-- Isolated backpack helpers -------------------------------------------------------

local function getBackpackRoot(create)
	local root = ServerStorage:FindFirstChild(Constants.BACKPACK_STORAGE_FOLDER)
	if not root and create then
		root = Instance.new("Folder")
		root.Name = Constants.BACKPACK_STORAGE_FOLDER
		root.Parent = ServerStorage
	end
	return root
end

-- Each identity gets its own holding folder:
-- ServerStorage/IdentityBackpacks/<UserId>/<uuid or __base>
local function getHoldingFolder(player, key, create)
	local root = getBackpackRoot(create)
	if not root then
		return nil
	end
	local playerFolder = root:FindFirstChild(tostring(player.UserId))
	if not playerFolder then
		if not create then
			return nil
		end
		playerFolder = Instance.new("Folder")
		playerFolder.Name = tostring(player.UserId)
		playerFolder.Parent = root
	end
	local folder = playerFolder:FindFirstChild(key)
	if not folder then
		if not create then
			return nil
		end
		folder = Instance.new("Folder")
		folder.Name = key
		folder.Parent = playerFolder
	end
	return folder
end

local function getToolTemplates()
	return ServerStorage:FindFirstChild(Constants.TOOL_TEMPLATE_FOLDER)
end

-- Tools currently in the physical Roblox Backpack or held by the character.
local function collectLiveTools(player)
	local tools = {}
	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack then
		for _, child in ipairs(backpack:GetChildren()) do
			if child:IsA("Tool") then
				table.insert(tools, child)
			end
		end
	end
	local character = player.Character
	if character then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") then
				table.insert(tools, child)
			end
		end
	end
	return tools
end

local function collectLiveToolNames(player)
	local names, seen = {}, {}
	for _, tool in ipairs(collectLiveTools(player)) do
		if not seen[tool.Name] then
			seen[tool.Name] = true
			table.insert(names, tool.Name)
		end
	end
	return names
end

-- Refreshes the live identity's Backpack name list without moving instances.
local function snapshotLiveNames(player, session)
	local record = getRecordForKey(session, session.liveKey)
	if not record then
		return
	end
	local names = collectLiveToolNames(player)
	if #names == 0 and not player.Character then
		return -- nothing physical to trust (pre-spawn); keep the stored list
	end
	record.Backpack = names
end

-- Writes the live backpack into its identity record and moves the physical
-- Tool instances into that identity's isolated holding folder.
local function storeLiveBackpack(player, session)
	local record = getRecordForKey(session, session.liveKey)
	if not record then
		return
	end

	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:UnequipTools()
	end

	local tools = collectLiveTools(player)
	if #tools == 0 and not player.Character then
		return -- pre-spawn: nothing physical to store; keep the saved names
	end

	local names, seen = {}, {}
	for _, tool in ipairs(tools) do
		if seen[tool.Name] then
			tool:Destroy() -- tools are keyed by name; duplicates collapse into one
		else
			seen[tool.Name] = true
			table.insert(names, tool.Name)
			tool.Parent = getHoldingFolder(player, session.liveKey, true)
		end
	end
	record.Backpack = names
end

local function clearLiveTools(player)
	for _, tool in ipairs(collectLiveTools(player)) do
		tool:Destroy()
	end
end

-- Rebuilds the physical Roblox Backpack for `key` from its isolated holding
-- folder, falling back to the ServerStorage template cache for tools that only
-- exist as saved names (first join of a session, or after death).
local function restoreBackpack(player, session, key)
	local record = getRecordForKey(session, key)
	if not record then
		return
	end
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return -- no character yet; the CharacterAdded handler retries
	end

	local present = {}
	for _, tool in ipairs(collectLiveTools(player)) do
		present[tool.Name] = true
	end

	local holding = getHoldingFolder(player, key, false)
	if holding then
		for _, tool in ipairs(holding:GetChildren()) do
			if tool:IsA("Tool") and not present[tool.Name] then
				present[tool.Name] = true
				tool.Parent = backpack
			end
		end
	end

	local templates = getToolTemplates()
	for _, name in ipairs(record.Backpack) do
		if not present[name] then
			local template = templates and templates:FindFirstChild(name)
			if template and template:IsA("Tool") then
				present[name] = true
				template:Clone().Parent = backpack
			else
				warn(
					("[IdentityProvider] No template for tool %q in ServerStorage.%s; it cannot be restored"):format(
						name,
						Constants.TOOL_TEMPLATE_FOLDER
					)
				)
			end
		end
	end
end

-- Humanoid stats -----------------------------------------------------------------

local function applyHumanoidStats(player, config)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end

	local stats = {}
	for property, value in pairs(Constants.DEFAULT_HUMANOID_STATS) do
		stats[property] = value
	end
	if config and type(config.Stats) == "table" then
		for property, value in pairs(config.Stats) do
			stats[property] = value
		end
	end

	for property, value in pairs(stats) do
		local ok = pcall(function()
			humanoid[property] = value
		end)
		if not ok then
			warn(("[IdentityProvider] Cannot apply humanoid stat %q"):format(tostring(property)))
		end
	end
	if humanoid.Health > humanoid.MaxHealth then
		humanoid.Health = humanoid.MaxHealth
	end
end

-- Stats snapshots ------------------------------------------------------------------

local function buildStats(session)
	local key = getActiveKey(session)
	local record, professionName = getRecordForKey(session, key)
	if not record then
		key = BASE_KEY
		record, professionName = getRecordForKey(session, BASE_KEY)
	end
	local config = getConfigByName(professionName)
	local atMax = record.Level >= config.MaxLevel
	return {
		Profession = professionName,
		IsBaseProfession = key == BASE_KEY,
		UUID = key ~= BASE_KEY and key or nil,
		Level = record.Level,
		Exp = record.Exp,
		ExpRequired = if atMax then nil else getExpRequirement(config, record.Level),
		MaxLevel = config.MaxLevel,
	}
end

local function pushStats(player)
	local session = sessions[player]
	if not session then
		return
	end
	Remotes.StatsChanged:FireClient(player, buildStats(session))
end

-- EXP core --------------------------------------------------------------------------

local function grantExp(record, config, amount)
	if type(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return false
	end
	if record.Level >= config.MaxLevel then
		return false -- MaxLevel is a hard cap; overflow EXP is discarded
	end

	record.Exp += math.floor(amount)
	local required = getExpRequirement(config, record.Level)
	while record.Exp >= required do
		record.Exp -= required
		record.Level += 1
		if record.Level >= config.MaxLevel then
			record.Exp = 0
			break
		end
		required = getExpRequirement(config, record.Level)
	end
	return true
end

-- Backpack switching -----------------------------------------------------------------

local function switchTo(player, session, targetKey)
	-- 1. Persist the currently live backpack into its identity record.
	storeLiveBackpack(player, session)
	-- 2. Update the active pointer (nil means the base profession is active).
	session.data.ActiveIdentityUUID = if targetKey ~= BASE_KEY then targetKey else nil
	-- 3. Clear whatever physically remains.
	clearLiveTools(player)
	-- 4. Load the target identity's isolated backpack.
	session.liveKey = targetKey
	restoreBackpack(player, session, targetKey)
	-- 5. Apply the target profession's stats to the Humanoid.
	local _, professionName = getRecordForKey(session, targetKey)
	applyHumanoidStats(player, getConfigByName(professionName))
end

-- Character wiring -------------------------------------------------------------------

local function onCharacterAdded(player, session, character)
	task.spawn(function()
		task.wait() -- let StarterPack finish copying its tools into the fresh Backpack
		if sessions[player] ~= session then
			return
		end

		-- Tools handed out by StarterPack belong to the base profession.
		local base = session.data.BaseProfession
		local seen = {}
		for _, name in ipairs(base.Backpack) do
			seen[name] = true
		end
		for _, tool in ipairs(collectLiveTools(player)) do
			if session.liveKey == BASE_KEY then
				if not seen[tool.Name] then
					seen[tool.Name] = true
					table.insert(base.Backpack, tool.Name)
				end
			elseif seen[tool.Name] then
				tool:Destroy()
			else
				seen[tool.Name] = true
				table.insert(base.Backpack, tool.Name)
				tool.Parent = getHoldingFolder(player, BASE_KEY, true)
			end
		end

		restoreBackpack(player, session, session.liveKey)
		local _, professionName = getRecordForKey(session, session.liveKey)
		applyHumanoidStats(player, getConfigByName(professionName))

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			-- Snapshot names on death, while the tools still physically exist.
			humanoid.Died:Connect(function()
				if sessions[player] == session then
					snapshotLiveNames(player, session)
				end
			end)
		end
	end)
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
	assert(type(name) == "string" and name ~= "", "RegisterProfession requires a non-empty name")
	assert(type(config) == "table", "RegisterProfession requires a config table")
	assert(
		type(config.MaxLevel) == "number" and config.MaxLevel >= 1,
		("profession %q must export a numeric MaxLevel"):format(name)
	)

	if professions[name] then
		warn(("[IdentityProvider] Profession %q registered twice; keeping the newest config"):format(name))
	end

	local stored = {}
	for key, value in pairs(config) do
		stored[key] = value
	end
	stored.Name = name
	professions[name] = stored
	return stored
end

function IdentityProvider:GetProfessionConfig(name)
	local config = professions[name]
	return if config then deepCopy(config) else nil
end

function IdentityProvider:GetRegisteredProfessions()
	local names = {}
	for name in pairs(professions) do
		table.insert(names, name)
	end
	table.sort(names)
	return names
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
	local session = getSession(player, "AwardItem")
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
		for name in pairs(professions) do
			if name ~= Constants.BASE_PROFESSION_NAME then
				table.insert(pool, name)
			end
		end
	elseif argType == "string" then
		if professions[professionArg] and professionArg ~= Constants.BASE_PROFESSION_NAME then
			table.insert(pool, professionArg)
		else
			warn(("[IdentityProvider] AwardItem: %q is not a registered awardable profession"):format(professionArg))
			return nil
		end
	elseif argType == "table" then
		for _, name in ipairs(professionArg) do
			if type(name) == "string" and professions[name] and name ~= Constants.BASE_PROFESSION_NAME then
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
	local session = getSession(player, "GetStats")
	if not session then
		return nil
	end
	return buildStats(session)
end

--[[
	Equips an owned identity:
	  1. saves the live physical Backpack into the currently active identity,
	  2. updates ActiveIdentityUUID,
	  3. clears the physical Backpack,
	  4. loads the target identity's isolated Backpack,
	  5. applies the target class stats to the Humanoid.
]]
function IdentityProvider:Equip(player, uuid)
	local session = getSession(player, "Equip")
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
	local _, previousName = getRecordForKey(session, previousKey)

	switchTo(player, session, uuid)

	if previousKey ~= BASE_KEY and previousName then
		identityUnequippedEvent:Fire(player, previousKey, previousName)
	end
	identityEquippedEvent:Fire(player, uuid, identity.ClassType)
	pushStats(player)
	return true
end

-- Returns to the base "player" profession (the reverse of Equip).
function IdentityProvider:Unequip(player)
	local session = getSession(player, "Unequip")
	if not session then
		return false
	end

	local previousKey = session.liveKey
	if previousKey == BASE_KEY then
		session.data.ActiveIdentityUUID = nil
		return true -- already on the base profession
	end
	local _, previousName = getRecordForKey(session, previousKey)

	switchTo(player, session, BASE_KEY)

	identityUnequippedEvent:Fire(player, previousKey, previousName)
	pushStats(player)
	return true
end

-- Adds EXP to a specific identity, respecting its profession's MaxLevel.
-- Returns (changed, newLevel).
function IdentityProvider:AddExp(player, uuid, amount)
	local session = getSession(player, "AddExp")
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

	local changed = grantExp(identity, getConfigByName(identity.ClassType), amount)
	if changed and session.data.ActiveIdentityUUID == uuid then
		pushStats(player)
	end
	return changed, identity.Level
end

-- Adds EXP to the base "player" profession. Returns (changed, newLevel).
function IdentityProvider:AddBaseExp(player, amount)
	local session = getSession(player, "AddBaseExp")
	if not session then
		return false
	end
	local base = session.data.BaseProfession
	local changed = grantExp(base, getConfigByName(Constants.BASE_PROFESSION_NAME), amount)
	if changed and session.data.ActiveIdentityUUID == nil then
		pushStats(player)
	end
	return changed, base.Level
end

-- Public API: external package integrations (Trade / Admin) ------------------------------

-- Returns a deep copy of one identity's data, or nil when it does not exist.
function IdentityProvider:GetIdentityData(player, uuid)
	local session = getSession(player, "GetIdentityData")
	if not session then
		return nil
	end
	if type(uuid) ~= "string" then
		return nil
	end
	local identity = session.data.IdentityData[uuid]
	return if identity then deepCopy(identity) else nil
end

--[[
	Safely removes an identity from the player's inventory and data table,
	unequipping it first when it is active. Returns a deep copy of the removed
	data (hand it to AddIdentityData on the receiving player when trading),
	or nil when nothing was removed.
]]
function IdentityProvider:RemoveIdentityData(player, uuid)
	local session = getSession(player, "RemoveIdentityData")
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

	local removed = deepCopy(identity)
	session.data.IdentityData[uuid] = nil

	local inventory = session.data.BaseProfession.Inventory
	for index = #inventory, 1, -1 do
		if inventory[index] == uuid then
			table.remove(inventory, index)
		end
	end

	local holding = getHoldingFolder(player, uuid, false)
	if holding then
		holding:Destroy()
	end

	return removed
end

--[[
	Injects existing identity data (from a Trade or Admin package) into the
	player. The data is sanitized against the schema before being stored.
	Returns true on success.
]]
function IdentityProvider:AddIdentityData(player, uuid, data)
	local session = getSession(player, "AddIdentityData")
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

	local config = getConfigByName(data.ClassType)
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
	local session = getSession(player, "IsProfessionAllowed")
	if not session then
		return false -- zero-trust: no loaded data means no access
	end
	local active = getActiveProfessionName(session)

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
	assert(isPlayer(player), "InitSession requires a Player")
	assert(type(data) == "table", "InitSession requires the loaded data table")
	if sessions[player] then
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

	local session = {
		data = data,
		liveKey = BASE_KEY,
		connections = {},
	}
	sessions[player] = session

	table.insert(
		session.connections,
		player.CharacterAdded:Connect(function(character)
			onCharacterAdded(player, session, character)
		end)
	)
	if player.Character then
		onCharacterAdded(player, session, player.Character)
	end
	pushStats(player)
end

--[[
	Registers a function(player) that runs synchronously right before a save
	snapshot is taken (autosave, quit, teleport, shutdown). Profession scripts
	use this to flush pending bulk updates such as passive EXP.
]]
function IdentityProvider:RegisterSaveHook(hook)
	assert(type(hook) == "function", "RegisterSaveHook requires a function")
	table.insert(saveHooks, hook)
end

local function runSaveHooks(player)
	for _, hook in ipairs(saveHooks) do
		local ok, err = pcall(hook, player)
		if not ok then
			warn(("[IdentityProvider] Save hook failed for %s: %s"):format(player.Name, tostring(err)))
		end
	end
end

-- Returns a deep copy of the player's data, safe to hand to DataStore code.
function IdentityProvider:GetSaveData(player)
	local session = getSession(player, "GetSaveData")
	if not session then
		return nil
	end
	runSaveHooks(player)
	snapshotLiveNames(player, session)
	return deepCopy(session.data)
end

--[[
	Flushes save hooks, takes the final backpack snapshot, tears the session
	down and returns the data to be saved. Called by the session script on
	PlayerRemoving and on server shutdown.
]]
function IdentityProvider:EndSession(player)
	local session = sessions[player]
	if not session then
		return nil
	end
	runSaveHooks(player)
	snapshotLiveNames(player, session)

	for _, connection in ipairs(session.connections) do
		connection:Disconnect()
	end
	sessions[player] = nil
	statsCooldown[player] = nil

	local root = getBackpackRoot(false)
	local playerFolder = root and root:FindFirstChild(tostring(player.UserId))
	if playerFolder then
		playerFolder:Destroy()
	end

	return deepCopy(session.data)
end

-- Zero-trust remote surface: clients can only READ their own stats, rate
-- limited. Every mutation happens through server-side systems.
Remotes.RequestStats.OnServerInvoke = function(player)
	if not isPlayer(player) then
		return nil
	end
	local now = os.clock()
	local last = statsCooldown[player]
	if last and (now - last) < Constants.REQUEST_STATS_COOLDOWN then
		return nil
	end
	statsCooldown[player] = now
	local session = sessions[player]
	return if session then buildStats(session) else nil
end

-- EndSession covers normal teardown; this covers players who leave without
-- ever getting a session (for example after a failed data load).
Players.PlayerRemoving:Connect(function(player)
	statsCooldown[player] = nil
end)

return IdentityProvider
