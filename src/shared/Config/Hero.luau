--!strict
-- Hero tuning shared by server (authority) and client (prediction/UI only).
return {
	Base = { MaxHealth = 100, WalkSpeed = 16 },
	DefaultLoadout = { Weapon = "IronSword", Armor = "LeatherVest" },
	ArmorK = 20, -- damage taken *= 1 - Armor / (Armor + ArmorK)
	MeleeArc = 120, -- degrees, centered on aim
	ProjectileRadius = 1.5, -- ranged hitscan half-width (studs)
	RangeSlack = 2, -- studs of latency tolerance on server range checks
	AttackGrace = 0.1, -- seconds an attack may arrive early (network jitter)
	AbilityTargetRadius = 10, -- "Enemy" abilities snap to the nearest enemy within this of the aim point
	RespawnNight = 10, -- seconds; heroes that die at night respawn at the Keep after this
	RespawnDay = 2,
	-- Debug equip (`/equip <ItemId>` in chat). Allowed in Studio, for the place's owner, or listed user ids.
	DebugEquip = true,
	DebugUserIds = {} :: { number },
}
