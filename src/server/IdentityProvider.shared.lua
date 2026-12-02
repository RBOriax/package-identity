--[[
	IdentityProvider.shared.lua

	Legacy name for the Identity package's central API. This is a thin
	forwarder: it returns the IdentityAPI module itself, so every existing
	require of "IdentityProvider.shared" keeps working with the same methods,
	signals, and state. New code should require "IdentityAPI.shared".
]]

return require(script.Parent:WaitForChild("IdentityAPI.shared"))
