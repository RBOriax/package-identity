--[[
	IdentityUI.client.lua

	Zero-trust client: this script is PURELY visual. It renders whatever
	stats the server pushes through StatsChanged and performs one read-only
	RequestStats call on start-up. It never asks the server to change state;
	every gameplay decision and every validation happens on the server.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local sharedRoot = ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Identity")
local Remotes = require(sharedRoot:WaitForChild("Remotes.shared"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- HUD construction --------------------------------------------------------------

local function create(className, props, parent)
	local instance = Instance.new(className)
	for key, value in pairs(props) do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local screenGui = create("ScreenGui", { Name = "IdentityHud", ResetOnSpawn = false, IgnoreGuiInset = true })

local panel = create("Frame", {
	Name = "Panel",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 16, 1, -16),
	Size = UDim2.fromOffset(250, 92),
	BackgroundColor3 = Color3.fromRGB(24, 26, 32),
	BackgroundTransparency = 0.2,
	BorderSizePixel = 0,
}, screenGui)
create("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)

local professionLabel = create("TextLabel", {
	Name = "Profession",
	Position = UDim2.fromOffset(12, 8),
	Size = UDim2.new(1, -24, 0, 24),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 18,
	TextColor3 = Color3.fromRGB(240, 240, 245),
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "Loading...",
}, panel)

local levelLabel = create("TextLabel", {
	Name = "Level",
	Position = UDim2.fromOffset(12, 34),
	Size = UDim2.new(1, -24, 0, 18),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 14,
	TextColor3 = Color3.fromRGB(190, 195, 205),
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "",
}, panel)

local barBack = create("Frame", {
	Name = "ExpBar",
	Position = UDim2.new(0, 12, 1, -28),
	Size = UDim2.new(1, -24, 0, 16),
	BackgroundColor3 = Color3.fromRGB(45, 48, 58),
	BorderSizePixel = 0,
}, panel)
create("UICorner", { CornerRadius = UDim.new(0, 6) }, barBack)

local barFill = create("Frame", {
	Name = "Fill",
	Size = UDim2.new(0, 0, 1, 0),
	BackgroundColor3 = Color3.fromRGB(90, 170, 255),
	BorderSizePixel = 0,
}, barBack)
create("UICorner", { CornerRadius = UDim.new(0, 6) }, barFill)

local expLabel = create("TextLabel", {
	Name = "ExpText",
	Size = UDim2.new(1, 0, 1, 0),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 12,
	TextColor3 = Color3.fromRGB(240, 240, 245),
	Text = "",
}, barBack)

-- Rendering ----------------------------------------------------------------------

local function render(stats)
	if type(stats) ~= "table" then
		return
	end

	professionLabel.Text = tostring(stats.Profession)

	local maxLevelSuffix = if stats.MaxLevel == math.huge then "" else (" / " .. tostring(stats.MaxLevel))
	levelLabel.Text = ("Level %d%s"):format(stats.Level, maxLevelSuffix)

	if stats.ExpRequired then
		local alpha = math.clamp(stats.Exp / stats.ExpRequired, 0, 1)
		barFill.Size = UDim2.new(alpha, 0, 1, 0)
		expLabel.Text = ("%d / %d EXP"):format(stats.Exp, stats.ExpRequired)
	else
		barFill.Size = UDim2.new(1, 0, 1, 0)
		expLabel.Text = "MAX LEVEL"
	end
end

Remotes.StatsChanged.OnClientEvent:Connect(render)
screenGui.Parent = playerGui

-- One read-only fetch to cover stats the server pushed before this script ran.
task.spawn(function()
	local ok, stats = pcall(function()
		return Remotes.RequestStats:InvokeServer()
	end)
	if ok and stats then
		render(stats)
	end
end)
