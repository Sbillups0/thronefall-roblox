--!strict
return {
	LeatherVest   = { Name = "Leather Vest", Slot = "Armor", Rarity = "Common", Stats = { MaxHealth = 20 } },
	WardensPlate  = { Name = "Warden's Plate", Slot = "Armor", Rarity = "Rare", Stats = { MaxHealth = 60, Armor = 5 },
		Passive = { Id = "ThornsOnHit", Params = { Reflect = 0.15 }, Scales = { "Reflect" } } },
	ScoutCharm    = { Name = "Scout's Charm", Slot = "Trinket", Rarity = "Uncommon", Stats = { Damage = 0.05 } },
	CrownOfDusk   = { Name = "Crown of Dusk", Slot = "Trinket", Rarity = "Legendary", Stats = { Damage = 0.1 },
		Passive = { Id = "NightPower", Params = { DamageBonusAtNight = 0.25 }, Scales = { "DamageBonusAtNight" } } },
}
