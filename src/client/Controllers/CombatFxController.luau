--!strict
-- CombatFxController: Render-only feedback driven by server events: floating damage numbers, greybox hit/ability
-- VFX (HeroFx), the ability cooldown bar (HeroState) and the respawn countdown (player RespawnAt attribute).
-- Swap the greybox builders in FX for real VFX without touching the server.
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local Shared = game:GetService("ReplicatedStorage").Shared
local Net = require(Shared.Net)

local CombatFxController = {}

local player = Players.LocalPlayer
local fxFolder: Folder
local state: any = nil
local slotLabels: { TextLabel } = {}
local respawnLabel: TextLabel

local NUMBER_COLORS: { [string]: Color3 } = {
	Hurt = Color3.fromRGB(255, 70, 70),
	Ability = Color3.fromRGB(255, 220, 90),
	DoT = Color3.fromRGB(255, 140, 40),
	Thorns = Color3.fromRGB(200, 120, 255),
}
local FX_COLORS: { [string]: Color3 } = {
	Swing = Color3.fromRGB(235, 235, 235),
	Shot = Color3.fromRGB(150, 220, 255),
	Cleave = Color3.fromRGB(255, 255, 255),
	FrostNova = Color3.fromRGB(120, 210, 255),
	Lightning = Color3.fromRGB(170, 190, 255),
	Burn = Color3.fromRGB(255, 120, 30),
	Summon = Color3.fromRGB(80, 130, 255),
}
local SLOT_KEYS = { "Q", "E" }

local function fadePart(cf: CFrame, size: Vector3, color: Color3, life: number, shape: Enum.PartType?)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Transparency = 0.3
	if shape then
		p.Shape = shape
	end
	p.Size = size
	p.CFrame = cf
	p.Parent = fxFolder
	TweenService:Create(p, TweenInfo.new(life), { Transparency = 1 }):Play()
	Debris:AddItem(p, life)
end

local function beam(a: Vector3, b: Vector3, color: Color3, width: number, life: number)
	local len = (b - a).Magnitude
	if len < 0.05 then
		return
	end
	fadePart(CFrame.lookAt((a + b) / 2, b), Vector3.new(width, width, len), color, life)
end

local function disc(pos: Vector3, radius: number, color: Color3, life: number)
	local cf = CFrame.new(pos) * CFrame.Angles(0, 0, math.rad(90))
	fadePart(cf, Vector3.new(0.3, radius * 2, radius * 2), color, life, Enum.PartType.Cylinder)
end

local function playFx(kind: string, data: any)
	if type(data) ~= "table" then
		return
	end
	local color = FX_COLORS[kind] or Color3.new(1, 1, 1)
	if kind == "Shot" then
		beam(data.From, data.To, color, 0.3, 0.15)
	elseif kind == "Swing" then
		local half = math.rad(data.Arc / 2)
		for i = -2, 2 do
			local dir = CFrame.Angles(0, half * i / 2, 0):VectorToWorldSpace(data.Dir)
			beam(data.Origin, data.Origin + dir * data.Range, color, 0.2, 0.12)
		end
	elseif data.Points then
		for i = 1, #data.Points - 1 do
			beam(data.Points[i], data.Points[i + 1], color, 0.4, 0.3)
		end
	elseif data.Radius then
		disc(data.Position, data.Radius, color, 0.35)
	elseif data.Position then
		disc(data.Position, 2, color, 0.5)
	end
end

local function damageNumber(pos: Vector3, amount: number, kind: string?)
	local att = Instance.new("Attachment")
	att.WorldPosition = pos
	att.Parent = workspace.Terrain
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(80, 30)
	gui.AlwaysOnTop = true
	gui.Adornee = att
	gui.Parent = att
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextStrokeTransparency = 0.4
	label.TextColor3 = (kind and NUMBER_COLORS[kind]) or Color3.new(1, 1, 1)
	label.Text = tostring(amount)
	label.Parent = gui
	local info = TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(gui, info, { StudsOffset = Vector3.new(math.random() - 0.5, 3, 0) }):Play()
	TweenService:Create(label, info, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	Debris:AddItem(att, 0.75)
end

local function buildHud()
	local gui = Instance.new("ScreenGui")
	gui.Name = "HeroHud"
	gui.ResetOnSpawn = false
	gui.Parent = player:WaitForChild("PlayerGui")
	local bar = Instance.new("Frame")
	bar.AnchorPoint = Vector2.new(0.5, 1)
	bar.Position = UDim2.new(0.5, 0, 1, -16)
	bar.Size = UDim2.fromOffset(2 * 96 + 8, 56)
	bar.BackgroundTransparency = 1
	bar.Parent = gui
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 8)
	layout.Parent = bar
	for i = 1, #SLOT_KEYS do
		local l = Instance.new("TextLabel")
		l.Size = UDim2.fromOffset(96, 56)
		l.BackgroundColor3 = Color3.fromRGB(25, 25, 30)
		l.BackgroundTransparency = 0.25
		l.TextColor3 = Color3.new(1, 1, 1)
		l.Font = Enum.Font.GothamBold
		l.TextSize = 14
		l.TextWrapped = true
		l.Visible = false
		l.Parent = bar
		slotLabels[i] = l
	end
	respawnLabel = Instance.new("TextLabel")
	respawnLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	respawnLabel.Position = UDim2.fromScale(0.5, 0.4)
	respawnLabel.Size = UDim2.fromOffset(360, 50)
	respawnLabel.BackgroundTransparency = 1
	respawnLabel.TextColor3 = Color3.fromRGB(255, 90, 90)
	respawnLabel.TextStrokeTransparency = 0.3
	respawnLabel.Font = Enum.Font.GothamBold
	respawnLabel.TextSize = 32
	respawnLabel.Visible = false
	respawnLabel.Parent = gui
end

local function refreshHud()
	local now = workspace:GetServerTimeNow()
	for i, l in slotLabels do
		local a = state and state.Abilities[i]
		l.Visible = a ~= nil
		if a then
			local left = a.ReadyAt - now
			local name = a.Id
			l.Text = if left > 0
				then `{SLOT_KEYS[i]}  {name}\n{string.format("%.1f", left)}s`
				else `{SLOT_KEYS[i]}  {name}`
			l.BackgroundTransparency = if left > 0 then 0.6 else 0.25
		end
	end
	local at = player:GetAttribute("RespawnAt")
	respawnLabel.Visible = type(at) == "number" and at > now
	if respawnLabel.Visible then
		respawnLabel.Text = `Respawning in {math.ceil((at :: number) - now)}s`
	end
end

function CombatFxController:Init(_registry: { [string]: any }) end

function CombatFxController:Start()
	fxFolder = Instance.new("Folder")
	fxFolder.Name = "CombatFx"
	fxFolder.Parent = workspace
	buildHud()
	Net.unreliable("DamageNumber").OnClientEvent:Connect(function(pos, amount, kind)
		if typeof(pos) == "Vector3" and type(amount) == "number" then
			damageNumber(pos, amount, if type(kind) == "string" then kind else nil)
		end
	end)
	Net.event("HeroFx").OnClientEvent:Connect(function(kind, data)
		if type(kind) == "string" then
			playFx(kind, data)
		end
	end)
	Net.event("HeroState").OnClientEvent:Connect(function(s)
		state = s
	end)
	while true do
		refreshHud()
		task.wait(0.1)
	end
end

return CombatFxController
