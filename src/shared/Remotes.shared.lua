--[[
	Remotes.lua

	Single definition point for the package's remote objects. The server
	creates them under the shared Identity folder; clients wait for them.

	Zero-trust surface: the client can only LISTEN to StatsChanged and READ
	its own stats through RequestStats. There is intentionally no remote that
	lets a client mutate identity state.
]]

local RunService = game:GetService("RunService")

local Constants = require(script.Parent:WaitForChild("Constants.shared"))

local root = script.Parent

local Remotes = {}

local function getOrCreate(className, name, parent)
	local existing = parent:FindFirstChild(name)
	if existing then
		return existing
	end
	local instance = Instance.new(className)
	instance.Name = name
	instance.Parent = parent
	return instance
end

if RunService:IsServer() then
	local folder = getOrCreate("Folder", Constants.REMOTES_FOLDER_NAME, root)
	Remotes.StatsChanged = getOrCreate("RemoteEvent", Constants.REMOTE_STATS_CHANGED, folder)
	Remotes.RequestStats = getOrCreate("RemoteFunction", Constants.REMOTE_REQUEST_STATS, folder)
else
	local folder = root:WaitForChild(Constants.REMOTES_FOLDER_NAME)
	Remotes.StatsChanged = folder:WaitForChild(Constants.REMOTE_STATS_CHANGED)
	Remotes.RequestStats = folder:WaitForChild(Constants.REMOTE_REQUEST_STATS)
end

return Remotes
