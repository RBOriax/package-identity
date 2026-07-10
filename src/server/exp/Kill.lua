--[[
	Kill.lua

	Shared EXP building block: detects when a tracked player kills an entity
	(another player's character or an NPC) and fires a callback with the
	victim. This module never awards EXP itself -- profession scripts decide
	what a kill is worth.

	Attribution uses the classic "creator" ObjectValue inside the victim's
	Humanoid. Server-side weapon code should call
	Kill.Tag(victimHumanoid, killerPlayer) whenever it deals damage.

	Usage:
	  local handle = Kill.Track(player, function(victimModel, victimHumanoid) end)
	  handle:Stop()
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

assert(RunService:IsServer(), "the Kill EXP module is server-only")

local CREATOR_TAG = "creator"
local TAG_LIFETIME = 2 -- seconds a damage tag stays valid

local Kill = {}

local trackers = {} -- [Player] = { [handle] = callback }
local hooked = setmetatable({}, { __mode = "k" }) -- humanoids that already have a Died hook
local scanning = false

local function onHumanoidDied(humanoid)
	local tag = humanoid:FindFirstChild(CREATOR_TAG)
	local killer = tag and tag.Value
	if typeof(killer) ~= "Instance" or not killer:IsA("Player") then
		return
	end
	if killer.Character and humanoid:IsDescendantOf(killer.Character) then
		return -- self-kills never count
	end
	local callbacks = trackers[killer]
	if not callbacks then
		return
	end
	local victimModel = humanoid.Parent
	for _, callback in pairs(callbacks) do
		task.spawn(callback, victimModel, humanoid)
	end
end

local function hookHumanoid(humanoid)
	if hooked[humanoid] then
		return
	end
	hooked[humanoid] = true
	humanoid.Died:Connect(function()
		onHumanoidDied(humanoid)
	end)
end

local function ensureScanning()
	if scanning then
		return
	end
	scanning = true
	workspace.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("Humanoid") then
			hookHumanoid(descendant)
		end
	end)
	for _, descendant in ipairs(workspace:GetDescendants()) do
		if descendant:IsA("Humanoid") then
			hookHumanoid(descendant)
		end
	end
	Players.PlayerRemoving:Connect(function(player)
		trackers[player] = nil
	end)
end

-- Attributes upcoming damage on `victimHumanoid` to `killer`. Call this from
-- server-side weapon code every time damage is dealt.
function Kill.Tag(victimHumanoid, killer)
	assert(typeof(victimHumanoid) == "Instance" and victimHumanoid:IsA("Humanoid"), "Kill.Tag requires a Humanoid")
	assert(typeof(killer) == "Instance" and killer:IsA("Player"), "Kill.Tag requires the killer Player")

	local previous = victimHumanoid:FindFirstChild(CREATOR_TAG)
	if previous then
		previous:Destroy()
	end

	local tag = Instance.new("ObjectValue")
	tag.Name = CREATOR_TAG
	tag.Value = killer
	tag.Parent = victimHumanoid
	task.delay(TAG_LIFETIME, function()
		if tag.Parent then
			tag:Destroy()
		end
	end)
	return tag
end

-- Starts watching for kills made by `player`.
function Kill.Track(player, callback)
	assert(typeof(player) == "Instance" and player:IsA("Player"), "Kill.Track requires a Player")
	assert(type(callback) == "function", "Kill.Track requires a callback function")

	ensureScanning()

	local callbacks = trackers[player]
	if not callbacks then
		callbacks = {}
		trackers[player] = callbacks
	end

	local handle = {}
	callbacks[handle] = callback

	function handle.Stop(_self)
		local set = trackers[player]
		if set then
			set[handle] = nil
			if next(set) == nil then
				trackers[player] = nil
			end
		end
	end

	return handle
end

return Kill
