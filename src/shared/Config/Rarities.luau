--!strict
-- Rarity tiers. Weight = base drop % (sums to 100). Banners may override.
-- Higher tiers MUST grant unique abilities/passives, not just stats.
return {
	Order = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic" },
	Tiers = {
		Common    = { Weight = 50.0, Color = Color3.fromRGB(170, 170, 170), StatMult = 1.00, PassiveSlots = 0, PullVFX = "Pull_Common",    DupeShards = 1 },
		Uncommon  = { Weight = 28.0, Color = Color3.fromRGB(80, 200, 90),   StatMult = 1.15, PassiveSlots = 0, PullVFX = "Pull_Uncommon",  DupeShards = 2 },
		Rare      = { Weight = 14.0, Color = Color3.fromRGB(60, 140, 255),  StatMult = 1.35, PassiveSlots = 1, PullVFX = "Pull_Rare",      DupeShards = 4 },
		Epic      = { Weight = 6.0,  Color = Color3.fromRGB(170, 80, 255),  StatMult = 1.60, PassiveSlots = 1, PullVFX = "Pull_Epic",      DupeShards = 8 },
		Legendary = { Weight = 1.7,  Color = Color3.fromRGB(255, 170, 30),  StatMult = 1.90, PassiveSlots = 2, PullVFX = "Pull_Legendary", DupeShards = 16 },
		Mythic    = { Weight = 0.3,  Color = Color3.fromRGB(255, 50, 90),   StatMult = 2.30, PassiveSlots = 2, PullVFX = "Pull_Mythic",    DupeShards = 32 },
	},
	-- Pity (counters per banner PityGroup, persisted in DataService).
	Pity = {
		EpicGuaranteeEvery = 10,       -- every 10th pull is >= Epic
		LegendarySoftPityStart = 60,   -- after 60 pulls w/o Legendary+, +6% Legendary per pull
		LegendarySoftPityStep = 6.0,
		LegendaryHardPity = 80,        -- 80th pull guaranteed >= Legendary
		MythicHardPity = 200,          -- 200 pulls w/o Mythic -> guaranteed Mythic
		FeaturedRateUp = 0.5,          -- on a Legendary+ hit, 50% featured; loss guarantees next is featured
	},
	-- Duplicates convert to shards; shards buy ascension stars. Each star adds StatPerStar to the item's stats;
	-- reaching a milestone multiplies the passive params listed in the item's Passive.Scales by Mult.
	Ascension = {
		MaxStars = 5,
		ShardCost = { 2, 4, 8, 12, 20 }, -- cost of star 1..5
		StatPerStar = 0.04,
		PassiveMilestones = { { Stars = 1, Mult = 1.15 }, { Stars = 3, Mult = 1.35 }, { Stars = 5, Mult = 1.6 } },
	},
}
