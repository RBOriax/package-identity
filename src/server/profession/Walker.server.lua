--[[
	Walker.server.lua

	Example profession demonstrating the rules every file in
	src/server/profession must follow:
	  1. Register a configuration exporting the profession's own MaxLevel;
	     IdentityProvider:AddExp respects that limit.
	  2. Reuse the shared modules from src/server/exp where applicable, while
	     custom built-in logic can live directly in this file.
	  3. Define the level-up requirement.

	Walker: MaxLevel 30, exactly 10 EXP per level, and 1 EXP through the
	shared Walk module for every 25 studs walked while the identity is
	equipped.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

assert(RunService:IsServer(), "profession scripts are server-only")

local IdentityProvider = require(script.Parent.Parent:WaitForChild("IdentityProvider.shared"))
local Walk = require(script.Parent.Parent:WaitForChild("exp"):WaitForChild("Walk.shared"))

local PROFESSION_NAME = "Walker"

local CONFIG = {
	MaxLevel = 30,
	ExpPerLevel = 10, -- exactly 10 EXP per level, every level
	Stats = {
		WalkSpeed = 20, -- walkers are a little quicker on their feet
	},
}

local STUDS_PER_EXP = 25 -- distance that earns 1 EXP

IdentityProvider:RegisterProfession(PROFESSION_NAME, CONFIG)

local trackers = {} -- [Player] = Walk handle

local function stopTracking(player)
	local handle = trackers[player]
	if handle then
		handle:Stop()
		trackers[player] = nil
	end
end

local function startTracking(player, uuid)
	stopTracking(player)
	trackers[player] = Walk.Track(player, STUDS_PER_EXP, function()
		-- Custom built-in logic (streak bonuses, multipliers, quests...)
		-- would slot in right here, next to the shared module.
		IdentityProvider:AddExp(player, uuid, 1)
	end)
end

-- Only players currently equipped with a Walker identity are monitored.
IdentityProvider.IdentityEquipped:Connect(function(player, uuid, classType)
	if classType == PROFESSION_NAME then
		startTracking(player, uuid)
	end
end)

IdentityProvider.IdentityUnequipped:Connect(function(player, _uuid, classType)
	if classType == PROFESSION_NAME then
		stopTracking(player)
	end
end)

Players.PlayerRemoving:Connect(stopTracking)

-- Cover players whose Walker identity was already equipped before this
-- script connected (for example a session resume racing script start-up).
for _, player in ipairs(Players:GetPlayers()) do
	local stats = IdentityProvider:GetStats(player)
	if stats and stats.Profession == PROFESSION_NAME and stats.UUID then
		startTracking(player, stats.UUID)
	end
end
