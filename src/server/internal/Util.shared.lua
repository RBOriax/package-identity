--[[
	Util.lua

	Small generic helpers shared by the Identity server modules. Internal:
	only the Identity package itself may require this module.
]]

local Util = {}

function Util.deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, child in pairs(value) do
		copy[key] = Util.deepCopy(child)
	end
	return copy
end

function Util.isPlayer(value)
	return typeof(value) == "Instance" and value:IsA("Player")
end

-- Reduces any value to a clean, duplicate-free array of non-empty strings.
function Util.sanitizeNameList(list)
	local names, seen = {}, {}
	if type(list) == "table" then
		for _, name in ipairs(list) do
			if type(name) == "string" and name ~= "" and not seen[name] then
				seen[name] = true
				table.insert(names, name)
			end
		end
	end
	return names
end

return Util
