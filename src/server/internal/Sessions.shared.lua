--[[
	Sessions.lua

	Internal per-player session state: the loaded data table, the live
	backpack key, connections, and the pre-save hooks. Internal: only
	IdentityProvider may require this module.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Util = require(script.Parent:WaitForChild("Util.shared"))

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Constants = require(sharedRoot:WaitForChild("Constants.shared"))

local Sessions = {}

-- Internal backpack key for the base "player" profession.
Sessions.BASE_KEY = "__base"

local sessions = {} -- [Player] = { data, liveKey, connections }
local saveHooks = {} -- functions(player) run synchronously before save snapshots

function Sessions.get(player)
	return sessions[player]
end

function Sessions.getOrWarn(player, methodName)
	if not Util.isPlayer(player) then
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

function Sessions.create(player, data)
	local session = {
		data = data,
		liveKey = Sessions.BASE_KEY,
		connections = {},
	}
	sessions[player] = session
	return session
end

-- Disconnects and forgets the session. Returns it for a final save snapshot.
function Sessions.destroy(player)
	local session = sessions[player]
	if not session then
		return nil
	end
	for _, connection in ipairs(session.connections) do
		connection:Disconnect()
	end
	sessions[player] = nil
	return session
end

-- Returns (record, professionName) for a backpack key (identity UUID or BASE_KEY).
function Sessions.getRecordForKey(session, key)
	if key == Sessions.BASE_KEY then
		return session.data.BaseProfession, Constants.BASE_PROFESSION_NAME
	end
	local identity = session.data.IdentityData[key]
	return identity, identity and identity.ClassType or nil
end

function Sessions.getActiveKey(session)
	return session.data.ActiveIdentityUUID or Sessions.BASE_KEY
end

function Sessions.getActiveProfessionName(session)
	local _, name = Sessions.getRecordForKey(session, Sessions.getActiveKey(session))
	return name or Constants.BASE_PROFESSION_NAME
end

function Sessions.registerSaveHook(hook)
	assert(type(hook) == "function", "RegisterSaveHook requires a function")
	table.insert(saveHooks, hook)
end

function Sessions.runSaveHooks(player)
	for _, hook in ipairs(saveHooks) do
		local ok, err = pcall(hook, player)
		if not ok then
			warn(("[IdentityProvider] Save hook failed for %s: %s"):format(player.Name, tostring(err)))
		end
	end
end

return Sessions
