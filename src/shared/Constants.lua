--[[
	Constants.lua

	Shared configuration for the Identity package. These values replicate to
	the client for DISPLAY purposes only -- the server never trusts a client
	with any of them and re-validates everything server-side.
]]

local Constants = {
	-- Package
	PACKAGE_NAME = "Identity",
	PACKAGE_VERSION = "0.1.1",

	-- Professions
	BASE_PROFESSION_NAME = "player", -- the untradable default profession
	DEFAULT_EXP_PER_LEVEL = 100, -- fallback when a profession config is missing

	-- Base profession passive EXP
	BASE_EXP_PER_SECOND = 1,
	BASE_EXP_PER_LEVEL = 86400, -- exactly one real-time day per level
	BASE_EXP_SYNC_INTERVAL = 300, -- bulk update flush interval (five minutes)

	-- Persistence
	DATASTORE_NAME = "IdentityData_v1",
	DATASTORE_RETRIES = 3,
	DATASTORE_RETRY_DELAY = 2, -- seconds, doubled after every failed attempt
	AUTOSAVE_INTERVAL = 120, -- seconds between autosave snapshots

	-- Isolated backpacks (both folders live in ServerStorage)
	BACKPACK_STORAGE_FOLDER = "IdentityBackpacks", -- per-identity holding folders
	TOOL_TEMPLATE_FOLDER = "IdentityTools", -- tool templates used to rehydrate saved backpacks

	-- Remotes
	REMOTES_FOLDER_NAME = "Remotes",
	REMOTE_STATS_CHANGED = "StatsChanged",
	REMOTE_REQUEST_STATS = "RequestStats",
	REQUEST_STATS_COOLDOWN = 1, -- seconds a client must wait between stat reads

	-- Humanoid defaults restored when a profession does not override them
	DEFAULT_HUMANOID_STATS = {
		WalkSpeed = 16,
		JumpPower = 50,
		MaxHealth = 100,
	},
}

return Constants
