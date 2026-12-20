--!strict
-- Shared context passed to every Effects/* module: apply(ctx, params).
export type Ctx = {
	Combat: any, -- CombatService
	Source: Instance, -- attacker (hero character); credited for kills
	Origin: Vector3, -- caster position
	Position: Vector3, -- resolved target point
	Target: Instance?, -- resolved target entity ("Enemy" abilities)
	DamageMult: number, -- caster's outgoing damage multiplier
	Key: string, -- ability id (refresh/stack identity)
	Fx: (data: { [string]: any }) -> (), -- broadcast this ability's VFX
}
return {}
