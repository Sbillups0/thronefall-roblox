--!strict
-- WaveService: Spawns night waves from Config.Waves along Lane_* waypoints to the Keep; scales HP/count via
-- Config.Scaling; enemies retarget per Config.Enemies.Targets; ends night when spawns are exhausted and all are dead.
-- Enemies are anchored greybox parts moved in one Heartbeat via BulkMoveTo (no per-unit connections).
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Config = game:GetService("ReplicatedStorage").Shared.Config
local Enemies = require(Config.Enemies)
local Waves = require(Config.Waves)
local Scaling = require(Config.Scaling)

local AGGRO = 14 -- default acquire radius (edge distance) for structures/heroes
local ECONOMY_AGGRO = 40 -- Targets = "Economy" seeks farms from further away
local WALL_BLOCK = 4 -- any enemy this close to a wall stops and attacks it
local DEFAULT_RANGE = 3
local DEFAULT_ATTACK_RATE = 1
local RETARGET_INTERVAL = 0.25
local WAYPOINT_REACHED = 1.5
local BASE_SIZE = Vector3.new(2, 3, 2)

type Enemy = {
	Part: BasePart,
	Def: any,
	Lane: { Vector3 }, -- ground positions; last = Keep
	Wp: number,
	Target: Instance?,
	TargetRadius: number,
	NextAttack: number,
	NextRetarget: number,
}

local WaveService = {}

local services: { [string]: any }
local enemies: { [BasePart]: Enemy } = {}
local alive = 0
local pendingSpawns = 0
local nightToken = 0
local laneCache: { [string]: { Vector3 } } = {}
local folder: Folder

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function groundOf(inst: Instance): Vector3
	if inst:IsA("BasePart") then
		return inst.Position - Vector3.new(0, inst.Size.Y / 2, 0)
	elseif inst:IsA("Model") then
		local cf, size = inst:GetBoundingBox()
		return cf.Position - Vector3.new(0, size.Y / 2, 0)
	end
	return services.CombatService.positionOf(inst)
end

function WaveService:Init(registry: { [string]: any })
	services = registry
end

function WaveService:Start()
	folder = Instance.new("Folder")
	folder.Name = "Enemies"
	folder.Parent = workspace
	RunService.Heartbeat:Connect(function(dt)
		self:_step(dt)
	end)
end

function WaveService:GetRemaining(): number
	return alive + pendingSpawns
end

-- Waypoints tagged Lane_<name>, sorted by Order attribute; Keep appended as the final point.
function WaveService:_lane(name: string): { Vector3 }?
	local cached = laneCache[name]
	if cached then
		return cached
	end
	local parts = CollectionService:GetTagged(`Lane_{name}`)
	if #parts == 0 then
		return nil
	end
	table.sort(parts, function(a, b)
		return (tonumber(a:GetAttribute("Order")) or 0) < (tonumber(b:GetAttribute("Order")) or 0)
	end)
	local lane = {}
	for _, p in parts do
		table.insert(lane, groundOf(p))
	end
	local keep = services.MatchService:GetKeep()
	if keep then
		table.insert(lane, groundOf(keep))
	end
	laneCache[name] = lane
	return lane
end

function WaveService:StartNight(levelId: string, night: number, playerCount: number)
	nightToken += 1
	local token = nightToken
	local groups = Waves[levelId] and Waves[levelId][night]
	if not groups then
		warn(`[WaveService] No wave for {levelId} night {night}`)
		task.defer(services.MatchService.OnNightCleared, services.MatchService)
		return
	end
	local countMult = Scaling.EnemyCountMult[playerCount] or 1
	local hpMult = Scaling.EnemyHealthMult[playerCount] or 1
	for _, g in groups do
		local count = math.max(1, math.floor(g.Count * countMult + 0.5))
		pendingSpawns += count
		task.spawn(function()
			task.wait(g.Delay or 0)
			for i = 1, count do
				if token ~= nightToken then
					return
				end
				pendingSpawns -= 1
				self:_spawn(g.Enemy, g.Lane, hpMult)
				if i < count then
					task.wait(g.Interval or 1)
				end
			end
		end)
	end
	services.MatchService:MarkDirty()
end

function WaveService:_spawn(enemyId: string, laneName: string, hpMult: number)
	local def = Enemies[enemyId]
	local lane: { Vector3 }? = self:_lane(laneName)
	if not def or not lane then
		warn(`[WaveService] Bad spawn: enemy={enemyId} lane={laneName}`)
		self:_checkCleared()
		return
	end
	local part = Instance.new("Part")
	part.Name = enemyId
	part.Size = BASE_SIZE * (def.Scale or 1)
	part.Color = def.Color or Color3.fromRGB(170, 40, 40)
	part.Anchored = true
	part.CanCollide = false
	part.CFrame = CFrame.new(lane[1] + Vector3.new(0, part.Size.Y / 2, 0))
	part.Parent = folder
	part:AddTag("Enemy")

	enemies[part] = {
		Part = part,
		Def = def,
		Lane = lane,
		Wp = math.min(2, #lane),
		Target = nil,
		TargetRadius = 0,
		NextAttack = 0,
		NextRetarget = 0,
	}
	alive += 1
	services.CombatService:Register(part, {
		Team = "Enemy",
		Kind = "Enemy",
		MaxHealth = def.MaxHealth * hpMult,
		OnDeath = function()
			self:_remove(part, true)
		end,
	})
	services.MatchService:MarkDirty()
end

-- Debug/stress spawns (TroopService stress test). Not counted toward night progress beyond `alive`.
function WaveService:SpawnDebug(enemyId: string, laneName: string)
	self:_spawn(enemyId, laneName, 1)
end

function WaveService:_remove(part: BasePart, bounty: boolean)
	local e = enemies[part]
	if not e then
		return
	end
	enemies[part] = nil
	alive -= 1
	services.CombatService:Unregister(part)
	if bounty then
		services.EconomyService:AddIncome(e.Def.GoldBounty or 0)
	end
	part:Destroy()
	services.MatchService:MarkDirty()
	self:_checkCleared()
end

function WaveService:_checkCleared()
	if alive == 0 and pendingSpawns == 0 and services.MatchService:GetPhase() == "Night" then
		task.defer(services.MatchService.OnNightCleared, services.MatchService)
	end
end

function WaveService:Clear()
	nightToken += 1
	pendingSpawns = 0
	for part in enemies do
		services.CombatService:Unregister(part)
		part:Destroy()
	end
	table.clear(enemies)
	alive = 0
end

-- Targeting --------------------------------------------------------------

function WaveService:_acquire(e: Enemy): (Instance?, number)
	local combat = services.CombatService
	local pos = e.Part.Position
	local mode = e.Def.Targets

	local wall = combat:Nearest("Defender", pos, WALL_BLOCK, function(x)
		return x.Category == "Wall"
	end)
	if wall then
		return wall.Instance, wall.Radius
	end

	if mode == "Economy" then
		local farm = combat:Nearest("Defender", pos, ECONOMY_AGGRO, function(x)
			return x.Category == "Economy"
		end)
		if farm then
			return farm.Instance, farm.Radius
		end
	end

	local best, bestDist = combat:Nearest(
		"Defender",
		pos,
		AGGRO,
		if mode == "Structures"
			then function(x)
				return x.Kind ~= "Troop"
			end
			else nil
	)
	local bestInst: Instance?, bestRadius =
		if best then best.Instance else nil, if best then best.Radius else 0

	if mode == "Nearest" then
		for _, p in Players:GetPlayers() do
			local char = p.Character
			local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
			if char and root and combat:IsAlive(char) then
				local d = flat(root.Position - pos).Magnitude
				if d <= AGGRO and d < bestDist then
					bestInst, bestDist, bestRadius = char, d, 1
				end
			end
		end
	end
	if bestInst then
		return bestInst, bestRadius
	end

	-- Heading to the final waypoint (the Keep): attack it.
	local keep = services.MatchService:GetKeep()
	if keep and e.Wp >= #e.Lane and combat:IsAlive(keep) then
		local entry = combat:Get(keep)
		return keep, if entry then entry.Radius else 0
	end
	return nil, 0
end

function WaveService:_step(dt: number)
	if alive == 0 then
		return
	end
	local combat = services.CombatService
	local now = os.clock()
	local parts: { BasePart } = {}
	local cframes: { CFrame } = {}

	for part, e in enemies do
		if now >= e.NextRetarget or (e.Target and not combat:IsAlive(e.Target)) then
			e.Target, e.TargetRadius = self:_acquire(e)
			e.NextRetarget = now + RETARGET_INTERVAL
		end
		local pos = part.Position
		local half = part.Size.Y / 2
		local goal: Vector3?
		local target = e.Target
		if target then
			local tpos = combat.positionOf(target)
			local dist = flat(tpos - pos).Magnitude - e.TargetRadius
			if dist <= (e.Def.Range or DEFAULT_RANGE) then
				if now >= e.NextAttack then
					e.NextAttack = now + 1 / (e.Def.AttackRate or DEFAULT_ATTACK_RATE)
					combat:Damage(target, e.Def.Damage, part)
				end
				local face = flat(tpos - pos)
				if face.Magnitude > 0.01 then
					table.insert(parts, part)
					table.insert(cframes, CFrame.lookAt(pos, pos + face))
				end
				continue
			end
			goal = Vector3.new(tpos.X, pos.Y - half, tpos.Z)
		else
			local wp = e.Lane[e.Wp]
			if flat(wp - pos).Magnitude <= WAYPOINT_REACHED and e.Wp < #e.Lane then
				e.Wp += 1
				wp = e.Lane[e.Wp]
			end
			goal = wp
		end
		if goal then
			local ground = pos - Vector3.new(0, half, 0)
			local delta = goal - ground
			local dist = flat(delta).Magnitude
			if dist > 0.05 then
				local t = math.min(1, (e.Def.Speed * combat:GetSpeedMult(part) * dt) / dist)
				local newPos = ground + delta * t + Vector3.new(0, half, 0)
				table.insert(parts, part)
				table.insert(cframes, CFrame.lookAt(newPos, newPos + flat(delta)))
			end
		end
	end
	if #parts > 0 then
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

return WaveService
