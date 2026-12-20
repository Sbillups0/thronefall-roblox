--!strict
-- Effect: AoEDamage. params: { Damage, Radius }. Hits every enemy within Radius of ctx.Position.
local EffectContext = require(script.Parent.Parent.Util.EffectContext)

return {
	apply = function(ctx: EffectContext.Ctx, params: { Damage: number, Radius: number })
		for _, e in ctx.Combat:QueryRadius("Enemy", ctx.Position, params.Radius) do
			ctx.Combat:Damage(e.Instance, params.Damage * ctx.DamageMult, ctx.Source, "Ability")
		end
		ctx.Fx({ Position = ctx.Position, Radius = params.Radius })
	end,
}
