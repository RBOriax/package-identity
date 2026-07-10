--[[
	Walk.lua

	Shared EXP building block: monitors server-side movement for one player
	and fires a callback every time a distance threshold is covered. This
	module never awards EXP itself -- profession scripts decide what each
	trigger is worth.

	Zero-trust: distance is measured on the server from the character's real
	position, gated to grounded, deliberate movement, and capped per physics
	step so teleports and speed exploits do not count.

	Usage:
	  local handle = Walk.Track(player, studsPerTrigger, callback)
	  handle:Stop()
]]

local RunService = game:GetService("RunService")

assert(RunService:IsServer(), "the Walk EXP module is server-only")

local STEP_TOLERANCE = 3 -- multiples of WalkSpeed per step before movement is discarded
local CREDIT_TOLERANCE = 1.1 -- credited distance per step is capped near WalkSpeed

local Walk = {}

function Walk.Track(player, studsPerTrigger, callback)
	assert(typeof(player) == "Instance" and player:IsA("Player"), "Walk.Track requires a Player")
	assert(type(studsPerTrigger) == "number" and studsPerTrigger > 0, "Walk.Track requires a positive studs threshold")
	assert(type(callback) == "function", "Walk.Track requires a callback function")

	local handle = {}
	local lastPosition = nil
	local accumulated = 0
	local connections = {}

	table.insert(
		connections,
		RunService.Heartbeat:Connect(function(deltaTime)
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if not humanoid or not root or humanoid.Health <= 0 then
				lastPosition = nil
				return
			end

			local position = root.Position
			local previous = lastPosition
			lastPosition = position
			if not previous then
				return
			end

			-- Grounded, deliberate movement only: not seated (vehicles do not
			-- count as walking), not airborne, and actively moving.
			if
				humanoid.SeatPart
				or humanoid.FloorMaterial == Enum.Material.Air
				or humanoid.MoveDirection.Magnitude <= 0
			then
				return
			end

			local step = ((position - previous) * Vector3.new(1, 0, 1)).Magnitude
			local speedCap = math.max(humanoid.WalkSpeed, 1) * deltaTime
			if step > speedCap * STEP_TOLERANCE then
				return -- teleport or physics glitch; do not count it at all
			end

			-- Zero-trust crediting: clients own their character physics, so a
			-- speed exploiter can move faster than WalkSpeed while staying
			-- under the teleport threshold. Credit each step at no more than
			-- the humanoid's real WalkSpeed so exploiting earns nothing.
			accumulated += math.min(step, speedCap * CREDIT_TOLERANCE)
			while accumulated >= studsPerTrigger do
				accumulated -= studsPerTrigger
				task.spawn(callback)
			end
		end)
	)

	table.insert(
		connections,
		player.CharacterAdded:Connect(function()
			lastPosition = nil
		end)
	)

	function handle.Stop(_self)
		for _, connection in ipairs(connections) do
			connection:Disconnect()
		end
		table.clear(connections)
	end

	return handle
end

return Walk
