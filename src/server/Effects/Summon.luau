--!strict
-- Effect: Summon. params: { UnitId, Count, Duration }. Spawns a temporary TroopService squad (Config.Troops stats)
-- at ctx.Position that follows the caster's hero for Duration seconds (holds in place if the caster isn't a player).
local Players = game:GetService("Players")
local Troops = require(game:GetService("ReplicatedStorage").Shared.Config.Troops)
local EffectContext = require(script.Parent.Parent.Util.EffectContext)

return {
	apply = function(ctx: EffectContext.Ctx, params: { UnitId: string, Count: number, Duration: number })
		if not Troops[params.UnitId] then
			warn(`[Summon] Unknown unit {params.UnitId}`)
			return
		end
		-- Lazy require: TroopService is a singleton module, same instance the registry holds.
		local TroopService = require(script.Parent.Parent.Services.TroopService) :: any
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { ctx.Source }
		local hit = workspace:Raycast(ctx.Position, Vector3.new(0, -50, 0), rp)
		local ground =
			Vector3.new(ctx.Position.X, if hit then hit.Position.Y else ctx.Position.Y - 3, ctx.Position.Z)
		local owner = if ctx.Source:IsA("Model") then Players:GetPlayerFromCharacter(ctx.Source) else nil
		TroopService:SpawnTemporary(params.UnitId, ground, params.Count, params.Duration, owner)
		ctx.Fx({ Position = ctx.Position, Radius = 4 })
	end,
}
