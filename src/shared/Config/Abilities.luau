--!strict
-- Abilities = effect module + params. Items reference ability ids; new items are data only.
-- Target: "Self" (centered on hero) | "Point" (aim point, clamped to Range) | "Enemy" (enemy nearest the aim point).
return {
	Cleave       = { Effect = "AoEDamage", Target = "Self", Params = { Damage = 15, Radius = 6 }, Cooldown = 4,  VFX = "Cleave" },
	FrostNova    = { Effect = "Slow",      Target = "Self", Params = { Percent = 40, Duration = 3, Radius = 12 }, Cooldown = 10, VFX = "FrostNova" },
	StormArc     = { Effect = "Chain",     Target = "Enemy", Range = 30, Params = { Damage = 30, Jumps = 4, Range = 12, Falloff = 0.8 }, Cooldown = 8, VFX = "Lightning" },
	Burn         = { Effect = "DamageOverTime", Target = "Enemy", Range = 30, Params = { DamagePerTick = 2, Ticks = 4, Interval = 0.5 }, Cooldown = 0, VFX = "Burn" },
	CallOfBanner = { Effect = "Summon",    Target = "Self", Params = { UnitId = "Footman", Count = 2, Duration = 20 }, Cooldown = 30, VFX = "Summon" },
}
