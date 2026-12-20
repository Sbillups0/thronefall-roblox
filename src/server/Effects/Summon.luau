--!strict
-- Effect: Summon. params: { UnitId, Count, Duration }. Spawns temporary allied units (Config.Troops stats) around
-- ctx.Position that chase and attack the nearest enemy. Minimal greybox AI; M3's TroopService should own this.
local RunService = game:GetService("RunService")
local Troops = require(game:GetService("ReplicatedStorage").Shared.Config.Troops)
local EffectContext = require(script.Parent.Parent.Util.EffectContext)

local AGGRO = 25
local SIZE = Vector3.new(2, 3, 2)

local function spawnUnit(ctx: EffectContext.Ctx, def: any, unitId: string, pos: Vector3, duration: number)
	local combat = ctx.Combat
	local part = Instance.new("Part")
	part.Name = `Summon_{unitId}`
	part.Size = SIZE
	part.Color = Color3.fromRGB(70, 120, 230)
	part.Anchored = true
	part.CanCollide = false
	part.CFrame = CFrame.new(pos)
	part.Parent = workspace
	local conn: RBXScriptConnection?
	local function cleanup()
		if conn then
			conn:Disconnect()
			conn = nil
		end
		combat:Unregister(part)
		part:Destroy()
	end
	combat:Register(
		part,
		{ Team = "Defender", Kind = "Summon", MaxHealth = def.MaxHealth, OnDeath = cleanup }
	)
	local expires = os.clock() + duration
	local nextAttack = 0
	conn = RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		if now >= expires or not part.Parent then
			cleanup()
			return
		end
		local here = part.Position
		local target, dist = combat:Nearest("Enemy", here, AGGRO)
		if not target then
			return
		end
		local tpos = combat.positionOf(target.Instance)
		local flat = Vector3.new(tpos.X - here.X, 0, tpos.Z - here.Z)
		if dist <= def.Range then
			if now >= nextAttack then
				nextAttack = now + 1 / def.AttackRate
				combat:Damage(target.Instance, def.Damage, part)
			end
		elseif flat.Magnitude > 0.05 then
			local step = math.min(flat.Magnitude, def.Speed * dt)
			local newPos = here + flat.Unit * step
			part.CFrame = CFrame.lookAt(newPos, newPos + flat)
		end
	end)
end

return {
	apply = function(ctx: EffectContext.Ctx, params: { UnitId: string, Count: number, Duration: number })
		local def = Troops[params.UnitId]
		if not def then
			warn(`[Summon] Unknown unit {params.UnitId}`)
			return
		end
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { ctx.Source }
		local hit = workspace:Raycast(ctx.Position, Vector3.new(0, -50, 0), rp)
		local ground = if hit then hit.Position.Y else ctx.Position.Y - 3
		for i = 1, params.Count do
			local a = (i / params.Count) * math.pi * 2
			local x, z = ctx.Position.X + math.cos(a) * 4, ctx.Position.Z + math.sin(a) * 4
			local p = Vector3.new(x, ground + SIZE.Y / 2, z)
			spawnUnit(ctx, def, params.UnitId, p, params.Duration)
		end
		ctx.Fx({ Position = ctx.Position, Radius = 4 })
	end,
}
