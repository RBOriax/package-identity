--[[
	Player.server.lua

	The default base profession ("player"). Every player always owns it, it
	cannot be traded, and it has no UUID item of its own.

	Passive EXP: 1 EXP per real-time second, exactly 86400 EXP (one full day)
	per level, no level cap. A bulk update system tracks LastSyncTime per
	player, calculates the elapsed time, and flushes it through
	IdentityProvider:AddBaseExp every five minutes, before every save
	snapshot, and when the player quits or teleports away.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

assert(RunService:IsServer(), "profession scripts are server-only")

local IdentityProvider = require(script.Parent.Parent:WaitForChild("IdentityProvider.shared"))

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants.shared"))

local CONFIG = {
	MaxLevel = math.huge, -- the base profession never stops levelling
	ExpPerLevel = Constants.BASE_EXP_PER_LEVEL, -- exactly 86400 EXP = one real-time day
	Tradable = false,
}

IdentityProvider:RegisterProfession(Constants.BASE_PROFESSION_NAME, CONFIG)

local lastSyncTime = {} -- [Player] = os.clock() timestamp of the last flushed second

local function flush(player)
	local startedAt = lastSyncTime[player]
	if not startedAt then
		return
	end

	local elapsedSeconds = math.floor(os.clock() - startedAt)
	if elapsedSeconds <= 0 then
		return
	end

	if IdentityProvider:AddBaseExp(player, elapsedSeconds * Constants.BASE_EXP_PER_SECOND) then
		-- Advance by whole seconds only, keeping the fractional remainder so
		-- no play time is ever lost between flushes.
		lastSyncTime[player] = startedAt + elapsedSeconds
	end
	-- When AddBaseExp fails (data still loading) the timestamp stays put and
	-- the elapsed time is retried in full on the next flush.
end

local function onPlayerAdded(player)
	lastSyncTime[player] = os.clock()
end

local function onPlayerRemoving(player)
	flush(player) -- quit/teleport flush
	lastSyncTime[player] = nil
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in ipairs(Players:GetPlayers()) do
	onPlayerAdded(player)
end

-- Flush right before any save snapshot (autosave, quit, shutdown).
IdentityProvider:RegisterSaveHook(flush)

-- Bulk update loop: sync passive EXP every five minutes.
task.spawn(function()
	while true do
		task.wait(Constants.BASE_EXP_SYNC_INTERVAL)
		for _, player in ipairs(Players:GetPlayers()) do
			flush(player)
		end
	end
end)
