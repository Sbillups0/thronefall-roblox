--!strict
-- M4 acceptance: simulated rolls vs displayed rates, pity triggers, 10-pull guarantee, featured 50/50.
-- Run from repo root: lune run tests/gacha_sim.luau [rolls]   (default 1,000,000; tolerance ±0.2pp)
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local function load(path: string, env: { [string]: any }?): any
	return luau.load(fs.readFile(path), { debugName = path, environment = env or {} })()
end
local stubColor = {
	fromRGB = function(r, g, b)
		return { r, g, b }
	end,
}
local Rarities = load("src/shared/Config/Rarities.luau", { Color3 = stubColor })
local Banners = load("src/shared/Config/Banners.luau")
local GachaMath = load("src/server/Util/GachaMath.luau")

local N = tonumber(process.args[1]) or 1_000_000
local TOL = 0.2
local failures = 0
local function check(ok: boolean, msg: string)
	print((if ok then "  ok   " else "  FAIL ") .. msg)
	if not ok then
		failures += 1
	end
end

math.randomseed(20261220)
local rand = math.random

-- 1. Base rates: fresh pity every pull (no pity effects), compare rarity + item frequencies.
for bid, banner in Banners do
	print(`[{bid}] {N} rolls, fresh pity each`)
	local rc, ic = {}, {}
	for _ = 1, N do
		local r = GachaMath.roll(banner, Rarities, GachaMath.newPity(), rand)
		rc[r.Rarity] = (rc[r.Rarity] or 0) + 1
		local k = r.Rarity .. "/" .. r.ItemId
		ic[k] = (ic[k] or 0) + 1
	end
	local base = GachaMath.baseRates(banner, Rarities)
	for _, rarity in Rarities.Order do
		local got = (rc[rarity] or 0) / N * 100
		check(
			math.abs(got - base[rarity]) <= TOL,
			string.format("%-9s shown %6.3f%%  sim %6.3f%%", rarity, base[rarity], got)
		)
	end
	for _, it in GachaMath.itemRates(banner, Rarities) do
		local got = (ic[it.Rarity .. "/" .. it.ItemId] or 0) / N * 100
		check(
			math.abs(got - it.Percent) <= TOL,
			string.format("%-18s shown %6.3f%%  sim %6.3f%%", it.ItemId, it.Percent, got)
		)
	end
end

-- 2. Pity triggers at configured counts (rand = 0 always picks the lowest eligible tier).
do
	local P = Rarities.Pity
	local pity = GachaMath.newPity()
	local zero = function()
		return 0
	end
	local hits = { Epic = {}, Legendary = {}, Mythic = {} }
	for i = 1, P.MythicHardPity do
		local r = GachaMath.roll(Banners.Standard, Rarities, pity, zero)
		if hits[r.Rarity] then
			table.insert(hits[r.Rarity], i)
		end
	end
	print("[pity] forced-low rolls")
	check(
		hits.Epic[1] == P.EpicGuaranteeEvery,
		`first Epic at pull {hits.Epic[1]} (expect {P.EpicGuaranteeEvery})`
	)
	-- Soft pity can saturate (below-Legendary weight drained) before hard pity.
	local low = 100 - Rarities.Tiers.Legendary.Weight - Rarities.Tiers.Mythic.Weight
	local legAt =
		math.min(P.LegendaryHardPity, P.LegendarySoftPityStart + math.ceil(low / P.LegendarySoftPityStep))
	check(hits.Legendary[1] == legAt, `first Legendary at {hits.Legendary[1]} (expect {legAt})`)
	check(hits.Mythic[1] == P.MythicHardPity, `Mythic at {hits.Mythic[1]} (expect {P.MythicHardPity})`)
	local w = GachaMath.pullWeights(Banners.Standard, Rarities, {
		SinceEpic = 0,
		SinceLegendary = P.LegendarySoftPityStart,
		SinceMythic = 0,
		FeaturedGuaranteed = false,
	})
	local want = Rarities.Tiers.Legendary.Weight + P.LegendarySoftPityStep
	check(
		math.abs(w.Legendary - want) < 1e-9,
		string.format("soft pity first step Legendary %.2f%% (expect %.2f%%)", w.Legendary, want)
	)
end

-- 3. Every 10-pull contains Epic+ (any 10 consecutive pulls do).
do
	local pity, bad = GachaMath.newPity(), 0
	for _ = 1, 20_000 do
		local best = 0
		for _ = 1, 10 do
			local r = GachaMath.roll(Banners.Standard, Rarities, pity, rand)
			best = math.max(best, table.find(Rarities.Order, r.Rarity) :: number)
		end
		if best < (table.find(Rarities.Order, "Epic") :: number) then
			bad += 1
		end
	end
	check(bad == 0, `20k ten-pulls without Epic+: {bad}`)
end

-- 4. Featured 50/50 with guarantee (synthetic banner with featured + non-featured Legendary).
do
	local b = {
		Pools = { Common = { "C" }, Legendary = { "F", "X" } },
		Featured = { "F" },
	}
	local pity = GachaMath.newPity()
	pity.SinceLegendary = Rarities.Pity.LegendaryHardPity - 1
	-- rand sequence: rarity pick, 50/50 (0.99 = lose), item pick
	local seq, i = { 0, 0.99, 0 }, 0
	local r1 = GachaMath.roll(b, Rarities, pity, function()
		i += 1
		return seq[i]
	end)
	check(r1.ItemId == "X" and pity.FeaturedGuaranteed, "50/50 loss gives non-featured and sets guarantee")
	pity.SinceLegendary = Rarities.Pity.LegendaryHardPity - 1
	local r2 = GachaMath.roll(b, Rarities, pity, function()
		return 0.99
	end)
	check(
		r2.ItemId == "F" and r2.Featured and not pity.FeaturedGuaranteed,
		"next Legendary is featured, guarantee cleared"
	)
	local rates = GachaMath.itemRates(b, Rarities)
	check(#rates == 3, "itemRates lists featured + rest")
end

-- 5. Informational: consolidated rates with pity carried across pulls.
do
	local pity, rc = GachaMath.newPity(), {}
	for _ = 1, N do
		local r = GachaMath.roll(Banners.Standard, Rarities, pity, rand)
		rc[r.Rarity] = (rc[r.Rarity] or 0) + 1
	end
	print("[info] Standard consolidated rates incl. pity:")
	for _, rarity in Rarities.Order do
		print(string.format("  %-9s %6.3f%%", rarity, (rc[rarity] or 0) / N * 100))
	end
end

print(if failures == 0 then "ALL PASSED" else `{failures} FAILED`)
process.exit(if failures == 0 then 0 else 1)
