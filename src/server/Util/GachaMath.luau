--!strict
-- GachaMath: pure roll math (no Roblox services, no requires) so tests/gacha_sim.luau can run it under Lune.
-- Rarity by per-pull weights (banner Rates override tier Weight) adjusted by pity, then a uniform item from the
-- rarity's pool. Legendary+ hits with featured items in the pool use a 50/50 with a guarantee after a loss.

export type Pity = {
	SinceEpic: number, -- pulls since last Epic+
	SinceLegendary: number, -- pulls since last Legendary+
	SinceMythic: number,
	FeaturedGuaranteed: boolean, -- lost a featured 50/50; next featured-eligible hit is featured
}
export type Roll = { ItemId: string, Rarity: string, Featured: boolean }
export type ItemRate = { ItemId: string, Rarity: string, Percent: number, Featured: boolean }

local GachaMath = {}

local FEATURED_MIN = "Legendary" -- featured 50/50 applies at this rarity and above

function GachaMath.newPity(): Pity
	return { SinceEpic = 0, SinceLegendary = 0, SinceMythic = 0, FeaturedGuaranteed = false }
end

local function rank(rarities: any, r: string): number
	return table.find(rarities.Order, r) or 0
end

-- Displayed per-pull rarity rates in percent (sum 100). Tiers with an empty pool are 0 and the rest renormalize.
function GachaMath.baseRates(banner: any, rarities: any): { [string]: number }
	local w, total = {}, 0
	for _, r in rarities.Order do
		local pool = banner.Pools[r]
		local v = if pool and #pool > 0
			then (banner.Rates and banner.Rates[r]) or rarities.Tiers[r].Weight
			else 0
		w[r] = v
		total += v
	end
	for r, v in w do
		w[r] = if total > 0 then v / total * 100 else 0
	end
	return w
end

-- Weights for the next pull given the pity state before it.
function GachaMath.pullWeights(banner: any, rarities: any, pity: Pity): { [string]: number }
	local cfg = rarities.Pity
	local order = rarities.Order
	local w = GachaMath.baseRates(banner, rarities)
	local iEpic, iLeg, iMyth = rank(rarities, "Epic"), rank(rarities, "Legendary"), rank(rarities, "Mythic")
	local function keepFrom(minRank: number)
		local kept = 0
		for i, r in order do
			if i >= minRank then
				kept += w[r]
			end
		end
		if kept <= 0 then
			return -- no eligible pools: fall back to unrestricted weights
		end
		for i, r in order do
			if i < minRank then
				w[r] = 0
			end
		end
	end
	local n = pity.SinceLegendary + 1
	if pity.SinceMythic + 1 >= cfg.MythicHardPity then
		keepFrom(iMyth)
	elseif n >= cfg.LegendaryHardPity then
		keepFrom(iLeg)
	else
		if n > cfg.LegendarySoftPityStart and (w.Legendary or 0) > 0 then
			-- Move Step pp per pull past the start from below-Legendary tiers (proportionally) to Legendary.
			local low = 0
			for i, r in order do
				if i < iLeg then
					low += w[r]
				end
			end
			local add = math.min(cfg.LegendarySoftPityStep * (n - cfg.LegendarySoftPityStart), low)
			if low > 0 then
				for i, r in order do
					if i < iLeg then
						w[r] -= w[r] / low * add
					end
				end
				w.Legendary += add
			end
		end
		if pity.SinceEpic + 1 >= cfg.EpicGuaranteeEvery then
			keepFrom(iEpic)
		end
	end
	return w
end

local function pickWeighted(order: { string }, w: { [string]: number }, u: number): string
	local total = 0
	for _, r in order do
		total += w[r]
	end
	local x = u * total
	for _, r in order do
		x -= w[r]
		if x < 0 and w[r] > 0 then
			return r
		end
	end
	for i = #order, 1, -1 do -- float edge: highest tier with weight
		if w[order[i]] > 0 then
			return order[i]
		end
	end
	return order[1]
end

-- Featured items in this rarity's pool, and the rest. Featured only counts at FEATURED_MIN+.
function GachaMath.splitPool(banner: any, rarities: any, rarity: string): ({ string }, { string })
	local pool = banner.Pools[rarity] or {}
	if rank(rarities, rarity) < rank(rarities, FEATURED_MIN) then
		return {}, pool
	end
	local fset = {}
	for _, id in banner.Featured or {} do
		fset[id] = true
	end
	local feat, rest = {}, {}
	for _, id in pool do
		table.insert(if fset[id] then feat else rest, id)
	end
	return feat, rest
end

local function pickFrom(pool: { string }, u: number): string
	return pool[math.clamp(math.floor(u * #pool) + 1, 1, #pool)]
end

-- One pull. Mutates `pity`. `rand` returns a uniform number in [0, 1).
function GachaMath.roll(banner: any, rarities: any, pity: Pity, rand: () -> number): Roll
	local rarity = pickWeighted(rarities.Order, GachaMath.pullWeights(banner, rarities, pity), rand())
	local feat, rest = GachaMath.splitPool(banner, rarities, rarity)
	local featured = false
	local pool = banner.Pools[rarity]
	if #feat > 0 then
		if #rest == 0 or pity.FeaturedGuaranteed or rand() < rarities.Pity.FeaturedRateUp then
			featured, pool = true, feat
			pity.FeaturedGuaranteed = false
		else
			pool = rest
			pity.FeaturedGuaranteed = true
		end
	end
	local r = rank(rarities, rarity)
	pity.SinceEpic = if r >= rank(rarities, "Epic") then 0 else pity.SinceEpic + 1
	pity.SinceLegendary = if r >= rank(rarities, "Legendary") then 0 else pity.SinceLegendary + 1
	pity.SinceMythic = if r >= rank(rarities, "Mythic") then 0 else pity.SinceMythic + 1
	return { ItemId = pickFrom(pool, rand()), Rarity = rarity, Featured = featured }
end

-- Displayed per-item rates (base, no pity; featured share assumes no guarantee pending).
function GachaMath.itemRates(banner: any, rarities: any): { ItemRate }
	local base = GachaMath.baseRates(banner, rarities)
	local out = {}
	for _, rarity in rarities.Order do
		local rate = base[rarity]
		if rate > 0 then
			local feat, rest = GachaMath.splitPool(banner, rarities, rarity)
			local featShare = if #feat == 0 then 0 elseif #rest == 0 then 1 else rarities.Pity.FeaturedRateUp
			for _, id in feat do
				table.insert(
					out,
					{ ItemId = id, Rarity = rarity, Percent = rate * featShare / #feat, Featured = true }
				)
			end
			for _, id in rest do
				table.insert(out, {
					ItemId = id,
					Rarity = rarity,
					Percent = rate * (1 - featShare) / #rest,
					Featured = false,
				})
			end
		end
	end
	return out
end

-- Config sanity: unknown items, rarity mismatches, featured items missing from pools.
function GachaMath.validate(banners: { [string]: any }, itemRarity: (string) -> string?): { string }
	local out = {}
	for bid, b in banners do
		local inPool = {}
		for rarity, pool in b.Pools do
			for _, id in pool do
				inPool[id] = true
				local r = itemRarity(id)
				if not r then
					table.insert(out, `{bid}: unknown item {id}`)
				elseif r ~= rarity then
					table.insert(out, `{bid}: {id} is {r} but listed in {rarity} pool`)
				end
			end
		end
		for _, id in b.Featured or {} do
			if not inPool[id] then
				table.insert(out, `{bid}: featured {id} not in any pool`)
			end
		end
	end
	return out
end

return GachaMath
