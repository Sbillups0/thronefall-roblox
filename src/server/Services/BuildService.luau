--!strict
-- BuildService: Validates build/upgrade intents on tagged BuildSpots, charges shared gold, places greybox structures,
-- runs tower auto-targeting (damage via CombatService), pays Farm income and repairs structures at dawn.
-- BuildSpot = BasePart (or Model w/ PrimaryPart) tagged "BuildSpot", Attributes: SpotId (string), Categories ("Tower,Wall").
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Shared = game:GetService("ReplicatedStorage").Shared
local Abilities = require(Shared.Config.Abilities) :: { [string]: any }
local Towers = require(Shared.Config.Towers)
local Net = require(Shared.Net)
local RemoteGuard = require(script.Parent.Parent.Util.RemoteGuard)
local T = RemoteGuard.T

local PROXIMITY = 15
local PROXIMITY_TOLERANCE = 3 -- latency slack over the client-side limit
local TOWER_TICK = 0.1
local DEFAULT_MAX_HEALTH = 200

local SHAPES: { [string]: { Size: Vector3, Color: Color3 } } = {
	Tower = { Size = Vector3.new(4, 10, 4), Color = Color3.fromRGB(120, 100, 80) },
	Barracks = { Size = Vector3.new(8, 6, 8), Color = Color3.fromRGB(90, 90, 140) },
	Wall = { Size = Vector3.new(10, 6, 2), Color = Color3.fromRGB(130, 130, 130) },
	Economy = { Size = Vector3.new(8, 2, 8), Color = Color3.fromRGB(110, 160, 70) },
}

type Spot = {
	Id: string,
	Inst: Instance,
	Part: BasePart,
	Categories: { [string]: boolean },
	StructureId: string?,
	Level: number,
	Model: Model?,
	Ruined: boolean,
	NextAttack: number,
}

local BuildService = {}

local services: { [string]: any }
local spots: { [string]: Spot } = {}
local effects: { [string]: any } = {}
local notify: RemoteEvent
local heroFx: RemoteEvent
local folder: Folder

function BuildService:Init(registry: { [string]: any })
	services = registry
	for _, mod in script.Parent.Parent.Effects:GetChildren() do
		if mod:IsA("ModuleScript") then
			effects[mod.Name] = require(mod) :: any
		end
	end
end

function BuildService:Start()
	notify = Net.event("Notify")
	heroFx = Net.event("HeroFx")
	folder = Instance.new("Folder")
	folder.Name = "Structures"
	folder.Parent = workspace

	for _, inst in CollectionService:GetTagged("BuildSpot") do
		self:_addSpot(inst)
	end
	CollectionService:GetInstanceAddedSignal("BuildSpot"):Connect(function(inst)
		self:_addSpot(inst)
	end)

	RemoteGuard.on(
		"RequestBuild",
		{ args = { T.string(32), T.keyOf(Towers, 32) }, rate = 3, burst = 5 },
		function(p, spotId, id)
			self:_build(p, spotId, id)
		end
	)
	RemoteGuard.on("RequestUpgrade", { args = { T.string(32) }, rate = 3, burst = 5 }, function(p, spotId)
		self:_upgrade(p, spotId)
	end)

	while true do
		task.wait(TOWER_TICK)
		self:_towerTick()
	end
end

function BuildService:_addSpot(inst: Instance)
	local part = if inst:IsA("BasePart") then inst elseif inst:IsA("Model") then inst.PrimaryPart else nil
	local id = inst:GetAttribute("SpotId")
	local cats = inst:GetAttribute("Categories")
	if not part or type(id) ~= "string" or type(cats) ~= "string" then
		warn(
			`[BuildService] BuildSpot {inst:GetFullName()} needs a BasePart/PrimaryPart and SpotId + Categories attributes`
		)
		return
	end
	if spots[id] then
		warn(`[BuildService] Duplicate SpotId '{id}' on {inst:GetFullName()}`)
		return
	end
	local set = {}
	for _, c in string.split(cats, ",") do
		local trimmed = string.match(c, "^%s*(.-)%s*$")
		if trimmed and trimmed ~= "" then
			set[trimmed] = true
		end
	end
	spots[id] = {
		Id = id,
		Inst = inst,
		Part = part,
		Categories = set,
		StructureId = nil,
		Level = 0,
		Model = nil,
		Ruined = false,
		NextAttack = 0,
	}
	inst:SetAttribute("StructureId", "")
	inst:SetAttribute("Level", 0)
end

-- Validation -------------------------------------------------------------

local function deny(player: Player, msg: string, suspicious: boolean?, remote: string?): ()
	if suspicious then
		RemoteGuard.reject(player, remote or "Build", msg)
	end
	notify:FireClient(player, msg)
end

function BuildService:_checkCommon(player: Player, remote: string, spotId: string): Spot?
	if services.MatchService:GetPhase() ~= "Day" then
		deny(player, "You can only build during the day.", true, remote)
		return nil
	end
	local spot = spots[spotId]
	if not spot then
		deny(player, "Unknown build spot.", true, remote)
		return nil
	end
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local d = root and (root.Position - spot.Part.Position)
	if not d or Vector3.new(d.X, 0, d.Z).Magnitude > PROXIMITY + PROXIMITY_TOLERANCE then
		deny(player, "Too far from the build spot.", true, remote)
		return nil
	end
	return spot
end

function BuildService:_build(player: Player, spotId: string, structureId: string)
	local spot = self:_checkCommon(player, "RequestBuild", spotId)
	if not spot then
		return
	end
	local def = Towers[structureId]
	if spot.StructureId then
		return deny(player, "Spot already has a structure.", true, "RequestBuild")
	elseif def.BaseOf then
		return deny(player, "Variant not unlocked.", true, "RequestBuild") -- variants arrive with M4 inventory
	elseif not spot.Categories[def.Category] then
		return deny(player, `{structureId} can't be built here.`, true, "RequestBuild")
	elseif not services.EconomyService:TrySpend(def.Levels[1].Cost) then
		return deny(player, "Not enough gold.")
	end
	self:_place(spot, structureId, 1, player)
end

function BuildService:_upgrade(player: Player, spotId: string)
	local spot = self:_checkCommon(player, "RequestUpgrade", spotId)
	if not spot then
		return
	end
	local id = spot.StructureId
	if not id then
		return deny(player, "Nothing to upgrade.", true, "RequestUpgrade")
	end
	local levels = Towers[id].Levels
	if spot.Level >= #levels then
		return deny(player, "Already max level.", true, "RequestUpgrade")
	elseif spot.Ruined then
		return deny(player, "Structure is destroyed.", true, "RequestUpgrade")
	elseif not services.EconomyService:TrySpend(levels[spot.Level + 1].Cost) then
		return deny(player, "Not enough gold.")
	end
	self:_place(spot, id, spot.Level + 1)
end

-- Structures -------------------------------------------------------------

-- `builder` (first build only) becomes the owner of a Barracks squad.
function BuildService:_place(spot: Spot, structureId: string, level: number, builder: Player?)
	local def = Towers[structureId]
	local stats = def.Levels[level]
	local shape = SHAPES[def.Category] or SHAPES.Tower
	local combat = services.CombatService

	if spot.Model then
		combat:Unregister(spot.Model)
		spot.Model:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = `{structureId}_{spot.Id}`
	local body = Instance.new("Part")
	body.Name = "Body"
	body.Anchored = true
	body.Size = shape.Size + Vector3.new(0, (level - 1) * 2, 0)
	body.Color = shape.Color
	body.CFrame = spot.Part.CFrame * CFrame.new(0, spot.Part.Size.Y / 2 + body.Size.Y / 2, 0)
	body.Parent = model
	model.PrimaryPart = body
	model:SetAttribute("StructureId", structureId)
	model:SetAttribute("Level", level)
	model:SetAttribute("SpotId", spot.Id)
	model.Parent = folder

	spot.StructureId = structureId
	spot.Level = level
	spot.Model = model
	spot.Ruined = false
	spot.Inst:SetAttribute("StructureId", structureId)
	spot.Inst:SetAttribute("Level", level)

	combat:Register(model, {
		Team = "Defender",
		Kind = "Structure",
		Category = def.Category,
		MaxHealth = stats.MaxHealth or DEFAULT_MAX_HEALTH,
		OnDeath = function()
			self:_ruin(spot)
		end,
	})
	if stats.Troop then
		services.TroopService:SetBarracks(spot.Id, model, stats, builder)
	end
end

-- Destroyed structures stay as ruins (inactive, untargetable) until dawn repairs them.
function BuildService:_ruin(spot: Spot)
	spot.Ruined = true
	local body = spot.Model and spot.Model.PrimaryPart
	if body then
		body.Transparency = 0.7
		body.CanCollide = false
	end
end

function BuildService:OnDawn()
	local income = 0
	for _, spot in spots do
		local id = spot.StructureId
		if id and spot.Model then
			local stats = Towers[id].Levels[spot.Level]
			if not spot.Ruined and stats.GoldPerDay then
				income += stats.GoldPerDay
			end
			spot.Ruined = false
			local body = spot.Model.PrimaryPart
			if body then
				body.Transparency = 0
				body.CanCollide = true
			end
			services.CombatService:Restore(spot.Model)
		end
	end
	services.EconomyService:AddIncome(income)
end

local function tracer(from: Vector3, to: Vector3)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.Material = Enum.Material.Neon
	p.Color = Color3.fromRGB(255, 230, 150)
	p.Size = Vector3.new(0.2, 0.2, (to - from).Magnitude)
	p.CFrame = CFrame.lookAt((from + to) / 2, to)
	p.Parent = folder
	Debris:AddItem(p, 0.08)
end

-- Variant towers: run the level's OnHit ability (Config.Abilities) on the enemy just hit.
function BuildService:_onHit(spot: Spot, origin: Vector3, target: Instance, abilityId: string)
	local def = Abilities[abilityId]
	local effect = def and effects[def.Effect]
	if not effect then
		warn(`[BuildService] {spot.StructureId} OnHit: unknown ability {abilityId}`)
		return
	end
	effect.apply({
		Combat = services.CombatService,
		Source = spot.Model,
		Origin = origin,
		Position = services.CombatService.positionOf(target),
		Target = target,
		DamageMult = 1,
		Key = abilityId,
		Fx = function(data)
			heroFx:FireAllClients(def.VFX or abilityId, data)
		end,
	}, def.Params)
end

function BuildService:_towerTick()
	if services.MatchService:GetPhase() ~= "Night" then
		return
	end
	local combat = services.CombatService
	local now = os.clock()
	for _, spot in spots do
		local id = spot.StructureId
		local body = spot.Model and spot.Model.PrimaryPart
		if id and body and not spot.Ruined and now >= spot.NextAttack then
			local stats = Towers[id].Levels[spot.Level]
			if stats.Damage and stats.Range and stats.AttackRate then
				local origin = body.Position + Vector3.new(0, body.Size.Y / 2, 0)
				local target = combat:Nearest("Enemy", origin, stats.Range)
				if target then
					spot.NextAttack = now + 1 / stats.AttackRate
					tracer(origin, combat.positionOf(target.Instance))
					local killed = combat:Damage(target.Instance, stats.Damage, spot.Model)
					if stats.OnHit and not killed then
						self:_onHit(spot, origin, target.Instance, stats.OnHit.Ability)
					end
				end
			end
		end
	end
end

return BuildService
