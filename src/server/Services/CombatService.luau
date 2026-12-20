--!strict
-- CombatService: Single authority for damage. Tracks health of registered entities (enemies, structures, Keep);
-- Humanoid characters take damage through their Humanoid. Health mirrored to Health/MaxHealth attributes for UI.
local CombatService = {}

export type Team = "Enemy" | "Defender"
export type Entry = {
	Instance: Instance,
	Team: Team,
	Kind: string, -- "Enemy" | "Structure" | "Keep"
	Category: string?, -- structure category (Tower/Wall/Economy/...)
	Health: number,
	MaxHealth: number,
	Radius: number, -- horizontal half-extent, for edge distance
	Alive: boolean,
	OnDeath: ((entry: Entry, source: Instance?) -> ())?,
	OnHealthChanged: ((entry: Entry) -> ())?,
}
export type RegisterOpts = {
	Team: Team,
	Kind: string,
	MaxHealth: number,
	Category: string?,
	OnDeath: ((entry: Entry, source: Instance?) -> ())?,
	OnHealthChanged: ((entry: Entry) -> ())?,
}

local entries: { [Instance]: Entry } = {}

function CombatService.positionOf(inst: Instance): Vector3
	if inst:IsA("BasePart") then
		return inst.Position
	elseif inst:IsA("Model") then
		return inst:GetPivot().Position
	end
	return Vector3.zero
end

local function radiusOf(inst: Instance): number
	local size = if inst:IsA("BasePart")
		then inst.Size
		elseif inst:IsA("Model") then inst:GetExtentsSize()
		else Vector3.zero
	return math.max(size.X, size.Z) / 2
end

local function setHealth(e: Entry, hp: number)
	e.Health = hp
	e.Instance:SetAttribute("Health", math.ceil(hp))
	if e.OnHealthChanged then
		e.OnHealthChanged(e)
	end
end

function CombatService:Init(_registry: { [string]: any }) end

function CombatService:Start() end

function CombatService:Register(inst: Instance, opts: RegisterOpts): Entry
	local e: Entry = {
		Instance = inst,
		Team = opts.Team,
		Kind = opts.Kind,
		Category = opts.Category,
		Health = opts.MaxHealth,
		MaxHealth = opts.MaxHealth,
		Radius = radiusOf(inst),
		Alive = true,
		OnDeath = opts.OnDeath,
		OnHealthChanged = opts.OnHealthChanged,
	}
	entries[inst] = e
	inst:SetAttribute("MaxHealth", math.ceil(opts.MaxHealth))
	setHealth(e, opts.MaxHealth)
	return e
end

function CombatService:Unregister(inst: Instance)
	entries[inst] = nil
end

function CombatService:Get(inst: Instance): Entry?
	return entries[inst]
end

-- True if inst is a live registered entity or a character with a living Humanoid.
function CombatService:IsAlive(inst: Instance): boolean
	local e = entries[inst]
	if e then
		return e.Alive
	end
	if not inst.Parent then
		return false
	end
	local hum = inst:FindFirstChildOfClass("Humanoid")
	return hum ~= nil and hum.Health > 0
end

-- The only damage path. Returns true if this hit killed the target.
function CombatService:Damage(target: Instance, amount: number, source: Instance?): boolean
	if amount ~= amount or amount <= 0 or amount == math.huge then
		return false
	end
	local e = entries[target]
	if e then
		if not e.Alive then
			return false
		end
		setHealth(e, math.max(0, e.Health - amount))
		if e.Health <= 0 then
			e.Alive = false
			if e.OnDeath then
				e.OnDeath(e, source)
			end
			return true
		end
		return false
	end
	local hum = target:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		hum:TakeDamage(amount)
		return hum.Health <= 0
	end
	return false
end

-- Revive/heal to full; optionally change max health (upgrades).
function CombatService:Restore(inst: Instance, maxHealth: number?)
	local e = entries[inst]
	if not e then
		return
	end
	if maxHealth then
		e.MaxHealth = maxHealth
		inst:SetAttribute("MaxHealth", math.ceil(maxHealth))
	end
	e.Alive = true
	setHealth(e, e.MaxHealth)
end

-- Nearest live entry of `team` whose edge is within `radius` of origin (horizontal). Returns entry and edge distance.
function CombatService:Nearest(
	team: Team,
	origin: Vector3,
	radius: number,
	filter: ((Entry) -> boolean)?
): (Entry?, number)
	local best: Entry?, bestDist = nil, math.huge
	for inst, e in entries do
		if e.Team == team and e.Alive and (not filter or filter(e)) then
			local d = CombatService.positionOf(inst) - origin
			local dist = Vector3.new(d.X, 0, d.Z).Magnitude - e.Radius
			if dist <= radius and dist < bestDist then
				best, bestDist = e, dist
			end
		end
	end
	return best, bestDist
end

return CombatService
