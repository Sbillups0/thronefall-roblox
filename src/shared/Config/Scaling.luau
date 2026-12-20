--!strict
-- Co-op scaling by player count (index = players in match).
return {
	EnemyHealthMult = { 1.0, 1.5, 1.9, 2.3 },
	EnemyCountMult  = { 1.0, 1.3, 1.6, 1.9 },
	GoldIncomeMult  = { 1.0, 1.4, 1.7, 2.0 }, -- shared pool
	RewardMult      = { 1.0, 1.0, 1.0, 1.0 }, -- per-player meta reward, no co-op penalty
}
