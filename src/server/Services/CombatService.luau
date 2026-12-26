--!strict
-- CombatService: Single authority for damage. Tracks health of registered entities (enemies, structures, Keep);
-- Humanoid characters take damage through their Humanoid. Health mirrored to Health/MaxHealth attributes for UI.
-- Also owns status effects (slows), damage-taken modifiers (armor/thorns), kill listeners and damage-number events.
local Net = require(game:GetService("ReplicatedStorage").Shared.Net)

local CombatService = {}

export type DamageModifier = (amount: number, source: Instance?) -> number
export type KillListener = (target: Instance, source: Instance?) -> ()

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
local modifiers: { [Instance]: DamageModifier? } = {}
local slows: { [Instance]: { Percent: number, Expires: number } } = {}
local killListeners: { KillListener } = {}
local damageNumber: UnreliableRemoteEvent

local MAX_SLOW = 90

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

function CombatService:Start()
	damageNumber = Net.unreliable("DamageNumber")
end

local function showDamage(target: Instance, amount: number, kind: string?)
	if damageNumber then
		local pos = CombatService.positionOf(target) + Vector3.new(0, 2, 0)
		damageNumber:FireAllClients(pos, math.max(1, math.round(amount)), kind)
	end
end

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
	slows[inst] = nil
end

-- Modifier runs on every hit to inst before health changes (armor, thorns). nil clears.
function CombatService:SetDamageModifier(inst: Instance, fn: DamageModifier?)
	modifiers[inst] = fn
end

-- Called after any registered entity dies from Damage (OnKill passives).
function CombatService:OnKilled(fn: KillListener)
	table.insert(killListeners, fn)
end

-- Strongest slow wins; an equal or stronger slow replaces and refreshes. Registered live entities only.
function CombatService:ApplySlow(inst: Instance, percent: number, duration: number)
	local e = entries[inst]
	if not e or not e.Alive or percent <= 0 or duration <= 0 then
		return
	end
	local now = os.clock()
	local cur = slows[inst]
	if cur and cur.Expires > now and cur.Percent > percent then
		return
	end
	slows[inst] = { Percent = math.min(percent, MAX_SLOW), Expires = now + duration }
	inst:SetAttribute("SlowedUntil", workspace:GetServerTimeNow() + duration)
end

-- Movement multiplier from active slows (1 = unslowed).
function CombatService:GetSpeedMult(inst: Instance): number
	local s = slows[inst]
	if not s then
		return 1
	elseif s.Expires <= os.clock() then
		slows[inst] = nil
		return 1
	end
	return 1 - s.Percent / 100
end

-- All live entries of `team` whose edge is within `radius` of origin (horizontal).
function CombatService:QueryRadius(
	team: Team,
	origin: Vector3,
	radius: number,
	filter: ((Entry) -> boolean)?
): { Entry }
	local out = {}
	for inst, e in entries do
		if e.Team == team and e.Alive and (not filter or filter(e)) then
			local d = CombatService.positionOf(inst) - origin
			if Vector3.new(d.X, 0, d.Z).Magnitude - e.Radius <= radius then
				table.insert(out, e)
			end
		end
	end
	return out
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

-- The only damage path. `kind` tags the damage number (e.g. "Ability", "DoT"). Returns true if this hit killed.
function CombatService:Damage(target: Instance, amount: number, source: Instance?, kind: string?): boolean
	if amount ~= amount or amount <= 0 or amount == math.huge then
		return false
	end
	local e = entries[target]
	local hum = if e then nil else target:FindFirstChildOfClass("Humanoid")
	if (e and not e.Alive) or (not e and not (hum and hum.Health > 0)) then
		return false
	end
	local mod = modifiers[target]
	if mod then
		amount = mod(amount, source)
		if amount ~= amount or amount <= 0 then
			return false
		end
	end
	if e then
		if e.Team == "Enemy" then
			showDamage(target, amount, kind)
		end
		setHealth(e, math.max(0, e.Health - amount))
		if e.Health <= 0 then
			e.Alive = false
			if e.OnDeath then
				e.OnDeath(e, source)
			end
			for _, fn in killListeners do
				task.spawn(fn, target, source)
			end
			return true
		end
		return false
	elseif hum then
		showDamage(target, amount, "Hurt")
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
