--[[
	ClientSync.lua

	Internal client-facing surface: builds read-only stat snapshots, pushes
	them through StatsChanged, and answers the rate-limited RequestStats
	remote. Internal: only IdentityProvider may require this module.

	Zero-trust: clients can only READ their own stats here; there is no path
	that mutates identity state.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Professions = require(script.Parent:WaitForChild("Professions.shared"))
local Sessions = require(script.Parent:WaitForChild("Sessions.shared"))
local Util = require(script.Parent:WaitForChild("Util.shared"))

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants.shared"))
local Remotes = require(sharedRoot:WaitForChild("Remotes.shared"))

local ClientSync = {}

local statsCooldown = {} -- [Player] = os.clock() of the last RequestStats call

function ClientSync.buildStats(session)
	local key = Sessions.getActiveKey(session)
	local record, professionName = Sessions.getRecordForKey(session, key)
	if not record then
		key = Sessions.BASE_KEY
		record, professionName = Sessions.getRecordForKey(session, Sessions.BASE_KEY)
	end
	local config = Professions.getOrFallback(professionName)
	local atMax = record.Level >= config.MaxLevel
	return {
		Profession = professionName,
		IsBaseProfession = key == Sessions.BASE_KEY,
		UUID = key ~= Sessions.BASE_KEY and key or nil,
		Level = record.Level,
		Exp = record.Exp,
		ExpRequired = if atMax then nil else Professions.getExpRequirement(config, record.Level),
		MaxLevel = config.MaxLevel,
	}
end

function ClientSync.push(player)
	local session = Sessions.get(player)
	if not session then
		return
	end
	Remotes.StatsChanged:FireClient(player, ClientSync.buildStats(session))
end

Remotes.RequestStats.OnServerInvoke = function(player)
	if not Util.isPlayer(player) then
		return nil
	end
	local now = os.clock()
	local last = statsCooldown[player]
	if last and (now - last) < Constants.REQUEST_STATS_COOLDOWN then
		return nil
	end
	statsCooldown[player] = now
	local session = Sessions.get(player)
	return if session then ClientSync.buildStats(session) else nil
end

Players.PlayerRemoving:Connect(function(player)
	statsCooldown[player] = nil
end)

return ClientSync
