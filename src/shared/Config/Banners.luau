--!strict
-- Banner odds are shown to players BEFORE purchase (GetBannerOdds). Rates override Rarities.Tiers weights if present.
return {
	Standard = { Name = "Standard Armory", PityGroup = "Standard", Cost = { Currency = "Crystals", Single = 100, Ten = 900 },
		Pools = {
			Common = { "IronSword", "LeatherVest" }, Uncommon = { "HuntersBow", "ScoutCharm" }, Rare = { "WardensPlate" },
			Epic = { "Frostbow", "FlameArcherTower" }, Legendary = { "CrownOfDusk" }, Mythic = { "Stormcaller" },
		}, Featured = {} },
	StormRateUp = { Name = "Eye of the Storm", PityGroup = "Limited", Cost = { Currency = "Crystals", Single = 100, Ten = 900 },
		Pools = {
			Common = { "IronSword", "LeatherVest" }, Uncommon = { "HuntersBow", "ScoutCharm" }, Rare = { "WardensPlate" },
			Epic = { "Frostbow" }, Legendary = { "CrownOfDusk" }, Mythic = { "Stormcaller" },
		}, Featured = { "Stormcaller" }, EndsAt = 0 },
}
