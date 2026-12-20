--!strict
-- Effect: Slow. params: { Percent, Duration, Radius? }. Radius -> every enemy around ctx.Position; else ctx.Target.
local EffectContext = require(script.Parent.Parent.Util.EffectContext)

return {
	apply = function(ctx: EffectContext.Ctx, params: { Percent: number, Duration: number, Radius: number? })
		if params.Radius then
			for _, e in ctx.Combat:QueryRadius("Enemy", ctx.Position, params.Radius) do
				ctx.Combat:ApplySlow(e.Instance, params.Percent, params.Duration)
			end
		elseif ctx.Target then
			ctx.Combat:ApplySlow(ctx.Target, params.Percent, params.Duration)
		end
		ctx.Fx({ Position = ctx.Position, Radius = params.Radius or 3 })
	end,
}
