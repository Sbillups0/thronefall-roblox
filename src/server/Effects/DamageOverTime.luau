--!strict
-- Effect: DamageOverTime. params: { DamagePerTick, Ticks, Interval }. Applies to ctx.Target.
-- Reapplying the same ability (ctx.Key) to a target refreshes it instead of stacking.
local EffectContext = require(script.Parent.Parent.Util.EffectContext)

local tokens: { [Instance]: { [string]: number } } = setmetatable({}, { __mode = "k" }) :: any

return {
	apply = function(
		ctx: EffectContext.Ctx,
		params: { DamagePerTick: number, Ticks: number, Interval: number }
	)
		local target = ctx.Target
		if not target then
			return
		end
		local byKey = tokens[target]
		if not byKey then
			byKey = {}
			tokens[target] = byKey
		end
		local token = (byKey[ctx.Key] or 0) + 1
		byKey[ctx.Key] = token
		local dmg = params.DamagePerTick * ctx.DamageMult
		ctx.Fx({ Position = ctx.Position, Target = target })
		task.spawn(function()
			for _ = 1, params.Ticks do
				task.wait(params.Interval)
				if byKey[ctx.Key] ~= token or not ctx.Combat:IsAlive(target) then
					return
				end
				ctx.Combat:Damage(target, dmg, ctx.Source, "DoT")
			end
		end)
	end,
}
