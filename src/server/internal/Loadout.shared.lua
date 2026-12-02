--[[
	Loadout.lua

	Internal physical-state manager: the live Roblox Backpack, the isolated
	per-identity holding folders in ServerStorage, the tool template cache,
	and the Humanoid stats. Internal: only IdentityAPI may require this
	module.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Professions = require(script.Parent:WaitForChild("Professions.shared"))
local Sessions = require(script.Parent:WaitForChild("Sessions.shared"))

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants.shared"))

local Loadout = {}

-- Holding folders --------------------------------------------------------------

local function findOrCreate(parent, name, create)
	local found = parent and parent:FindFirstChild(name)
	if found or not create then
		return found
	end
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function getPlayerFolder(player, create)
	local root = findOrCreate(ServerStorage, Constants.BACKPACK_STORAGE_FOLDER, create)
	return findOrCreate(root, tostring(player.UserId), create)
end

-- Each identity gets its own holding folder:
-- ServerStorage/IdentityBackpacks/<UserId>/<uuid or __base>
local function getHoldingFolder(player, key, create)
	return findOrCreate(getPlayerFolder(player, create), key, create)
end

-- Destroys one identity's holding folder (identity removal).
function Loadout.destroyHolding(player, key)
	local holding = getHoldingFolder(player, key, false)
	if holding then
		holding:Destroy()
	end
end

-- Destroys the player's whole holding tree (session teardown).
function Loadout.destroyAll(player)
	local playerFolder = getPlayerFolder(player, false)
	if playerFolder then
		playerFolder:Destroy()
	end
end

-- Live tools ----------------------------------------------------------------------

-- Tools currently in the physical Roblox Backpack or held by the character.
function Loadout.collectLiveTools(player)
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
	for _, tool in ipairs(Loadout.collectLiveTools(player)) do
		if not seen[tool.Name] then
			seen[tool.Name] = true
			table.insert(names, tool.Name)
		end
	end
	return names
end

-- Refreshes the live identity's Backpack name list without moving instances.
function Loadout.snapshotNames(player, session)
	local record = Sessions.getRecordForKey(session, session.liveKey)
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
function Loadout.store(player, session)
	local record = Sessions.getRecordForKey(session, session.liveKey)
	if not record then
		return
	end

	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:UnequipTools()
	end

	local tools = Loadout.collectLiveTools(player)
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

function Loadout.clear(player)
	for _, tool in ipairs(Loadout.collectLiveTools(player)) do
		tool:Destroy()
	end
end

-- Rebuilds the physical Roblox Backpack for `key` from its isolated holding
-- folder, falling back to the ServerStorage template cache for tools that only
-- exist as saved names (first join of a session, or after death).
function Loadout.restore(player, session, key)
	local record = Sessions.getRecordForKey(session, key)
	if not record then
		return
	end
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return -- no character yet; the CharacterAdded handler retries
	end

	local present = {}
	for _, tool in ipairs(Loadout.collectLiveTools(player)) do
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

	local templates = ServerStorage:FindFirstChild(Constants.TOOL_TEMPLATE_FOLDER)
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

-- Humanoid stats --------------------------------------------------------------------

-- The default humanoid stats overlaid with the profession's own Stats.
local function mergeStats(config): { [string]: any }
	local stats = {}
	for property, value in pairs(Constants.DEFAULT_HUMANOID_STATS) do
		stats[property] = value
	end
	if config and type(config.Stats) == "table" then
		for property, value in pairs(config.Stats) do
			stats[property] = value
		end
	end
	return stats
end

function Loadout.applyStats(player, config)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end

	for property, value in pairs(mergeStats(config)) do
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

function Loadout.applyStatsForKey(player, session, key)
	local _, professionName = Sessions.getRecordForKey(session, key)
	Loadout.applyStats(player, Professions.getOrFallback(professionName))
end

-- Character spawns --------------------------------------------------------------------

-- Tools handed out by StarterPack belong to the base profession: merge
-- their names into its list and, when another identity is live, park
-- the instances in the base holding folder (duplicates are destroyed).
local function absorbStarterPackTools(player, session)
	local base = session.data.BaseProfession
	local seen = {}
	for _, name in ipairs(base.Backpack) do
		seen[name] = true
	end
	for _, tool in ipairs(Loadout.collectLiveTools(player)) do
		local baseIsLive = session.liveKey == Sessions.BASE_KEY
		if not seen[tool.Name] then
			seen[tool.Name] = true
			table.insert(base.Backpack, tool.Name)
			if not baseIsLive then
				tool.Parent = getHoldingFolder(player, Sessions.BASE_KEY, true)
			end
		elseif not baseIsLive then
			tool:Destroy()
		end
	end
end

-- Absorbs StarterPack tools into the base profession, restores the live
-- identity's backpack, reapplies stats, and arms the on-death name snapshot.
function Loadout.onCharacterSpawned(player, session, character)
	task.spawn(function()
		task.wait() -- let StarterPack finish copying its tools into the fresh Backpack
		if Sessions.get(player) ~= session then
			return
		end

		absorbStarterPackTools(player, session)

		Loadout.restore(player, session, session.liveKey)
		Loadout.applyStatsForKey(player, session, session.liveKey)

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			-- Snapshot names on death, while the tools still physically exist.
			humanoid.Died:Connect(function()
				if Sessions.get(player) == session then
					Loadout.snapshotNames(player, session)
				end
			end)
		end
	end)
end

return Loadout
