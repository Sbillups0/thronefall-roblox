--!strict
-- InputController: Maps input to hero attack/ability intents. Mouse aims at the cursor; gamepad/touch auto-aim at
-- the nearest enemy in range. Hold attack to auto-swing at the weapon's AttackRate (server re-validates).
-- Debug: `/equip <ItemId>` in chat sends EquipItem (server only honors it in Studio / for the owner).
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")
local Net = require(game:GetService("ReplicatedStorage").Shared.Net)

local AUTO_AIM_RANGE = 45

local InputController = {}

local player = Players.LocalPlayer
local state: any = nil -- last HeroState
local holding = false
local nextSend = 0
local usingMouse = UserInputService.MouseEnabled

local function root(): BasePart?
	local char = player.Character
	return char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function nearestEnemy(from: Vector3, range: number): Vector3?
	local folder = workspace:FindFirstChild("Enemies")
	if not folder then
		return nil
	end
	local best: Vector3?, bestD = nil, range
	for _, e in folder:GetChildren() do
		if e:IsA("BasePart") then
			local d = (e.Position - from).Magnitude
			if d < bestD then
				best, bestD = e.Position, d
			end
		end
	end
	return best
end

local function cursorPoint(): Vector3?
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	local m = UserInputService:GetMouseLocation()
	local ray = cam:ViewportPointToRay(m.X, m.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character :: Instance }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
	return hit and hit.Position
end

-- World point the player is aiming at.
local function aimPoint(r: BasePart): Vector3
	if usingMouse then
		local p = cursorPoint()
		if p then
			return p
		end
	end
	local range = if state then math.max(state.Range + 5, 15) else AUTO_AIM_RANGE
	return nearestEnemy(r.Position, range) or (r.Position + r.CFrame.LookVector * 10)
end

local function onAttack(_name: string, inputState: Enum.UserInputState, _input: InputObject)
	holding = inputState == Enum.UserInputState.Begin
	return Enum.ContextActionResult.Pass
end

local function castSlot(slot: number)
	return function(_name: string, inputState: Enum.UserInputState, _input: InputObject)
		if inputState ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		local r = root()
		if r and state and state.Abilities[slot] then
			Net.event("HeroAbility"):FireServer(slot, aimPoint(r))
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end
end

function InputController:Init(_registry: { [string]: any }) end

function InputController:Start()
	Net.event("HeroState").OnClientEvent:Connect(function(s)
		state = s
	end)
	UserInputService.LastInputTypeChanged:Connect(function(t)
		usingMouse = t == Enum.UserInputType.MouseButton1
			or t == Enum.UserInputType.MouseMovement
			or t == Enum.UserInputType.Keyboard
	end)

	ContextActionService:BindAction(
		"HeroAttack",
		onAttack,
		true,
		Enum.UserInputType.MouseButton1,
		Enum.KeyCode.ButtonR2
	)
	ContextActionService:BindAction("HeroAbility1", castSlot(1), true, Enum.KeyCode.Q, Enum.KeyCode.ButtonL1)
	ContextActionService:BindAction("HeroAbility2", castSlot(2), true, Enum.KeyCode.E, Enum.KeyCode.ButtonR1)
	ContextActionService:SetTitle("HeroAttack", "Atk")
	ContextActionService:SetTitle("HeroAbility1", "1")
	ContextActionService:SetTitle("HeroAbility2", "2")

	RunService.Heartbeat:Connect(function()
		if not holding or not state then
			return
		end
		local now = os.clock()
		local r = root()
		if now < nextSend or not r then
			return
		end
		local dir = aimPoint(r) - r.Position
		dir = Vector3.new(dir.X, 0, dir.Z)
		if dir.Magnitude < 0.1 then
			dir = r.CFrame.LookVector
		end
		nextSend = now + 1 / state.AttackRate
		Net.event("HeroAttack"):FireServer(dir.Unit)
	end)

	local cmd = Instance.new("TextChatCommand")
	cmd.Name = "EquipCommand"
	cmd.PrimaryAlias = "/equip"
	cmd.Triggered:Connect(function(_source, text)
		local id = string.match(text, "^/equip%s+(%w+)")
		if id then
			Net.event("EquipItem"):FireServer(id)
		end
	end)
	cmd.Parent = TextChatService
end

return InputController
