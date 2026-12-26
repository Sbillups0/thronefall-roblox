--!strict
-- Cross-checks ids between Config/* tables (and the map), so a typo fails here instead of mid-match.
-- Run from repo root: lune run tests/config_refs.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local function config(name: string): any
	local path = `src/shared/Config/{name}.luau`
	local env = {
		Color3 = {
			fromRGB = function(r, g, b)
				return { r, g, b }
			end,
		},
	}
	return luau.load(fs.readFile(path), { debugName = path, environment = env })()
end

local Abilities, Banners, Enemies = config("Abilities"), config("Banners"), config("Enemies")
local Equipment, Levels, Rarities = config("Equipment"), config("Levels"), config("Rarities")
local Towers, Troops = config("Towers"), config("Troops")
local Waves, Weapons = config("Waves"), config("Weapons")
local passivesSource = fs.readFile("src/server/Passives.luau")

local failures = 0
local function check(ok: any, msg: string)
	if not ok then
		failures += 1
		print("  FAIL " .. msg)
	end
end

for id, a in Abilities do
	check(fs.isFile(`src/server/Effects/{a.Effect}.luau`), `Abilities.{id}: no Effects/{a.Effect}.luau`)
	if a.Effect == "Summon" then
		check(Troops[a.Params.UnitId], `Abilities.{id}: unknown troop {a.Params.UnitId}`)
	end
end

for tableName, items in { Weapons = Weapons, Equipment = Equipment } do
	for id, item in items :: any do
		local where = `{tableName}.{id}`
		check(Rarities.Tiers[item.Rarity], `{where}: unknown rarity {item.Rarity}`)
		for _, ability in item.Abilities or {} do
			check(Abilities[ability], `{where}: unknown ability {ability}`)
		end
		local passive = item.Passive
		if passive then
			check(string.find(passivesSource, `\n\t{passive.Id} = `), `{where}: unknown passive {passive.Id}`)
			local ability = passive.Params.Ability
			check(ability == nil or Abilities[ability], `{where}: unknown passive ability {ability}`)
		end
	end
end

for id, t in Towers do
	for _, variant in t.Variants or {} do
		check(Towers[variant] and Towers[variant].BaseOf == id, `Towers.{id}: bad variant {variant}`)
	end
	check(t.BaseOf == nil or Towers[t.BaseOf], `Towers.{id}: unknown BaseOf {t.BaseOf}`)
	for n, level in t.Levels do
		check(level.Troop == nil or Troops[level.Troop], `Towers.{id} L{n}: unknown troop {level.Troop}`)
		local onHit = level.OnHit
		check(onHit == nil or Abilities[onHit.Ability], `Towers.{id} L{n}: unknown OnHit ability`)
	end
end

for id, b in Banners do
	local pooled = {}
	for rarity, pool in b.Pools do
		check(Rarities.Tiers[rarity], `Banners.{id}: unknown rarity {rarity}`)
		for _, item in pool do
			pooled[item] = true
			check(
				Weapons[item] or Equipment[item] or Towers[item] or Troops[item],
				`Banners.{id}: unknown item {item}`
			)
		end
	end
	for _, item in b.Featured or {} do
		check(pooled[item], `Banners.{id}: featured {item} is not in any pool`)
	end
end

-- Levels without waves are still being planned; levels with waves must be playable.
for levelId, nights in Waves do
	local level = Levels[levelId]
	check(level, `Waves.{levelId}: no such level`)
	check(
		level and #nights == level.Nights,
		`Waves.{levelId}: {#nights} nights, Levels says {level and level.Nights}`
	)
	local mapPath = `src/maps/{levelId}.model.json`
	local map = if fs.isFile(mapPath) then fs.readFile(mapPath) else nil
	check(map, `Waves.{levelId}: no {mapPath}`)
	for n, groups in nights do
		for _, g in groups do
			check(Enemies[g.Enemy], `Waves.{levelId} night {n}: unknown enemy {g.Enemy}`)
			check(
				map == nil or string.find(map, `"Lane_{g.Lane}"`, 1, true),
				`Waves.{levelId} night {n}: no lane {g.Lane}`
			)
		end
	end
end

print(if failures == 0 then "ALL PASSED" else `{failures} FAILED`)
process.exit(if failures == 0 then 0 else 1)
