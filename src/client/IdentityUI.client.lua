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
local Remotes = require(sharedRoot:WaitForChild("Remotes"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- HUD construction --------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "IdentityHud"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true

local panel = Instance.new("Frame")
panel.Name = "Panel"
panel.AnchorPoint = Vector2.new(0, 1)
panel.Position = UDim2.new(0, 16, 1, -16)
panel.Size = UDim2.fromOffset(250, 92)
panel.BackgroundColor3 = Color3.fromRGB(24, 26, 32)
panel.BackgroundTransparency = 0.2
panel.BorderSizePixel = 0
panel.Parent = screenGui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 8)
panelCorner.Parent = panel

local professionLabel = Instance.new("TextLabel")
professionLabel.Name = "Profession"
professionLabel.Position = UDim2.fromOffset(12, 8)
professionLabel.Size = UDim2.new(1, -24, 0, 24)
professionLabel.BackgroundTransparency = 1
professionLabel.Font = Enum.Font.GothamBold
professionLabel.TextSize = 18
professionLabel.TextColor3 = Color3.fromRGB(240, 240, 245)
professionLabel.TextXAlignment = Enum.TextXAlignment.Left
professionLabel.Text = "Loading..."
professionLabel.Parent = panel

local levelLabel = Instance.new("TextLabel")
levelLabel.Name = "Level"
levelLabel.Position = UDim2.fromOffset(12, 34)
levelLabel.Size = UDim2.new(1, -24, 0, 18)
levelLabel.BackgroundTransparency = 1
levelLabel.Font = Enum.Font.Gotham
levelLabel.TextSize = 14
levelLabel.TextColor3 = Color3.fromRGB(190, 195, 205)
levelLabel.TextXAlignment = Enum.TextXAlignment.Left
levelLabel.Text = ""
levelLabel.Parent = panel

local barBack = Instance.new("Frame")
barBack.Name = "ExpBar"
barBack.Position = UDim2.new(0, 12, 1, -28)
barBack.Size = UDim2.new(1, -24, 0, 16)
barBack.BackgroundColor3 = Color3.fromRGB(45, 48, 58)
barBack.BorderSizePixel = 0
barBack.Parent = panel

local barBackCorner = Instance.new("UICorner")
barBackCorner.CornerRadius = UDim.new(0, 6)
barBackCorner.Parent = barBack

local barFill = Instance.new("Frame")
barFill.Name = "Fill"
barFill.Size = UDim2.new(0, 0, 1, 0)
barFill.BackgroundColor3 = Color3.fromRGB(90, 170, 255)
barFill.BorderSizePixel = 0
barFill.Parent = barBack

local barFillCorner = Instance.new("UICorner")
barFillCorner.CornerRadius = UDim.new(0, 6)
barFillCorner.Parent = barFill

local expLabel = Instance.new("TextLabel")
expLabel.Name = "ExpText"
expLabel.Size = UDim2.new(1, 0, 1, 0)
expLabel.BackgroundTransparency = 1
expLabel.Font = Enum.Font.Gotham
expLabel.TextSize = 12
expLabel.TextColor3 = Color3.fromRGB(240, 240, 245)
expLabel.Text = ""
expLabel.Parent = barBack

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
