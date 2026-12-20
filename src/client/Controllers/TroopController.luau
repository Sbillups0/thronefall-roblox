--!strict
-- TroopController: Squad command panel + hotkeys. Renders server SquadState (owned squads only) and sends
-- TroopCommand intents. Keys: R rally at cursor, F follow, G hold, T cycle selected squad (All / each squad).
-- Gamepad: DPad Up rally (in front of hero), Left follow, Right hold, Down cycle. Panel buttons work on touch.
-- Debug: `/troopstress` in chat (Studio only) spawns the M3 perf stress test.
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local TextChatService = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")
local Net = require(game:GetService("ReplicatedStorage").Shared.Net)

local TroopController = {}

local player = Players.LocalPlayer
local squads: { any } = {}
local selected = "All"
local panel: Frame
local list: Frame
local markers: { [string]: BasePart } = {}

local COMMAND_KEYS = { Rally = "R", Follow = "F", Hold = "G" }

local function root(): BasePart?
	local char = player.Character
	return char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function cursorPoint(): Vector3?
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	local m = UserInputService:GetMouseLocation()
	local ray = cam:ViewportPointToRay(m.X, m.Y)
	local exclude: { Instance } = {}
	for _, n in { "Troops", "Enemies" } do
		local f = workspace:FindFirstChild(n)
		if f then
			table.insert(exclude, f)
		end
	end
	if player.Character then
		table.insert(exclude, player.Character)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
	return hit and hit.Position
end

local function send(cmd: string, useCursor: boolean)
	local pos: Vector3? = nil
	if cmd == "Rally" then
		local r = root()
		if not r then
			return
		end
		pos = if useCursor then cursorPoint() else nil
		pos = pos or (r.Position + r.CFrame.LookVector * 8)
	end
	Net.event("TroopCommand"):FireServer(selected, cmd, pos)
end

local function button(parent: Instance, text: string, size: UDim2, order: number): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.LayoutOrder = order
	b.BackgroundColor3 = Color3.fromRGB(40, 40, 50)
	b.BackgroundTransparency = 0.2
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 14
	b.Text = text
	b.Parent = parent
	return b
end

local function render()
	for _, c in list:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	panel.Visible = #squads > 0
	local found = selected == "All"
	local rows = { { Id = "All", Text = `All squads ({#squads})` } }
	for _, s in squads do
		found = found or s.Id == selected
		table.insert(rows, { Id = s.Id, Text = `{s.Label}  {s.Alive}/{s.Size}  {s.Command}` })
	end
	if not found then
		selected = "All"
	end
	for i, row in rows do
		local b = button(list, row.Text, UDim2.new(1, 0, 0, 24), i)
		b.TextXAlignment = Enum.TextXAlignment.Left
		b.BackgroundColor3 = if row.Id == selected
			then Color3.fromRGB(70, 110, 200)
			else Color3.fromRGB(30, 30, 38)
		b.Activated:Connect(function()
			selected = row.Id
			render()
		end)
	end

	-- Rally/Hold anchor markers (local only, not queryable).
	local seen = {}
	for _, s in squads do
		if s.Anchor then
			seen[s.Id] = true
			local m = markers[s.Id]
			if not m then
				local p = Instance.new("Part")
				p.Shape = Enum.PartType.Cylinder
				p.Size = Vector3.new(0.2, 3, 3)
				p.Anchored = true
				p.CanCollide = false
				p.CanQuery = false
				p.CanTouch = false
				p.Material = Enum.Material.Neon
				p.Transparency = 0.4
				p.Parent = workspace.CurrentCamera
				markers[s.Id] = p
				m = p
			end
			local mk = m :: BasePart
			mk.Color = if s.Command == "Rally"
				then Color3.fromRGB(90, 160, 255)
				else Color3.fromRGB(255, 200, 80)
			mk.CFrame = CFrame.new(s.Anchor + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.pi / 2)
		end
	end
	for id, m in markers do
		if not seen[id] then
			m:Destroy()
			markers[id] = nil
		end
	end
end

local function cycle()
	local ids = { "All" }
	for _, s in squads do
		table.insert(ids, s.Id)
	end
	local i = table.find(ids, selected) or 1
	selected = ids[i % #ids + 1]
	render()
end

function TroopController:Init(_registry: { [string]: any })
	local gui = Instance.new("ScreenGui")
	gui.Name = "Squads"
	gui.ResetOnSpawn = false
	gui.Parent = player:WaitForChild("PlayerGui")

	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0, 1)
	panel.Position = UDim2.new(0, 8, 1, -8)
	panel.Size = UDim2.fromOffset(260, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.BackgroundColor3 = Color3.new(0, 0, 0)
	panel.BackgroundTransparency = 0.5
	panel.Visible = false
	panel.Parent = gui
	local pad = Instance.new("UIPadding")
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 6), UDim.new(0, 6)
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 6), UDim.new(0, 6)
	pad.Parent = panel
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 4)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = panel

	list = Instance.new("Frame")
	list.BackgroundTransparency = 1
	list.Size = UDim2.new(1, 0, 0, 0)
	list.AutomaticSize = Enum.AutomaticSize.Y
	list.LayoutOrder = 1
	list.Parent = panel
	local listLayout = layout:Clone()
	listLayout.Padding = UDim.new(0, 2)
	listLayout.Parent = list

	local bar = Instance.new("Frame")
	bar.BackgroundTransparency = 1
	bar.Size = UDim2.new(1, 0, 0, 30)
	bar.LayoutOrder = 2
	bar.Parent = panel
	local barLayout = Instance.new("UIListLayout")
	barLayout.FillDirection = Enum.FillDirection.Horizontal
	barLayout.Padding = UDim.new(0, 4)
	barLayout.SortOrder = Enum.SortOrder.LayoutOrder
	barLayout.Parent = bar
	for i, cmd in { "Rally", "Follow", "Hold" } do
		local b = button(bar, `{cmd} [{COMMAND_KEYS[cmd]}]`, UDim2.new(1 / 3, -3, 1, 0), i)
		b.Activated:Connect(function()
			send(cmd, false) -- clicking UI: rally in front of the hero, not under the button
		end)
	end
end

function TroopController:Start()
	Net.event("SquadState").OnClientEvent:Connect(function(list_)
		squads = list_
		render()
	end)

	local function bind(name: string, fn: () -> (), ...: Enum.KeyCode)
		ContextActionService:BindAction(name, function(_n, state, _input)
			if state == Enum.UserInputState.Begin and #squads > 0 then
				fn()
				return Enum.ContextActionResult.Sink
			end
			return Enum.ContextActionResult.Pass
		end, false, ...)
	end
	bind("TroopRally", function()
		send("Rally", UserInputService:GetLastInputType() ~= Enum.UserInputType.Gamepad1)
	end, Enum.KeyCode.R, Enum.KeyCode.DPadUp)
	bind("TroopFollow", function()
		send("Follow", false)
	end, Enum.KeyCode.F, Enum.KeyCode.DPadLeft)
	bind("TroopHold", function()
		send("Hold", false)
	end, Enum.KeyCode.G, Enum.KeyCode.DPadRight)
	bind("TroopCycle", cycle, Enum.KeyCode.T, Enum.KeyCode.DPadDown)

	local cmd = Instance.new("TextChatCommand")
	cmd.Name = "TroopStressCommand"
	cmd.PrimaryAlias = "/troopstress"
	cmd.Triggered:Connect(function()
		Net.event("DebugTroopStress"):FireServer()
	end)
	cmd.Parent = TextChatService
end

return TroopController
