--!strict
-- Effect: Chain. params: { Damage, Jumps, Range, Falloff }. Hits ctx.Target, then jumps to the nearest unhit
-- enemy within Range of the last target, up to Jumps more times; damage *= Falloff per jump.
local EffectContext = require(script.Parent.Parent.Util.EffectContext)

return {
	apply = function(
		ctx: EffectContext.Ctx,
		params: { Damage: number, Jumps: number, Range: number, Falloff: number }
	)
		local combat = ctx.Combat
		local current: Instance? = ctx.Target
		local hit: { [Instance]: boolean } = {}
		local points = { ctx.Origin }
		local dmg = params.Damage * ctx.DamageMult
		for _ = 0, params.Jumps do
			if not current then
				break
			end
			local pos = combat.positionOf(current)
			hit[current] = true
			table.insert(points, pos)
			combat:Damage(current, dmg, ctx.Source, "Ability")
			dmg *= params.Falloff
			local nextEntry = combat:Nearest("Enemy", pos, params.Range, function(e)
				return not hit[e.Instance]
			end)
			current = nextEntry and nextEntry.Instance
		end
		ctx.Fx({ Points = points })
	end,
}
