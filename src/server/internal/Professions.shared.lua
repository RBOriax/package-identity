--[[
	Professions.lua

	Internal profession registry: configurations, EXP requirements, and the
	level-up math. Internal: only IdentityProvider may require this module;
	profession scripts go through IdentityProvider:RegisterProfession.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants.shared"))

local Professions = {}

local registry = {} -- [name] = registered profession config

local FALLBACK_CONFIG = {
	MaxLevel = math.huge,
	ExpPerLevel = Constants.DEFAULT_EXP_PER_LEVEL,
}

function Professions.register(name, config)
	assert(type(name) == "string" and name ~= "", "RegisterProfession requires a non-empty name")
	assert(type(config) == "table", "RegisterProfession requires a config table")
	assert(
		type(config.MaxLevel) == "number" and config.MaxLevel >= 1,
		("profession %q must export a numeric MaxLevel"):format(name)
	)

	if registry[name] then
		warn(("[IdentityProvider] Profession %q registered twice; keeping the newest config"):format(name))
	end

	local stored = {}
	for key, value in pairs(config) do
		stored[key] = value
	end
	stored.Name = name
	registry[name] = stored
	return stored
end

function Professions.get(name)
	return registry[name]
end

function Professions.getOrFallback(name)
	return registry[name] or FALLBACK_CONFIG
end

function Professions.names()
	local names = {}
	for name in pairs(registry) do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

function Professions.getExpRequirement(config, level)
	if type(config.GetExpRequirement) == "function" then
		local ok, result = pcall(config.GetExpRequirement, level)
		if ok and type(result) == "number" and result > 0 then
			return result
		end
	end
	return config.ExpPerLevel or Constants.DEFAULT_EXP_PER_LEVEL
end

-- Bound on loop iterations per grant for dynamic requirements, so hostile
-- EXP values (corrupt saves, buggy trade injections) cannot stall the server.
local MAX_LEVEL_UPS_PER_GRANT = 1000

-- Adds EXP to a record, levelling up within the config's MaxLevel hard cap.
-- Returns true when the record changed.
function Professions.grantExp(record, config, amount)
	if type(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return false
	end
	if record.Level >= config.MaxLevel then
		return false -- MaxLevel is a hard cap; overflow EXP is discarded
	end

	record.Exp += math.floor(amount)

	if type(config.GetExpRequirement) ~= "function" then
		-- Flat requirement: level up arithmetically, in constant time even
		-- for absurd EXP values.
		local required = Professions.getExpRequirement(config, record.Level)
		local levels = math.min(math.floor(record.Exp / required), config.MaxLevel - record.Level)
		record.Exp -= levels * required
		record.Level += levels
	else
		-- Dynamic requirements need the loop; bound it defensively.
		local required = Professions.getExpRequirement(config, record.Level)
		local levelUps = 0
		while record.Exp >= required and record.Level < config.MaxLevel do
			if levelUps >= MAX_LEVEL_UPS_PER_GRANT then
				warn("[IdentityProvider] EXP grant exceeded the level-up bound; discarding the overflow")
				record.Exp = math.min(record.Exp, required - 1)
				break
			end
			record.Exp -= required
			record.Level += 1
			levelUps += 1
			required = Professions.getExpRequirement(config, record.Level)
		end
	end

	if record.Level >= config.MaxLevel then
		record.Exp = 0
	end
	return true
end

return Professions
