--!strict
-- Tiny UI helpers for code-built placeholder screens (replaced by authored UI in M6).
local Players = game:GetService("Players")

local Ui = {}

Ui.Dark = Color3.fromRGB(22, 22, 30)
Ui.Panel = Color3.fromRGB(36, 36, 48)
Ui.Accent = Color3.fromRGB(60, 40, 110)
Ui.Go = Color3.fromRGB(40, 110, 60)
Ui.Off = Color3.fromRGB(70, 70, 70)

function Ui.gui(name: string, order: number?): ScreenGui
	local g = Instance.new("ScreenGui")
	g.Name = name
	g.ResetOnSpawn = false
	g.DisplayOrder = order or 0
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	return g
end

function Ui.frame(parent: Instance, size: UDim2, color: Color3?, transparency: number?): Frame
	local f = Instance.new("Frame")
	f.Size = size
	f.BackgroundColor3 = color or Ui.Panel
	f.BackgroundTransparency = transparency or 0
	f.BorderSizePixel = 0
	f.Parent = parent
	return f
end

function Ui.text(parent: Instance, text: string, size: UDim2, textSize: number?, color: Color3?): TextLabel
	local l = Instance.new("TextLabel")
	l.Size = size
	l.BackgroundTransparency = 1
	l.TextColor3 = color or Color3.new(1, 1, 1)
	l.Font = Enum.Font.GothamBold
	l.TextSize = textSize or 14
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Text = text
	l.Parent = parent
	return l
end

function Ui.button(parent: Instance, text: string, size: UDim2, color: Color3?, onClick: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.BackgroundColor3 = color or Ui.Go
	b.BorderSizePixel = 0
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 14
	b.Text = text
	b.Parent = parent
	b.Activated:Connect(onClick)
	return b
end

function Ui.list(parent: Instance, padding: number, horizontal: boolean?): UIListLayout
	local l = Instance.new("UIListLayout")
	l.Padding = UDim.new(0, padding)
	l.FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
	l.SortOrder = Enum.SortOrder.LayoutOrder
	l.Parent = parent
	return l
end

function Ui.scroll(parent: Instance, size: UDim2): ScrollingFrame
	local s = Instance.new("ScrollingFrame")
	s.Size = size
	s.BackgroundTransparency = 1
	s.BorderSizePixel = 0
	s.ScrollBarThickness = 6
	s.AutomaticCanvasSize = Enum.AutomaticSize.Y
	s.CanvasSize = UDim2.new()
	s.Parent = parent
	return s
end

function Ui.clear(parent: Instance)
	for _, c in parent:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
end

-- Centered modal window with a title bar and close button. Returns (gui, body).
function Ui.window(name: string, title: string, size: UDim2): (ScreenGui, Frame)
	local g = Ui.gui(name, 10)
	g.Enabled = false
	local win = Ui.frame(g, size, Ui.Dark)
	win.AnchorPoint = Vector2.new(0.5, 0.5)
	win.Position = UDim2.fromScale(0.5, 0.5)
	local head = Ui.text(win, title, UDim2.new(1, -50, 0, 36), 20)
	head.Position = UDim2.fromOffset(12, 0)
	local close = Ui.button(win, "X", UDim2.fromOffset(36, 36), Color3.fromRGB(120, 40, 40), function()
		g.Enabled = false
	end)
	close.Position = UDim2.new(1, -36, 0, 0)
	local body = Ui.frame(win, UDim2.new(1, -16, 1, -44), Ui.Dark, 1)
	body.Position = UDim2.fromOffset(8, 40)
	return g, body
end

return Ui
