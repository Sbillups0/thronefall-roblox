--!strict
-- HudController: Minimal M1 HUD: phase/night, gold, Keep HP, enemies left, ready button + co-op timer, result, toasts.
-- Renders server MatchState snapshots only; sends ReadyForNight intent.
-- Ready up: hold N / gamepad Y for READY_HOLD seconds, click the button, or hold the Keep's prompt (server-side).
local Players = game:GetService("Players")
local ContextActionService = game:GetService("ContextActionService")
local RunService = game:GetService("RunService")
local Net = require(game:GetService("ReplicatedStorage").Shared.Net)

local READY_HOLD = 0.6

local HudController = {}

local player = Players.LocalPlayer
local state: { [string]: any } = {}
local top: TextLabel
local readyButton: TextButton
local readyFill: Frame
local holdStart: number? -- os.clock() when the ready key went down
local sentReady = false -- one intent per hold
local result: TextLabel
local toast: TextLabel
local toastToken = 0

local function label(parent: Instance, name: string, size: UDim2, pos: UDim2, textSize: number): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.Size = size
	l.Position = pos
	l.AnchorPoint = Vector2.new(0.5, 0)
	l.BackgroundColor3 = Color3.new(0, 0, 0)
	l.BackgroundTransparency = 0.4
	l.TextColor3 = Color3.new(1, 1, 1)
	l.Font = Enum.Font.GothamBold
	l.TextSize = textSize
	l.Parent = parent
	return l
end

function HudController:Init(_registry: { [string]: any })
	local gui = Instance.new("ScreenGui")
	gui.Name = "Hud"
	gui.ResetOnSpawn = false
	gui.Parent = player:WaitForChild("PlayerGui")

	top = label(gui, "Top", UDim2.fromOffset(560, 36), UDim2.new(0.5, 0, 0, 8), 18)
	result = label(gui, "Result", UDim2.fromOffset(420, 90), UDim2.new(0.5, 0, 0.35, 0), 48)
	result.Visible = false
	toast = label(gui, "Toast", UDim2.fromOffset(420, 30), UDim2.new(0.5, 0, 0, 50), 16)
	toast.Visible = false

	readyButton = Instance.new("TextButton")
	readyButton.Name = "Ready"
	readyButton.Size = UDim2.fromOffset(260, 44)
	readyButton.Position = UDim2.new(0.5, 0, 1, -64)
	readyButton.AnchorPoint = Vector2.new(0.5, 0)
	readyButton.BackgroundColor3 = Color3.fromRGB(60, 40, 110)
	readyButton.TextColor3 = Color3.new(1, 1, 1)
	readyButton.Font = Enum.Font.GothamBold
	readyButton.TextSize = 18
	readyButton.ZIndex = 2
	readyButton.Parent = gui
	readyFill = Instance.new("Frame")
	readyFill.Name = "Fill"
	readyFill.Size = UDim2.fromScale(0, 1)
	readyFill.BackgroundColor3 = Color3.fromRGB(150, 110, 255)
	readyFill.BorderSizePixel = 0
	readyFill.ZIndex = 1
	readyFill.Parent = readyButton
	readyButton.Activated:Connect(function()
		Net.event("ReadyForNight"):FireServer()
	end)
end

function HudController:GetState(): { [string]: any }
	return state
end

function HudController:Toast(msg: string)
	toastToken += 1
	local token = toastToken
	toast.Text = msg
	toast.Visible = true
	task.delay(2, function()
		if token == toastToken then
			toast.Visible = false
		end
	end)
end

function HudController:_render()
	local s = state
	if not s.Phase then
		return
	end
	local parts = {}
	if s.Phase == "Night" then
		table.insert(parts, `NIGHT {s.Night}/{s.Nights}`)
		table.insert(parts, `Enemies {s.EnemiesLeft}`)
	else
		table.insert(parts, `DAY {s.Night + 1} · {s.Nights - s.Night} nights left`)
	end
	table.insert(parts, `Gold {s.Gold}`)
	if s.KeepHealth then
		table.insert(parts, `Keep {s.KeepHealth}/{s.KeepMaxHealth}`)
	end
	top.Text = table.concat(parts, "   |   ")

	local over = s.Phase == "Won" or s.Phase == "Lost"
	result.Visible = over
	result.Text = if s.Phase == "Won" then "VICTORY" else "DEFEAT"
	result.TextColor3 = if s.Phase == "Won" then Color3.fromRGB(255, 220, 90) else Color3.fromRGB(255, 80, 80)

	readyButton.Visible = s.Phase == "Day"
	local isReady = table.find(s.ReadyIds, player.UserId) ~= nil
	local text = if isReady then "Waiting for others" else "Start Night [hold N]"
	if s.PlayerCount > 1 then
		text ..= ` ({#s.ReadyIds}/{s.PlayerCount})`
	end
	if s.ReadyDeadline then
		text ..= ` {math.max(0, math.ceil(s.ReadyDeadline - workspace:GetServerTimeNow()))}s`
	end
	readyButton.Text = text
	readyButton.AutoButtonColor = not isReady
end

function HudController:Start()
	Net.event("MatchState").OnClientEvent:Connect(function(s)
		state = s
		self:_render()
	end)
	Net.event("Notify").OnClientEvent:Connect(function(msg)
		if type(msg) == "string" then
			self:Toast(msg)
		end
	end)
	ContextActionService:BindAction("ReadyForNight", function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			holdStart = os.clock()
			sentReady = false
		elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
			holdStart = nil
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.N, Enum.KeyCode.ButtonY)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		local canReady = state.Phase == "Day" and not table.find(state.ReadyIds or {}, player.UserId)
		local progress = if holdStart
				and canReady
				and not sentReady
			then math.min(1, (os.clock() - holdStart) / READY_HOLD)
			else 0
		readyFill.Size = UDim2.fromScale(progress, 1)
		if progress >= 1 then
			sentReady = true
			Net.event("ReadyForNight"):FireServer()
		end
		-- countdown refresh
		acc += dt
		if acc >= 0.25 and state.ReadyDeadline then
			acc = 0
			self:_render()
		end
	end)
end

return HudController
