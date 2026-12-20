--!strict
return {
	IronSword = { Name = "Iron Sword", Rarity = "Common", Type = "Melee", Damage = 10, Range = 5, AttackRate = 1.2, Abilities = {} },
	Frostbow  = { Name = "Frostbow", Rarity = "Epic", Type = "Ranged", Damage = 14, Range = 40, AttackRate = 1.0,
		Abilities = { "FrostNova" }, Passive = { Id = "ChillOnHit", Params = { Percent = 10, Duration = 1.5 } } },
	Stormcaller = { Name = "Stormcaller", Rarity = "Mythic", Type = "Melee", Damage = 22, Range = 6, AttackRate = 1.1,
		Abilities = { "Cleave", "StormArc" }, Passive = { Id = "EveryNthHitChains", Params = { N = 4, Ability = "StormArc" } } },
}
