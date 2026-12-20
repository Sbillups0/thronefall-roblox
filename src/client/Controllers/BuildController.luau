--!strict
-- BuildController: During day, shows a build/upgrade panel for the nearest BuildSpot within range.
-- Options come from the spot's Categories attribute + Config.Towers (plus owned gacha variants); sends
-- RequestBuild/RequestUpgrade intents.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local Shared = game:GetService("ReplicatedStorage").Shared
local Towers = require(Shared.Config.Towers)
local Net = require(Shared.Net)

local RANGE = 15
local POLL = 0.2

local BuildController = {}

local player = Players.LocalPlayer
local hud: any
local inventory: any
local panel: Frame
local currentKey = ""

local function spotPart(inst: Instance): BasePart?
	if inst:IsA("BasePart") then
		return inst
	elseif inst:IsA("Model") then
		return inst.PrimaryPart
	end
	return nil
end

local function nearestSpot(): Instance?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		return nil
	end
	local best, bestDist = nil, RANGE
	for _, inst in CollectionService:GetTagged("BuildSpot") do
		local part = spotPart(inst)
		if part then
			local d = part.Position - root.Position
			local dist = Vector3.new(d.X, 0, d.Z).Magnitude
			if dist <= bestDist then
				best, bestDist = inst, dist
			end
		end
	end
	return best
end

local function button(text: string, enabled: boolean, onClick: () -> ())
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 34)
	b.BackgroundColor3 = if enabled then Color3.fromRGB(40, 110, 60) else Color3.fromRGB(70, 70, 70)
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 16
	b.Text = text
	b.Parent = panel
	b.Activated:Connect(onClick)
end

function BuildController:Init(registry: { [string]: any })
	hud = registry.HudController
	inventory = registry.InventoryController
	local gui = Instance.new("ScreenGui")
	gui.Name = "Build"
	gui.ResetOnSpawn = false
	gui.Parent = player:WaitForChild("PlayerGui")
	panel = Instance.new("Frame")
	panel.Size = UDim2.fromOffset(240, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.Position = UDim2.new(1, -16, 0.5, 0)
	panel.AnchorPoint = Vector2.new(1, 0.5)
	panel.BackgroundTransparency = 1
	panel.Visible = false
	panel.Parent = gui
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.Parent = panel
end

function BuildController:_refresh()
	local state = hud:GetState()
	local spot = if state.Phase == "Day" then nearestSpot() else nil
	if not spot then
		panel.Visible = false
		currentKey = ""
		return
	end
	local spotId = spot:GetAttribute("SpotId")
	local built = spot:GetAttribute("StructureId")
	local level = spot:GetAttribute("Level")
	local cats = spot:GetAttribute("Categories")
	if type(spotId) ~= "string" or type(cats) ~= "string" then
		panel.Visible = false
		return
	end
	local gold = state.Gold or 0
	local key = `{spotId}|{built}|{level}|{gold}|{inventory:GetVersion()}`
	panel.Visible = true
	if key == currentKey then
		return
	end
	currentKey = key
	for _, c in panel:GetChildren() do
		if c:IsA("GuiButton") then
			c:Destroy()
		end
	end

	if type(built) == "string" and built ~= "" and type(level) == "number" then
		local levels = Towers[built].Levels
		if level >= #levels then
			button(`{built} L{level} (max)`, false, function() end)
		else
			local cost = levels[level + 1].Cost
			button(`Upgrade {built} → L{level + 1} ({cost}g)`, gold >= cost, function()
				Net.event("RequestUpgrade"):FireServer(spotId)
			end)
		end
		return
	end
	local allowed = {}
	for _, c in string.split(cats, ",") do
		allowed[string.match(c, "^%s*(.-)%s*$") or c] = true
	end
	local ids = {}
	for id in Towers do
		table.insert(ids, id)
	end
	table.sort(ids)
	for _, id in ids do
		local def = Towers[id]
		if allowed[def.Category] and (not def.BaseOf or inventory:Owns(id)) then
			local cost = def.Levels[1].Cost
			button(`Build {id} ({cost}g)`, gold >= cost, function()
				Net.event("RequestBuild"):FireServer(spotId, id)
			end)
		end
	end
end

function BuildController:Start()
	while true do
		task.wait(POLL)
		self:_refresh()
	end
end

return BuildController
