--!strict
-- TroopService: Squads of allied units. Barracks own a respawning squad (Config.Towers SquadSize/RespawnTime);
-- Summon creates temporary squads. Commands per owner: Rally (point), Follow (owner hero), Hold (where they stand).
-- Unit AI: acquire nearest enemy near the command anchor (leash), fight, return to formation slot.
-- All units move in one Heartbeat via BulkMoveTo; retargeting is staggered (no per-unit connections).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage").Shared
local Troops = require(Shared.Config.Troops)
local Waves = require(Shared.Config.Waves)
local Net = require(Shared.Net)
local RemoteGuard = require(script.Parent.Parent.Util.RemoteGuard)
local T = RemoteGuard.T

export type Command = "Rally" | "Follow" | "Hold"

-- Tuning: how far units may stray from their anchor to fight (studs). Archers add their Range on top.
local LEASH: { [Command]: number } = { Rally = 18, Follow = 14, Hold = 8 }
local RALLY_RANGE = 120 -- max rally distance from the commanding hero
local SPACING = 3 -- formation spacing
local FOLLOW_BACK = 5 -- follow formation sits this far behind the hero
local RETARGET_INTERVAL = 0.25
local SLOT_REACHED = 0.3
local STATE_INTERVAL = 0.25
local UNIT_SIZE = Vector3.new(2, 3, 2)
local OWNER_COLORS = {
	Color3.fromRGB(70, 120, 230),
	Color3.fromRGB(230, 170, 50),
	Color3.fromRGB(60, 190, 120),
	Color3.fromRGB(190, 80, 200),
}

type Unit = {
	Part: BasePart,
	Squad: Squad,
	Slot: number,
	Alive: boolean,
	NextAttack: number,
	NextRetarget: number,
	Target: Instance?,
	TargetRadius: number,
	RespawnAt: number?,
	Expires: number?,
}

type Squad = {
	Id: string,
	Label: string,
	Owner: Player?,
	UnitId: string,
	Def: any,
	Size: number,
	RespawnTime: number,
	Barracks: Instance?,
	Home: Vector3, -- ground point units respawn at
	Command: Command,
	Anchor: Vector3, -- ground point the formation centers on
	Facing: Vector3, -- flat unit vector the formation faces
	Units: { Unit },
	Temporary: boolean,
}

local TroopService = {}

local services: { [string]: any }
local squads: { [string]: Squad } = {}
local squadOrder: { string } = {} -- stable order for UI
local dirtyOwners: { [Player]: boolean } = {}
local squadState: RemoteEvent
local notify: RemoteEvent
local folder: Folder
local lastPhase = "Day"
local tempCounter = 0
local stress: { Until: number, Frames: number, Time: number, Worst: number, NextLog: number }? = nil

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function ownerColor(owner: Player?): Color3
	if not owner then
		return OWNER_COLORS[1]
	end
	return OWNER_COLORS[math.abs(owner.UserId) % #OWNER_COLORS + 1]
end

local function groundOf(inst: Instance): Vector3
	if inst:IsA("BasePart") then
		return inst.Position - Vector3.new(0, inst.Size.Y / 2, 0)
	end
	local cf, size = (inst :: Model):GetBoundingBox()
	return cf.Position - Vector3.new(0, size.Y / 2, 0)
end

local function heroGround(owner: Player?): (Vector3?, Vector3?)
	local char = owner and owner.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not hum or hum.Health <= 0 then
		return nil, nil
	end
	local look = flat(root.CFrame.LookVector)
	return root.Position - Vector3.new(0, hum.HipHeight + root.Size.Y / 2, 0),
		if look.Magnitude > 0.01 then look.Unit else Vector3.zAxis
end

-- Formation slot offset (right, back) for slot i of n.
local function slotOffset(i: number, n: number): (number, number)
	local cols = math.ceil(math.sqrt(n))
	local rows = math.ceil(n / cols)
	local r, c = (i - 1) // cols, (i - 1) % cols
	return (c - (cols - 1) / 2) * SPACING, (r - (rows - 1) / 2) * SPACING
end

local function slotPosition(s: Squad, i: number): Vector3
	local x, z = slotOffset(i, s.Size)
	local fwd = s.Facing
	local right = Vector3.new(-fwd.Z, 0, fwd.X)
	local back = if s.Command == "Follow" then z + FOLLOW_BACK else z
	return s.Anchor + right * x - fwd * back
end

local function markDirty(s: Squad)
	if s.Owner and not s.Temporary then
		dirtyOwners[s.Owner] = true
	end
end

function TroopService:Init(registry: { [string]: any })
	services = registry
end

function TroopService:Start()
	squadState = Net.event("SquadState")
	notify = Net.event("Notify")
	folder = Instance.new("Folder")
	folder.Name = "Troops"
	folder.Parent = workspace

	RemoteGuard.on("TroopCommand", {
		args = { T.string(32), T.oneOf({ "Rally", "Follow", "Hold" }), T.optional(T.vector3(1e5)) },
		rate = 4,
		burst = 6,
	}, function(player, squadId, cmd, pos)
		self:_command(player, squadId, cmd, pos)
	end)
	RemoteGuard.on("DebugTroopStress", { args = {}, rate = 0.2, burst = 1 }, function(player)
		self:_debugStress(player)
	end)

	Players.PlayerRemoving:Connect(function(p)
		dirtyOwners[p] = nil
		local heir = nil
		for _, other in Players:GetPlayers() do
			if other ~= p then
				heir = other
				break
			end
		end
		for _, s in squads do
			if s.Owner == p then
				s.Owner = heir
				if s.Command == "Follow" then
					s.Command = "Hold"
				end
				for _, u in s.Units do
					u.Part.Color = ownerColor(heir)
				end
				markDirty(s)
			end
		end
	end)
	Players.PlayerAdded:Connect(function(p)
		dirtyOwners[p] = true -- send an (empty) initial state
	end)

	RunService.Heartbeat:Connect(function(dt)
		self:_step(dt)
	end)
	while true do
		task.wait(STATE_INTERVAL)
		self:_flushState()
	end
end

-- Squads -----------------------------------------------------------------

function TroopService:_newSquad(id: string, unitId: string, opts: { [string]: any }): Squad
	local s: Squad = {
		Id = id,
		Label = opts.Label or unitId,
		Owner = opts.Owner,
		UnitId = unitId,
		Def = Troops[unitId],
		Size = opts.Size,
		RespawnTime = opts.RespawnTime or 0,
		Barracks = opts.Barracks,
		Home = opts.Home,
		Command = opts.Command or "Hold",
		Anchor = opts.Home,
		Facing = opts.Facing or Vector3.zAxis,
		Units = {},
		Temporary = opts.Temporary == true,
	}
	squads[id] = s
	if not s.Temporary then
		table.insert(squadOrder, id)
	end
	return s
end

function TroopService:_addUnit(s: Squad, slot: number, at: Vector3, expires: number?)
	local part = Instance.new("Part")
	part.Name = s.UnitId
	part.Size = UNIT_SIZE
	part.Color = s.Def.Color or ownerColor(s.Owner)
	part.Anchored = true
	part.CanCollide = false
	part.CFrame = CFrame.lookAt(
		at + Vector3.new(0, UNIT_SIZE.Y / 2, 0),
		at + Vector3.new(0, UNIT_SIZE.Y / 2, 0) + s.Facing
	)
	part:SetAttribute("SquadId", s.Id)
	part:SetAttribute("OwnerUserId", if s.Owner then s.Owner.UserId else 0)
	part.Parent = folder
	local u: Unit = {
		Part = part,
		Squad = s,
		Slot = slot,
		Alive = true,
		NextAttack = 0,
		NextRetarget = os.clock() + math.random() * RETARGET_INTERVAL,
		Target = nil,
		TargetRadius = 0,
		RespawnAt = nil,
		Expires = expires,
	}
	table.insert(s.Units, u)
	services.CombatService:Register(part, {
		Team = "Defender",
		Kind = "Troop",
		MaxHealth = s.Def.MaxHealth,
		OnDeath = function()
			self:_onDeath(u)
		end,
	})
	markDirty(s)
end

function TroopService:_onDeath(u: Unit)
	u.Alive = false
	u.Target = nil
	local s = u.Squad
	markDirty(s)
	if s.Temporary then
		self:_destroyUnit(u)
	else
		u.Part.Parent = nil
		u.RespawnAt = os.clock() + s.RespawnTime
	end
end

function TroopService:_destroyUnit(u: Unit)
	local s = u.Squad
	services.CombatService:Unregister(u.Part)
	u.Part:Destroy()
	local i = table.find(s.Units, u)
	if i then
		table.remove(s.Units, i)
	end
	if s.Temporary and #s.Units == 0 then
		squads[s.Id] = nil
	end
end

function TroopService:_respawn(u: Unit)
	local s = u.Squad
	local at = s.Home + flat(slotPosition(s, u.Slot) - s.Anchor) * 0.5
	u.Part.CFrame = CFrame.new(at + Vector3.new(0, UNIT_SIZE.Y / 2, 0))
	u.Part.Parent = folder
	u.Alive = true
	u.RespawnAt = nil
	u.Target = nil
	services.CombatService:Restore(u.Part)
	markDirty(s)
end

-- Called by BuildService when a Barracks is placed or upgraded. `owner` is the builder (nil on upgrade keeps owner).
function TroopService:SetBarracks(spotId: string, model: Model, stats: { [string]: any }, owner: Player?)
	local unitId = stats.Troop
	if not Troops[unitId] then
		warn(`[TroopService] Barracks {spotId}: unknown troop {unitId}`)
		return
	end
	local body = model.PrimaryPart
	local cf = if body then body.CFrame else model:GetPivot()
	local fwd = flat(cf.LookVector)
	fwd = if fwd.Magnitude > 0.01 then fwd.Unit else Vector3.zAxis
	local ground = groundOf(model)
	local home = ground + fwd * ((if body then body.Size.Z / 2 else 4) + 4)

	local id = `B_{spotId}`
	local s = squads[id]
	if not s then
		s = self:_newSquad(id, unitId, {
			Label = `{unitId}s @ {spotId}`,
			Owner = owner,
			Size = stats.SquadSize,
			RespawnTime = stats.RespawnTime,
			Barracks = model,
			Home = home,
			Facing = fwd,
		})
	end
	local sq = s :: Squad
	sq.Barracks = model
	sq.Home = home
	sq.Size = stats.SquadSize
	sq.RespawnTime = stats.RespawnTime
	if sq.UnitId ~= unitId then -- troop type changed on upgrade: rebuild the squad
		for i = #sq.Units, 1, -1 do
			self:_destroyUnit(sq.Units[i])
		end
		sq.UnitId, sq.Def = unitId, Troops[unitId]
	end
	for i = #sq.Units + 1, sq.Size do
		self:_addUnit(sq, i, home + flat(slotPosition(sq, i) - sq.Anchor) * 0.5)
	end
	markDirty(sq)
end

-- Temporary squad (Summon effect). Follows `owner` if given, else holds at `position`.
function TroopService:SpawnTemporary(
	unitId: string,
	position: Vector3,
	count: number,
	duration: number,
	owner: Player?
)
	if not Troops[unitId] or count < 1 then
		warn(`[TroopService] SpawnTemporary: bad unit {unitId}`)
		return
	end
	tempCounter += 1
	local _, facing = heroGround(owner)
	local s = self:_newSquad(`T_{tempCounter}`, unitId, {
		Owner = owner,
		Size = count,
		Home = position,
		Facing = facing,
		Command = if owner then "Follow" else "Hold",
		Temporary = true,
	})
	local expires = os.clock() + duration
	for i = 1, count do
		local a = (i / count) * math.pi * 2
		self:_addUnit(s, i, position + Vector3.new(math.cos(a) * 4, 0, math.sin(a) * 4), expires)
	end
end

-- Commands ---------------------------------------------------------------

local function snapToGround(pos: Vector3): Vector3
	local exclude: { Instance } = { folder }
	for _, name in { "Enemies", "Structures" } do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(exclude, f)
		end
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(exclude, p.Character)
		end
	end
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	rp.FilterDescendantsInstances = exclude
	local hit = workspace:Raycast(pos + Vector3.new(0, 20, 0), Vector3.new(0, -60, 0), rp)
	return if hit then hit.Position else pos
end

function TroopService:_command(player: Player, squadId: string, cmd: Command, pos: Vector3?)
	local phase = services.MatchService:GetPhase()
	if phase ~= "Day" and phase ~= "Night" then
		return
	end
	local targets: { Squad } = {}
	for _, id in squadOrder do
		local s = squads[id]
		if s and s.Owner == player and (squadId == "All" or squadId == id) then
			table.insert(targets, s)
		end
	end
	if #targets == 0 then
		if squadId ~= "All" then
			RemoteGuard.reject(player, "TroopCommand", `not owner of squad {squadId}`)
		end
		notify:FireClient(player, "You have no squads. Build a Barracks first.")
		return
	end

	if cmd == "Rally" then
		local heroPos = heroGround(player)
		if not pos then
			return RemoteGuard.reject(player, "TroopCommand", "Rally without position")
		elseif not heroPos then
			return notify:FireClient(player, "Can't rally while dead.")
		elseif flat(pos - heroPos).Magnitude > RALLY_RANGE then
			return notify:FireClient(player, "Rally point too far away.")
		end
		local ground = snapToGround(pos)
		local dir = flat(ground - heroPos)
		local facing = if dir.Magnitude > 0.5 then dir.Unit else targets[1].Facing
		local right = Vector3.new(-facing.Z, 0, facing.X)
		-- Several squads: line them up side by side across the rally direction.
		local widths, total = {}, 0
		for i, s in targets do
			widths[i] = math.ceil(math.sqrt(s.Size)) * SPACING + SPACING
			total += widths[i]
		end
		local cursor = -total / 2
		for i, s in targets do
			s.Command = "Rally"
			s.Facing = facing
			s.Anchor = ground + right * (cursor + widths[i] / 2)
			cursor += widths[i]
			markDirty(s)
		end
	elseif cmd == "Hold" then
		for _, s in targets do
			local sum, n = Vector3.zero, 0
			for _, u in s.Units do
				if u.Alive then
					sum += groundOf(u.Part)
					n += 1
				end
			end
			if s.Command == "Follow" then
				local _, facing = heroGround(player)
				s.Facing = facing or s.Facing
			end
			s.Anchor = if n > 0 then sum / n else s.Anchor
			s.Command = "Hold"
			markDirty(s)
		end
	else
		for _, s in targets do
			s.Command = "Follow"
			markDirty(s)
		end
	end
end

-- Simulation -------------------------------------------------------------

function TroopService:_onDawn()
	for _, s in squads do
		if s.Temporary then
			continue
		end
		for _, u in s.Units do
			if u.Alive then
				services.CombatService:Restore(u.Part)
			elseif s.Barracks then
				self:_respawn(u)
			end
		end
		markDirty(s)
	end
end

function TroopService:_step(dt: number)
	local phase = services.MatchService:GetPhase()
	if lastPhase == "Night" and phase == "Day" then
		self:_onDawn()
	end
	lastPhase = phase
	if stress then
		self:_sampleStress(dt)
	end
	if phase ~= "Day" and phase ~= "Night" then
		return
	end

	local combat = services.CombatService
	local now = os.clock()
	local parts: { BasePart } = {}
	local cframes: { CFrame } = {}
	local expired: { Unit } = {}

	for _, s in squads do
		if s.Command == "Follow" then
			local g, facing = heroGround(s.Owner)
			if g and facing then
				s.Anchor, s.Facing = g, facing
			end
		end
		local leash = LEASH[s.Command]
		local reach = leash + (s.Def.Range or 0)
		local anchor = s.Anchor
		local function inLeash(e: any): boolean
			return flat(combat.positionOf(e.Instance) - anchor).Magnitude - e.Radius <= reach
		end

		for _, u in s.Units do
			if u.Expires and now >= u.Expires then
				table.insert(expired, u)
				continue
			end
			if not u.Alive then
				if u.RespawnAt and now >= u.RespawnAt then
					if s.Barracks and combat:IsAlive(s.Barracks) then
						self:_respawn(u)
					else
						u.RespawnAt = now + 1 -- barracks in ruins: wait for repair at dawn
					end
				end
				continue
			end

			local part = u.Part
			local pos = part.Position
			local ground = pos - Vector3.new(0, UNIT_SIZE.Y / 2, 0)
			if
				u.Target
				and (
					not combat:IsAlive(u.Target)
					or not inLeash(combat:Get(u.Target) or { Instance = u.Target, Radius = 0 })
				)
			then
				u.Target = nil
			end
			if not u.Target and now >= u.NextRetarget then
				u.NextRetarget = now + RETARGET_INTERVAL
				local e = combat:Nearest("Enemy", pos, reach * 2, inLeash)
				u.Target = e and e.Instance
				u.TargetRadius = if e then e.Radius else 0
			end

			local goal: Vector3
			local target = u.Target
			if target then
				local tpos = combat.positionOf(target)
				local d = flat(tpos - pos)
				if d.Magnitude - u.TargetRadius <= s.Def.Range then
					if now >= u.NextAttack then
						u.NextAttack = now + 1 / s.Def.AttackRate
						combat:Damage(target, s.Def.Damage, part)
					end
					if d.Magnitude > 0.01 then
						table.insert(parts, part)
						table.insert(cframes, CFrame.lookAt(pos, pos + d))
					end
					continue
				end
				goal = Vector3.new(tpos.X, ground.Y, tpos.Z)
			else
				goal = slotPosition(s, u.Slot)
			end

			local delta = goal - ground
			local dist = flat(delta).Magnitude
			if dist > SLOT_REACHED then
				local t = math.min(1, (s.Def.Speed * combat:GetSpeedMult(part) * dt) / dist)
				local newGround = ground + delta * t
				if target and flat(newGround - anchor).Magnitude > leash then
					continue -- at the end of the leash: hold here, retarget picks closer enemies
				end
				local newPos = newGround + Vector3.new(0, UNIT_SIZE.Y / 2, 0)
				table.insert(parts, part)
				table.insert(cframes, CFrame.lookAt(newPos, newPos + flat(delta)))
			end
		end
	end
	if #parts > 0 then
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
	for _, u in expired do
		self:_destroyUnit(u)
	end
end

function TroopService:_flushState()
	for owner in dirtyOwners do
		if owner.Parent then
			local list = {}
			for _, id in squadOrder do
				local s = squads[id]
				if s and s.Owner == owner then
					local alive = 0
					for _, u in s.Units do
						if u.Alive then
							alive += 1
						end
					end
					table.insert(list, {
						Id = s.Id,
						Label = s.Label,
						Command = s.Command,
						Alive = alive,
						Size = s.Size,
						Anchor = if s.Command ~= "Follow" then s.Anchor else nil,
					})
				end
			end
			squadState:FireClient(owner, list)
		end
	end
	table.clear(dirtyOwners)
end

-- Debug stress test (Studio only): 12 squads x 5 troops + 60 enemies, logs server FPS. `/troopstress` in chat.
function TroopService:_debugStress(player: Player)
	if not RunService:IsStudio() then
		return RemoteGuard.reject(player, "DebugTroopStress", "not in Studio")
	end
	local keep = services.MatchService:GetKeep()
	if not keep then
		return
	end
	local center = groundOf(keep)
	for i = 1, 12 do
		local a = (i / 12) * math.pi * 2
		local home = center + Vector3.new(math.cos(a) * 30, 0, math.sin(a) * 30)
		tempCounter += 1
		local s = self:_newSquad(`S_{tempCounter}`, "Footman", {
			Label = `Stress {i}`,
			Owner = player,
			Size = 5,
			Home = home,
			Facing = flat(home - center).Unit,
		})
		for slot = 1, 5 do
			self:_addUnit(s, slot, slotPosition(s, slot))
		end
	end
	local lanes = {}
	for _, night in Waves[services.MatchService:GetLevelId()] or {} do
		for _, g in night do
			if not table.find(lanes, g.Lane) then
				table.insert(lanes, g.Lane)
			end
		end
	end
	stress = { Until = os.clock() + 60, Frames = 0, Time = 0, Worst = 0, NextLog = os.clock() + 5 }
	task.spawn(function()
		for i = 1, 60 do
			services.WaveService:SpawnDebug("Grunt", lanes[(i % math.max(1, #lanes)) + 1])
			task.wait(0.1)
		end
	end)
	print("[TroopStress] 60 troops + 60 enemies spawning; logging server FPS for 60s")
end

function TroopService:_sampleStress(dt: number)
	local st = stress :: any
	st.Frames += 1
	st.Time += dt
	st.Worst = math.max(st.Worst, dt)
	local now = os.clock()
	if now >= st.NextLog then
		print(
			`[TroopStress] avg {math.floor(st.Frames / st.Time)} FPS, worst frame {math.floor(1 / st.Worst)} FPS, troops+enemies alive: {#folder:GetChildren()}+{services.WaveService:GetRemaining()}`
		)
		st.Frames, st.Time, st.Worst, st.NextLog = 0, 0, 0, now + 5
	end
	if now >= st.Until then
		stress = nil
	end
end

return TroopService
