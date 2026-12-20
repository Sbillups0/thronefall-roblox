--!strict
-- Item catalog: resolves any inventory/gacha item id (weapon, equipment, tower/troop variant) to kind + rarity,
-- plus ascension helpers shared by server (authority) and client (display).
local Config = script.Parent.Config
local Weapons = require(Config.Weapons) :: { [string]: any }
local Equipment = require(Config.Equipment) :: { [string]: any }
local Towers = require(Config.Towers) :: { [string]: any }
local Rarities = require(Config.Rarities)

export type Kind = "Weapon" | "Equipment" | "Variant"
export type Item = { Id: string, Kind: Kind, Name: string, Rarity: string, Slot: string?, Def: any }

local Items = {}
Items.Kinds = { "Weapon", "Equipment", "Variant" } :: { Kind }

local catalog: { [string]: Item } = {}
for id, d in Weapons do
	catalog[id] = { Id = id, Kind = "Weapon", Name = d.Name, Rarity = d.Rarity, Slot = "Weapon", Def = d }
end
for id, d in Equipment do
	catalog[id] = { Id = id, Kind = "Equipment", Name = d.Name, Rarity = d.Rarity, Slot = d.Slot, Def = d }
end
for id, d in Towers do
	if d.BaseOf then
		catalog[id] =
			{ Id = id, Kind = "Variant", Name = d.Name or id, Rarity = d.Rarity or "Common", Def = d }
	end
end

function Items.get(id: string): Item?
	return catalog[id]
end

function Items.all(): { [string]: Item }
	return catalog
end

function Items.rarityRank(rarity: string): number
	return table.find(Rarities.Order, rarity) or 0
end

-- Stat multiplier from ascension stars (on top of rarity StatMult).
function Items.starStatMult(stars: number): number
	return 1 + Rarities.Ascension.StatPerStar * stars
end

-- Passive param multiplier from the highest milestone reached.
function Items.passiveMult(stars: number): number
	local m = 1
	for _, ms in Rarities.Ascension.PassiveMilestones do
		if stars >= ms.Stars then
			m = ms.Mult
		end
	end
	return m
end

-- Passive params scaled for `stars`: keys listed in passive.Scales are multiplied.
function Items.passiveParams(passive: any, stars: number): { [string]: any }
	local params: { [string]: any } = table.clone(passive.Params or {})
	local m = Items.passiveMult(stars)
	if m ~= 1 then
		for _, k in passive.Scales or {} do
			if type(params[k]) == "number" then
				params[k] *= m
			end
		end
	end
	return params
end

-- Shards needed for the next star, or nil at max.
function Items.nextStarCost(stars: number): number?
	if stars >= Rarities.Ascension.MaxStars then
		return nil
	end
	return Rarities.Ascension.ShardCost[stars + 1]
end

return Items
