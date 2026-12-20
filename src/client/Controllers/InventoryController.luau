--!strict
-- InventoryController: caches the server's ProfileState (crystals, items, loadout, pity) for other controllers,
-- and renders the Inventory window (I): filter by type/rarity, equip, ascend. Also Studio debug chat commands.
local ContextActionService = game:GetService("ContextActionService")
local TextChatService = game:GetService("TextChatService")
local Shared = game:GetService("ReplicatedStorage").Shared
local Rarities = require(Shared.Config.Rarities)
local Items = require(Shared.Items)
local Net = require(Shared.Net)
local Ui = require(script.Parent.Parent.Ui)

local InventoryController = {}

local profile: { [string]: any } = { Crystals = { Paid = 0, Free = 0 }, Items = {}, Loadout = {}, Pity = {} }
local version = 0
local changed = Instance.new("BindableEvent")
local gui: ScreenGui
local listFrame: ScrollingFrame
local typeBtn: TextButton
local rarityBtn: TextButton
local typeFilter = 0 -- 0 = all, else index into Items.Kinds
local rarityFilter = 0 -- 0 = all, else index into Rarities.Order

InventoryController.Changed = changed.Event

function InventoryController:GetProfile(): { [string]: any }
	return profile
end

function InventoryController:GetVersion(): number
	return version
end

function InventoryController:Owns(id: string): boolean
	return profile.Items[id] ~= nil
end

function InventoryController:Toggle()
	gui.Enabled = not gui.Enabled
	if gui.Enabled then
		self:_render()
	end
end

local function stars(n: number): string
	return string.rep("★", n) .. string.rep("☆", Rarities.Ascension.MaxStars - n)
end

function InventoryController:Init(_registry: { [string]: any })
	local body
	gui, body = Ui.window("Inventory", "Inventory", UDim2.fromOffset(560, 440))
	local bar = Ui.frame(body, UDim2.new(1, 0, 0, 30), Ui.Dark, 1)
	Ui.list(bar, 6, true)
	typeBtn = Ui.button(bar, "", UDim2.fromOffset(160, 30), Ui.Accent, function()
		typeFilter = (typeFilter + 1) % (#Items.Kinds + 1)
		self:_render()
	end)
	rarityBtn = Ui.button(bar, "", UDim2.fromOffset(160, 30), Ui.Accent, function()
		rarityFilter = (rarityFilter + 1) % (#Rarities.Order + 1)
		self:_render()
	end)
	listFrame = Ui.scroll(body, UDim2.new(1, 0, 1, -38))
	listFrame.Position = UDim2.fromOffset(0, 38)
	Ui.list(listFrame, 4)

	local launch = Ui.gui("InventoryLaunch")
	local b = Ui.button(launch, "Inventory (I)", UDim2.fromOffset(130, 32), Ui.Accent, function()
		self:Toggle()
	end)
	b.AnchorPoint = Vector2.new(1, 0)
	b.Position = UDim2.new(1, -16, 0, 52)
end

function InventoryController:Start()
	Net.event("ProfileState").OnClientEvent:Connect(function(state)
		profile = state
		version += 1
		changed:Fire()
		if gui.Enabled then
			self:_render()
		end
	end)
	ContextActionService:BindAction("ToggleInventory", function(_, s)
		if s == Enum.UserInputState.Begin then
			self:Toggle()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.I)

	-- Studio-only (server rejects elsewhere): /crystals n, /paid n, /policy restricted|open
	for _, name in { "crystals", "paid", "policy" } do
		local cmd = Instance.new("TextChatCommand")
		cmd.Name = `Debug_{name}`
		cmd.PrimaryAlias = `/{name}`
		cmd.Triggered:Connect(function(_src, text)
			Net.event("DebugCommand"):FireServer(name, string.match(text, "^/%w+%s+(%w+)"))
		end)
		cmd.Parent = TextChatService
	end
end

function InventoryController:_render()
	typeBtn.Text = `Type: {if typeFilter == 0 then "All" else Items.Kinds[typeFilter]}`
	rarityBtn.Text = `Rarity: {if rarityFilter == 0 then "All" else Rarities.Order[rarityFilter]}`
	Ui.clear(listFrame)
	local rows = {}
	for id, e in profile.Items do
		local item = Items.get(id)
		if
			item
			and (typeFilter == 0 or item.Kind == Items.Kinds[typeFilter])
			and (rarityFilter == 0 or item.Rarity == Rarities.Order[rarityFilter])
		then
			table.insert(rows, { Item = item, Stars = e.Stars, Shards = e.Shards })
		end
	end
	table.sort(rows, function(a, b)
		local ra, rb = Items.rarityRank(a.Item.Rarity), Items.rarityRank(b.Item.Rarity)
		return if ra ~= rb then ra > rb else a.Item.Name < b.Item.Name
	end)
	for i, r in rows do
		local item = r.Item
		local row = Ui.frame(listFrame, UDim2.new(1, -8, 0, 44))
		row.LayoutOrder = i
		local tint = Ui.frame(row, UDim2.new(0, 6, 1, 0), Rarities.Tiers[item.Rarity].Color)
		tint.Position = UDim2.new()
		local name = Ui.text(row, `{item.Name}  ({item.Rarity} {item.Kind})`, UDim2.new(0.5, 0, 0.5, 0), 14)
		name.Position = UDim2.fromOffset(14, 2)
		name.TextColor3 = Rarities.Tiers[item.Rarity].Color
		local cost = Items.nextStarCost(r.Stars)
		local info = Ui.text(
			row,
			`{stars(r.Stars)}   shards {r.Shards}{if cost then "/" .. cost else " (max)"}`,
			UDim2.new(0.5, 0, 0.5, 0),
			12
		)
		info.Position = UDim2.new(0, 14, 0.5, 0)
		local ascend = Ui.button(
			row,
			"Ascend",
			UDim2.fromOffset(80, 30),
			if cost and r.Shards >= cost then Ui.Go else Ui.Off,
			function()
				Net.event("AscendItem"):FireServer(item.Id)
			end
		)
		ascend.Position = UDim2.new(1, -86, 0, 7)
		if item.Kind == "Variant" then
			local note = Ui.text(row, "Pick in build menu", UDim2.fromOffset(120, 30), 12)
			note.Position = UDim2.new(1, -212, 0, 7)
		else
			local equipped = profile.Loadout[item.Slot :: string] == item.Id
			local eq = Ui.button(
				row,
				if equipped then "Equipped" else "Equip",
				UDim2.fromOffset(90, 30),
				if equipped then Ui.Off else Ui.Accent,
				function()
					Net.event("EquipItem"):FireServer(item.Id)
				end
			)
			eq.Position = UDim2.new(1, -182, 0, 7)
		end
	end
end

return InventoryController
