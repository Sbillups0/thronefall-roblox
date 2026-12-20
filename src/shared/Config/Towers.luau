--!strict
-- Structures buildable on BuildSpots. AttackRate = attacks/sec; Range in studs. Variants are gacha-unlocked skins+mechanics of a base structure.
return {
	ArcherTower = {
		Category = "Tower",
		Levels = {
			{ Cost = 20, MaxHealth = 150, Damage = 6, Range = 30, AttackRate = 1.0 },
			{ Cost = 35, MaxHealth = 250, Damage = 10, Range = 34, AttackRate = 1.2 },
		},
		Variants = { "FlameArcherTower" },
	},
	Barracks = {
		Category = "Barracks",
		Levels = {
			{ Cost = 30, MaxHealth = 250, Troop = "Footman", SquadSize = 3, RespawnTime = 15 },
			{ Cost = 50, MaxHealth = 400, Troop = "Footman", SquadSize = 5, RespawnTime = 12 },
		},
		Variants = {},
	},
	Wall = {
		Category = "Wall",
		Levels = { { Cost = 10, MaxHealth = 300 }, { Cost = 20, MaxHealth = 700 } },
		Variants = {},
	},
	Farm = {
		Category = "Economy",
		Levels = {
			{ Cost = 15, MaxHealth = 120, GoldPerDay = 5 },
			{ Cost = 30, MaxHealth = 200, GoldPerDay = 10 },
		},
		Variants = {},
	},
	-- Gacha variant (unlocked via banner):
	FlameArcherTower = {
		Category = "Tower",
		Rarity = "Epic",
		BaseOf = "ArcherTower",
		Levels = {
			{
				Cost = 25,
				MaxHealth = 150,
				Damage = 6,
				Range = 30,
				AttackRate = 1.0,
				OnHit = { Ability = "Burn" },
			},
		},
	},
}
