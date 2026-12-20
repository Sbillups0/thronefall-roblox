--!strict
-- Passive registry: item configs reference passives by Id with Params; HeroService fires the hooks.
-- Hooks: OnHit (basic attack hit), EveryNthHit (every Params.N attacks that hit), OnKill, OnNight, OnDawn,
-- OnDamaged (hero took damage; Amount is pre-mitigation). Hooks other than OnHit/EveryNthHit run deferred.
export type Ctx = {
	Hero: any, -- HeroService hero record (Bonus table for stat buffs)
	HeroService: any,
	Combat: any,
	Target: Instance?,
	Source: Instance?,
	Amount: number?,
}
export type Hook = (ctx: Ctx, params: any) -> ()
export type Passive = {
	OnHit: Hook?,
	EveryNthHit: Hook?,
	OnKill: Hook?,
	OnNight: Hook?,
	OnDawn: Hook?,
	OnDamaged: Hook?,
}

local Passives: { [string]: Passive } = {
	ChillOnHit = {
		OnHit = function(ctx, p)
			if ctx.Target then
				ctx.Combat:ApplySlow(ctx.Target, p.Percent, p.Duration)
			end
		end,
	},
	EveryNthHitChains = {
		EveryNthHit = function(ctx, p)
			ctx.HeroService:CastAbility(ctx.Hero, p.Ability, { Target = ctx.Target })
		end,
	},
	ThornsOnHit = {
		OnDamaged = function(ctx, p)
			local src = ctx.Source
			local entry = src and ctx.Combat:Get(src)
			if src and entry and entry.Team == "Enemy" and ctx.Amount then
				ctx.Combat:Damage(src, ctx.Amount * p.Reflect, ctx.Hero.Character, "Thorns")
			end
		end,
	},
	NightPower = {
		OnNight = function(ctx, p)
			ctx.Hero.Bonus.NightPower = p.DamageBonusAtNight
		end,
		OnDawn = function(ctx)
			ctx.Hero.Bonus.NightPower = nil
		end,
	},
}

return Passives
