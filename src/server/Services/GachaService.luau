--!strict
-- GachaService: server-only rolls via Util/GachaMath. Pity per banner PityGroup lives in the profile; results go
-- to InventoryService (new item or duplicate shards). Odds (base, per item, and simulated with-pity averages)
-- are served by GetBannerOdds so the banner screen shows them before any roll.
local Shared = game:GetService("ReplicatedStorage").Shared
local Banners = require(Shared.Config.Banners) :: { [string]: any }
local Rarities = require(Shared.Config.Rarities)
local Items = require(Shared.Items)
local Server = script.Parent.Parent
local GachaMath = require(Server.Util.GachaMath)
local RemoteGuard = require(Server.Util.RemoteGuard)

local T = RemoteGuard.T

local CONSOLIDATED_ROLLS = 200_000 -- with-pity average shown next to base rates (computed once per server)

local GachaService = {}

local services: { [string]: any }
local rng = Random.new()
local consolidated: { [string]: { [string]: number } } = {}

local function rand(): number
	return rng:NextNumber()
end

local function isActive(b: any): boolean
	return (b.EndsAt or 0) == 0 or os.time() < b.EndsAt
end

function GachaService:Init(registry: { [string]: any })
	services = registry
end

function GachaService:Start()
	for _, w in
		GachaMath.validate(Banners, function(id)
			local it = Items.get(id)
			return it and it.Rarity
		end)
	do
		warn(`[GachaService] {w}`)
	end
	RemoteGuard.onInvoke(
		"GetBannerOdds",
		{ args = { T.keyOf(Banners) }, rate = 2, burst = 8 },
		function(p, id)
			return self:GetOdds(p, id)
		end
	)
	RemoteGuard.onInvoke(
		"RollBanner",
		{ args = { T.keyOf(Banners), T.oneOf({ 1, 10 }) }, rate = 1, burst = 2 },
		function(p, id, count)
			return self:Roll(p, id, count)
		end
	)
	task.defer(function()
		for id, b in Banners do
			consolidated[id] = self:_simulate(b)
		end
	end)
end

-- Long-run rarity distribution with pity carried across pulls (fixed seed, yields to spread the cost).
function GachaService:_simulate(banner: any): { [string]: number }
	local sim, pity, counts = Random.new(1), GachaMath.newPity(), {}
	local function r(): number
		return sim:NextNumber()
	end
	for i = 1, CONSOLIDATED_ROLLS do
		local roll = GachaMath.roll(banner, Rarities, pity, r)
		counts[roll.Rarity] = (counts[roll.Rarity] or 0) + 1
		if i % 5000 == 0 then
			task.wait()
		end
	end
	for k, v in counts do
		counts[k] = v / CONSOLIDATED_ROLLS * 100
	end
	return counts
end

function GachaService:GetOdds(player: Player, bannerId: string): { [string]: any }
	local b = Banners[bannerId]
	local base = GachaMath.baseRates(b, Rarities)
	local avg = consolidated[bannerId]
	local rarities = {}
	for _, r in Rarities.Order do
		if base[r] > 0 then
			table.insert(rarities, { Rarity = r, Percent = base[r], WithPity = avg and (avg[r] or 0) })
		end
	end
	local items = {}
	for _, it in GachaMath.itemRates(b, Rarities) do
		local def = Items.get(it.ItemId)
		table.insert(items, {
			ItemId = it.ItemId,
			Name = if def then def.Name else it.ItemId,
			Kind = def and def.Kind,
			Rarity = it.Rarity,
			Percent = it.Percent,
			Featured = it.Featured,
		})
	end
	local p = Rarities.Pity
	return {
		Ok = true,
		BannerId = bannerId,
		Name = b.Name,
		Cost = b.Cost,
		EndsAt = b.EndsAt or 0,
		Active = isActive(b),
		PityGroup = b.PityGroup,
		Rarities = rarities,
		Items = items,
		Pity = {
			EpicEvery = p.EpicGuaranteeEvery,
			SoftStart = p.LegendarySoftPityStart,
			SoftStep = p.LegendarySoftPityStep,
			LegendaryHard = p.LegendaryHardPity,
			MythicHard = p.MythicHardPity,
			FeaturedRateUp = p.FeaturedRateUp,
		},
		PaidRestricted = services.MonetizationService:IsPaidRandomRestricted(player),
	}
end

function GachaService:Roll(player: Player, bannerId: string, count: number): { [string]: any }
	local b = Banners[bannerId]
	if not isActive(b) then
		return { Ok = false, Error = "This banner has ended." }
	elseif not services.DataService:GetData(player) then
		return { Ok = false, Error = "Profile still loading." }
	end
	local cost = if count == 10 then b.Cost.Ten else b.Cost.Single
	local restricted = services.MonetizationService:IsPaidRandomRestricted(player)
	-- Everything below is synchronous: spend, pity, rolls and grants commit together.
	if not services.EconomyService:TrySpendCrystals(player, cost, not restricted) then
		local paid = services.EconomyService:GetCrystals(player)
		return {
			Ok = false,
			Error = if restricted and paid > 0
				then "Not enough free Crystals. Purchased Crystals can't be used for random items in your region."
				else "Not enough Crystals.",
		}
	end
	local results = services.DataService:Update(player, function(data: any)
		local pity = data.Pity[b.PityGroup]
		if not pity then
			pity = GachaMath.newPity()
			data.Pity[b.PityGroup] = pity
		end
		local out = {}
		for _ = 1, count do
			local r = GachaMath.roll(b, Rarities, pity, rand)
			local grant = services.InventoryService:Grant(player, r.ItemId)
			table.insert(out, {
				ItemId = r.ItemId,
				Rarity = r.Rarity,
				Featured = r.Featured,
				New = grant.New,
				Shards = grant.Shards,
			})
		end
		return out
	end)
	services.InventoryService:Push(player)
	return { Ok = true, Results = results }
end

return GachaService
