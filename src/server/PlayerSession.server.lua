--[[
	PlayerSession.server.lua

	Handles PlayerAdded and PlayerRemoving for the Identity package:
	* loads the DataStore schema when a player joins,
	* resumes the saved active identity by calling IdentityAPI:Equip,
	* autosaves periodically,
	* persists everything on leave/teleport and on server shutdown.

	This is the only script allowed to talk to DataStoreManager; every other
	system goes through IdentityAPI.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local IdentityAPI = require(script.Parent:WaitForChild("IdentityAPI.shared"))
local DataStoreManager = require(script.Parent:WaitForChild("DataStoreManager.shared"))

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants.shared"))

local canSave = {} -- [Player] = false when this session must never write to the store
local savingLocks = {} -- [userId] = true while a save for that key is in flight

-- Yields until no save for this user is in flight.
local function waitForSaveLock(userId)
	while savingLocks[userId] do
		task.wait(0.1)
	end
end

-- All writes go through here so saves for one player never overlap and
-- always land in the order they were requested.
local function lockedSave(userId, data)
	waitForSaveLock(userId)
	savingLocks[userId] = true
	DataStoreManager.save(userId, data)
	savingLocks[userId] = nil
end

local function onPlayerAdded(player)
	local userId = player.UserId
	-- Anti-dupe: a final save from this player's previous visit may still be
	-- in flight (fast rejoin). Loading before it lands would hand the player
	-- stale data and roll back -- or duplicate -- their progress.
	waitForSaveLock(userId)
	if player.Parent == nil then
		return
	end

	local data, loaded = DataStoreManager.load(userId)
	if player.Parent == nil then
		return -- left while their data was loading
	end

	if loaded then
		canSave[player] = true
	elseif RunService:IsStudio() then
		-- Studio without DataStore access: run on volatile defaults, never write back.
		warn(("[Identity] Using volatile default data for %s (no DataStore access)"):format(player.Name))
		data = DataStoreManager.getDefaultData()
		canSave[player] = false
	else
		-- Zero-trust data safety: a failed load must never overwrite real data.
		player:Kick("Your identity data could not be loaded. Please rejoin.")
		return
	end

	IdentityAPI:InitSession(player, data)

	-- The server remembers the active identity across sessions: resume it.
	local savedUuid = data.ActiveIdentityUUID
	if savedUuid then
		if not IdentityAPI:Equip(player, savedUuid) then
			warn(("[Identity] Could not resume identity %s for %s"):format(savedUuid, player.Name))
		end
	end
end

local function persist(player, finalData)
	if finalData and canSave[player] ~= false then
		lockedSave(player.UserId, finalData)
	end
end

local function onPlayerRemoving(player)
	local finalData = IdentityAPI:EndSession(player)
	persist(player, finalData)
	canSave[player] = nil
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

-- Periodic autosave so a server crash costs at most one interval of progress.
task.spawn(function()
	while true do
		task.wait(Constants.AUTOSAVE_INTERVAL)
		for _, player in ipairs(Players:GetPlayers()) do
			if canSave[player] then
				local snapshot = IdentityAPI:GetSaveData(player)
				if snapshot then
					task.spawn(lockedSave, player.UserId, snapshot)
				end
			end
		end
	end
end)

game:BindToClose(function()
	local pending = 0
	for _, player in ipairs(Players:GetPlayers()) do
		pending += 1
		task.spawn(function()
			onPlayerRemoving(player)
			pending -= 1
		end)
	end
	while pending > 0 do
		task.wait(0.1)
	end
end)
