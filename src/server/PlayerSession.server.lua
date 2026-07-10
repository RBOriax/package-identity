--[[
	PlayerSession.server.lua

	Handles PlayerAdded and PlayerRemoving for the Identity package:
	* loads the DataStore schema when a player joins,
	* resumes the saved active identity by calling IdentityProvider:Equip,
	* autosaves periodically,
	* persists everything on leave/teleport and on server shutdown.

	This is the only script allowed to talk to DataStoreManager; every other
	system goes through IdentityProvider.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local IdentityProvider = require(script.Parent:WaitForChild("IdentityProvider"))
local DataStoreManager = require(script.Parent:WaitForChild("DataStoreManager"))

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants"))

local canSave = {} -- [Player] = false when this session must never write to the store

local function onPlayerAdded(player)
	local data, loaded = DataStoreManager.load(player.UserId)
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

	IdentityProvider:InitSession(player, data)

	-- The server remembers the active identity across sessions: resume it.
	local savedUuid = data.ActiveIdentityUUID
	if savedUuid then
		if not IdentityProvider:Equip(player, savedUuid) then
			warn(("[Identity] Could not resume identity %s for %s"):format(savedUuid, player.Name))
		end
	end
end

local function persist(player, finalData)
	if finalData and canSave[player] ~= false then
		DataStoreManager.save(player.UserId, finalData)
	end
end

local function onPlayerRemoving(player)
	local finalData = IdentityProvider:EndSession(player)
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
				local snapshot = IdentityProvider:GetSaveData(player)
				if snapshot then
					task.spawn(DataStoreManager.save, player.UserId, snapshot)
				end
			end
		end
	end
end)

game:BindToClose(function()
	local pending = 0
	for _, player in ipairs(Players:GetPlayers()) do
		local finalData = IdentityProvider:EndSession(player)
		if finalData and canSave[player] ~= false then
			pending += 1
			task.spawn(function()
				DataStoreManager.save(player.UserId, finalData)
				pending -= 1
			end)
		end
	end
	while pending > 0 do
		task.wait(0.1)
	end
end)
