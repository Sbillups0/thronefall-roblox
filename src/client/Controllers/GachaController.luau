--!strict
-- GachaController: Armory window (B). Odds from GetBannerOdds are rendered above the pull buttons, which stay
-- disabled until that banner's odds have loaded. Pull results reveal lowest rarity first, highest last, each
-- card tinted by rarity with a per-tier VFX hook (Rarities.Tiers[r].PullVFX).
local ContextActionService = game:GetService("ContextActionService")
local TweenService = game:GetService("TweenService")
local Shared = game:GetService("ReplicatedStorage").Shared
local Banners = require(Shared.Config.Banners) :: { [string]: any }
local Products = require(Shared.Config.Products) :: { [string]: any }
local Rarities = require(Shared.Config.Rarities)
local Items = require(Shared.Items)
local Net = require(Shared.Net)
local Ui = require(script.Parent.Parent.Ui)

local REVEAL_DELAY = { 0.15, 0.15, 0.25, 0.4, 0.8, 1.2 } -- by rarity rank: build suspense for high tiers

local GachaController = {}

-- VFX hook per tier, keyed by Rarities.Tiers[r].PullVFX. Default: flash + pop. Swap in particles in M6.
GachaController.PullFx = {} :: { [string]: (card: Frame, rank: number) -> () }

local inventory: any
local hud: any
local gui: ScreenGui
local tabs: Frame
local walletLabel: TextLabel
local pityLabel: TextLabel
local oddsFrame: ScrollingFrame
local pull1: TextButton
local pull10: TextButton
local shop: Frame
local results: ScreenGui
local grid: Frame
local selected: string
local odds: { [string]: any } = {}
local rolling = false

local function sortedBannerIds(): { string }
	local ids = {}
	for id, b in Banners do
		if (b.EndsAt or 0) == 0 or os.time() < b.EndsAt then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

local function defaultFx(card: Frame, rank: number)
	local flash = Ui.frame(card, UDim2.fromScale(1, 1), Color3.new(1, 1, 1), 0)
	TweenService:Create(flash, TweenInfo.new(0.2 + rank * 0.1), { BackgroundTransparency = 1 }):Play()
	local scale = Instance.new("UIScale")
	scale.Scale = 0.8
	scale.Parent = card
	TweenService:Create(scale, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Scale = 1 }):Play()
end

function GachaController:Toggle()
	gui.Enabled = not gui.Enabled
	if gui.Enabled then
		self:_select(selected)
	end
end

function GachaController:Init(registry: { [string]: any })
	inventory = registry.InventoryController
	hud = registry.HudController
	local body
	gui, body = Ui.window("Armory", "Armory", UDim2.fromOffset(640, 480))

	tabs = Ui.frame(body, UDim2.new(1, 0, 0, 30), Ui.Dark, 1)
	Ui.list(tabs, 6, true)
	walletLabel = Ui.text(body, "", UDim2.new(1, 0, 0, 20), 14)
	walletLabel.Position = UDim2.fromOffset(0, 36)
	pityLabel = Ui.text(body, "", UDim2.new(1, 0, 0, 18), 12, Color3.fromRGB(200, 200, 220))
	pityLabel.Position = UDim2.fromOffset(0, 56)
	oddsFrame = Ui.scroll(body, UDim2.new(1, 0, 1, -170))
	oddsFrame.Position = UDim2.fromOffset(0, 78)
	Ui.list(oddsFrame, 2)

	local buttons = Ui.frame(body, UDim2.new(1, 0, 0, 40), Ui.Dark, 1)
	buttons.Position = UDim2.new(0, 0, 1, -86)
	Ui.list(buttons, 8, true)
	pull1 = Ui.button(buttons, "Pull x1", UDim2.fromOffset(180, 40), Ui.Off, function()
		self:_roll(1)
	end)
	pull10 = Ui.button(buttons, "Pull x10", UDim2.fromOffset(180, 40), Ui.Off, function()
		self:_roll(10)
	end)
	shop = Ui.frame(body, UDim2.new(1, 0, 0, 36), Ui.Dark, 1)
	shop.Position = UDim2.new(0, 0, 1, -40)
	Ui.list(shop, 8, true)
	local keys = {}
	for k in Products do
		table.insert(keys, k)
	end
	table.sort(keys, function(a, b)
		return Products[a].Crystals < Products[b].Crystals
	end)
	for _, k in keys do
		Ui.button(
			shop,
			`Buy {Products[k].Crystals} Crystals`,
			UDim2.fromOffset(170, 34),
			Ui.Accent,
			function()
				Net.event("PurchaseCrystals"):FireServer(k)
			end
		)
	end

	results = Ui.gui("PullResults", 20)
	results.Enabled = false
	local shade = Ui.frame(results, UDim2.fromScale(1, 1), Color3.new(0, 0, 0), 0.35)
	grid = Ui.frame(shade, UDim2.fromOffset(560, 270), Ui.Dark, 1)
	grid.AnchorPoint = Vector2.new(0.5, 0.5)
	grid.Position = UDim2.fromScale(0.5, 0.5)
	local layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.fromOffset(100, 124)
	layout.CellPadding = UDim2.fromOffset(8, 8)
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = grid
	local close = Ui.button(shade, "Continue", UDim2.fromOffset(160, 40), Ui.Accent, function()
		results.Enabled = false
	end)
	close.AnchorPoint = Vector2.new(0.5, 0)
	close.Position = UDim2.new(0.5, 0, 0.5, 150)

	local launch = Ui.gui("ArmoryLaunch")
	local b = Ui.button(launch, "Armory (B)", UDim2.fromOffset(130, 32), Ui.Accent, function()
		self:Toggle()
	end)
	b.AnchorPoint = Vector2.new(1, 0)
	b.Position = UDim2.new(1, -16, 0, 14)

	selected = sortedBannerIds()[1]
end

function GachaController:Start()
	for _, id in sortedBannerIds() do
		Ui.button(tabs, Banners[id].Name, UDim2.fromOffset(170, 30), Ui.Accent, function()
			self:_select(id)
		end)
	end
	inventory.Changed:Connect(function()
		if gui.Enabled then
			self:_header()
		end
	end)
	ContextActionService:BindAction("ToggleArmory", function(_, s)
		if s == Enum.UserInputState.Begin then
			self:Toggle()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.B)
end

function GachaController:_select(id: string)
	selected = id
	self:_header()
	if odds[id] then
		self:_renderOdds(odds[id])
		return
	end
	Ui.clear(oddsFrame)
	Ui.text(oddsFrame, "Loading odds…", UDim2.new(1, 0, 0, 20))
	task.spawn(function()
		local ok, res = pcall(function()
			return (Net.get("GetBannerOdds") :: RemoteFunction):InvokeServer(id)
		end)
		if ok and type(res) == "table" and res.Ok then
			odds[id] = res
			if selected == id then
				self:_renderOdds(res)
			end
		elseif selected == id then
			Ui.clear(oddsFrame)
			Ui.text(oddsFrame, "Couldn't load odds. Reopen to retry.", UDim2.new(1, 0, 0, 20))
		end
	end)
end

-- Wallet, pity, pull button state, shop visibility.
function GachaController:_header()
	local p = inventory:GetProfile()
	local b = Banners[selected]
	local paid, free = p.Crystals.Paid, p.Crystals.Free
	walletLabel.Text = `Crystals: {free} free + {paid} purchased`
		.. (if p.PaidRestricted then "  (purchased Crystals can't be used for pulls in your region)" else "")
	local pity = p.Pity and p.Pity[b.PityGroup]
	local P = Rarities.Pity
	pityLabel.Text = if pity
		then `Pity ({b.PityGroup}): {pity.SinceEpic}/{P.EpicGuaranteeEvery} to Epic+, {pity.SinceLegendary}/{P.LegendaryHardPity} to Legendary+, {pity.SinceMythic}/{P.MythicHardPity} to Mythic{if pity.FeaturedGuaranteed
			then ", next rate-up guaranteed"
			else ""}`
		else `Pity ({b.PityGroup}): no pulls yet`
	shop.Visible = not p.PaidRestricted
	local spendable = free + (if p.PaidRestricted then 0 else paid)
	local ready = odds[selected] ~= nil and not rolling
	pull1.Text = `Pull x1 ({b.Cost.Single})`
	pull10.Text = `Pull x10 ({b.Cost.Ten})`
	pull1.BackgroundColor3 = if ready and spendable >= b.Cost.Single then Ui.Go else Ui.Off
	pull10.BackgroundColor3 = if ready and spendable >= b.Cost.Ten then Ui.Go else Ui.Off
end

function GachaController:_renderOdds(o: { [string]: any })
	Ui.clear(oddsFrame)
	local order = 0
	local function line(text: string, color: Color3?, size: number?)
		order += 1
		local l = Ui.text(oddsFrame, text, UDim2.new(1, -10, 0, (size or 14) + 4), size or 14, color)
		l.LayoutOrder = order
		l.AutomaticSize = Enum.AutomaticSize.Y
	end
	line("Odds per pull (base / average with pity)", nil, 16)
	for _, r in o.Rarities do
		local avg = if r.WithPity then string.format("%.2f%%", r.WithPity) else "…"
		line(
			string.format("  %-10s %6.2f%%   /   %s", r.Rarity, r.Percent, avg),
			Rarities.Tiers[r.Rarity].Color
		)
	end
	local P = o.Pity
	line(
		`Pity: every {P.EpicEvery}th pull is Epic+. Legendary+ chance rises {P.SoftStep} points per pull after {P.SoftStart} without one; guaranteed by pull {P.LegendaryHard}. Mythic guaranteed by pull {P.MythicHard}. Rate-up: {math.floor(
			P.FeaturedRateUp * 100
		)}% of eligible Legendary+ hits are featured; after a miss the next is guaranteed.`,
		Color3.fromRGB(200, 200, 220),
		12
	)
	line("Items", nil, 16)
	for _, it in o.Items do
		local item = Items.get(it.ItemId)
		local kind = if item then item.Kind else "?"
		line(
			string.format(
				"  %s%s (%s %s)  %.3f%%",
				if it.Featured then "★ " else "",
				it.Name,
				it.Rarity,
				kind,
				it.Percent
			),
			Rarities.Tiers[it.Rarity].Color,
			13
		)
	end
	self:_header()
end

function GachaController:_roll(count: number)
	if rolling or not odds[selected] then
		return -- odds must be on screen before any roll
	end
	rolling = true
	self:_header()
	local ok, res = pcall(function()
		return (Net.get("RollBanner") :: RemoteFunction):InvokeServer(selected, count)
	end)
	rolling = false
	self:_header()
	if not ok or type(res) ~= "table" then
		hud:Toast("Pull failed. Try again.")
	elseif not res.Ok then
		hud:Toast(res.Error or "Pull failed.")
	else
		self:_reveal(res.Results)
	end
end

function GachaController:_reveal(list: { { [string]: any } })
	Ui.clear(grid)
	results.Enabled = true
	local sorted = table.clone(list)
	table.sort(sorted, function(a, b)
		return Items.rarityRank(a.Rarity) < Items.rarityRank(b.Rarity)
	end)
	task.spawn(function()
		for i, r in sorted do
			if not results.Enabled then
				return
			end
			local rank = Items.rarityRank(r.Rarity)
			local tier = Rarities.Tiers[r.Rarity]
			local item = Items.get(r.ItemId)
			local card = Ui.frame(grid, UDim2.fromOffset(100, 124), tier.Color)
			card.LayoutOrder = i
			local name = Ui.text(card, if item then item.Name else r.ItemId, UDim2.new(1, -8, 0, 60), 14)
			name.Position = UDim2.fromOffset(4, 6)
			name.TextXAlignment = Enum.TextXAlignment.Center
			local sub = Ui.text(
				card,
				`{r.Rarity}{if r.Featured then " ★" else ""}\n{if r.New then "NEW" else `+{r.Shards} shards`}`,
				UDim2.new(1, -8, 0, 40),
				12
			)
			sub.Position = UDim2.new(0, 4, 1, -44)
			sub.TextXAlignment = Enum.TextXAlignment.Center
			local fx: (Frame, number) -> () = GachaController.PullFx[tier.PullVFX] or defaultFx
			fx(card, rank)
			task.wait(REVEAL_DELAY[rank] or 0.2)
		end
	end)
end

return GachaController
