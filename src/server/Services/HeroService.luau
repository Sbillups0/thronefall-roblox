--!strict
-- HeroService: One hero per player. Derives stats from the equipped weapon + equipment (x rarity StatMult),
-- validates attack/ability intents (alive, cooldown, range, arc), runs abilities through Effects/* and passives
-- through Passives, and respawns dead heroes at the Keep (timer at night, immediately at dawn).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Shared = game:GetService("ReplicatedStorage").Shared
local Config = Shared.Config
local Weapons = require(Config.Weapons)
local Equipment = require(Config.Equipment)
local Abilities = require(Config.Abilities)
local Rarities = require(Config.Rarities)
local HeroConfig = require(Config.Hero)
local Items = require(Shared.Items)
local Net = require(Shared.Net)
local Server = script.Parent.Parent
local RemoteGuard = require(Server.Util.RemoteGuard)
local EffectContext = require(Server.Util.EffectContext)
local Passives = require(Server.Passives)

local T = RemoteGuard.T

type Stats = {
	Type: string, -- "Melee" | "Ranged"
	Damage: number,
	Range: number,
	AttackRate: number,
	MaxHealth: number,
	Armor: number,
	DamageMult: number,
}
type PassiveInst = { Id: string, Def: Passives.Passive, Params: any }
export type Hero = {
	Player: Player,
	Character: Model?,
	Root: BasePart?,
	Humanoid: Humanoid?,
	Loadout: { [string]: string }, -- slot ("Weapon" | equipment Slot) -> item id
	Stats: Stats,
	Passives: { PassiveInst },
	Bonus: { [string]: number }, -- additive outgoing damage multipliers from passives
	NextAttack: number,
	Cooldowns: { [string]: number }, -- ability id -> os.clock() ready time
	HitCount: number,
	RespawnToken: number,
}

local HeroService = {}

local services: { [string]: any }
local heroes: { [Player]: Hero } = {}
local byCharacter: { [Instance]: Hero } = {}
local heroState: RemoteEvent
local heroFx: RemoteEvent
local notify: RemoteEvent
local effects: { [string]: { apply: (EffectContext.Ctx, any) -> () } } = {}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function statMult(rarity: string): number
	local tier = Rarities.Tiers[rarity]
	return if tier then tier.StatMult else 1
end

local function starsOf(player: Player, id: string): number
	return services.InventoryService:GetStars(player, id)
end

local function computeStats(player: Player, loadout: { [string]: string }): Stats
	local w = Weapons[loadout.Weapon]
	local wm = statMult(w.Rarity) * Items.starStatMult(starsOf(player, loadout.Weapon))
	local s: Stats = {
		Type = w.Type,
		Damage = w.Damage * wm,
		Range = w.Range,
		AttackRate = w.AttackRate,
		MaxHealth = HeroConfig.Base.MaxHealth,
		Armor = 0,
		DamageMult = 1,
	}
	for slot, id in loadout do
		local e = slot ~= "Weapon" and Equipment[id]
		if e then
			local m = statMult(e.Rarity) * Items.starStatMult(starsOf(player, id))
			s.MaxHealth += (e.Stats.MaxHealth or 0) * m
			s.Armor += (e.Stats.Armor or 0) * m
			s.DamageMult += (e.Stats.Damage or 0) * m
		end
	end
	return s
end

local function collectPassives(player: Player, loadout: { [string]: string }): { PassiveInst }
	local out = {}
	for slot, id in loadout do
		local def = if slot == "Weapon" then Weapons[id] else Equipment[id]
		local p = def and def.Passive
		if p then
			local impl = Passives[p.Id]
			if impl then
				table.insert(
					out,
					{ Id = p.Id, Def = impl, Params = Items.passiveParams(p, starsOf(player, id)) }
				)
			else
				warn(`[HeroService] Unknown passive {p.Id} on {id}`)
			end
		end
	end
	return out
end

local function damageMult(h: Hero): number
	local m = h.Stats.DamageMult
	for _, b in h.Bonus do
		m += b
	end
	return m
end

local function isAlive(h: Hero): boolean
	return h.Humanoid ~= nil and h.Root ~= nil and h.Humanoid.Health > 0
end

-- Fire `hook` on every passive that has it. Deferred unless `now` (OnHit/EveryNthHit run inline).
local function firePassives(h: Hero, hook: string, ctxExtra: { [string]: any }?, now: boolean?)
	for _, p in h.Passives do
		local fn = (p.Def :: any)[hook]
		if fn then
			local ctx: Passives.Ctx = {
				Hero = h,
				HeroService = HeroService,
				Combat = services.CombatService,
				Target = ctxExtra and ctxExtra.Target,
				Source = ctxExtra and ctxExtra.Source,
				Amount = ctxExtra and ctxExtra.Amount,
			}
			if hook == "EveryNthHit" then
				local n = p.Params.N or 1
				if h.HitCount % n ~= 0 then
					continue
				end
			end
			if now then
				fn(ctx, p.Params)
			else
				task.defer(fn, ctx, p.Params)
			end
		end
	end
end

function HeroService:Init(registry: { [string]: any })
	services = registry
	for _, mod in Server.Effects:GetChildren() do
		if mod:IsA("ModuleScript") then
			effects[mod.Name] = require(mod) :: any
		end
	end
end

function HeroService:Start()
	heroState = Net.event("HeroState")
	heroFx = Net.event("HeroFx")
	notify = Net.event("Notify")
	Players.CharacterAutoLoads = false

	RemoteGuard.on("HeroAttack", { args = { T.vector3(2) }, rate = 6, burst = 6 }, function(player, aim)
		self:_attack(player, aim)
	end)
	RemoteGuard.on(
		"HeroAbility",
		{ args = { T.integer(1, 4), T.vector3(1e5) }, rate = 4, burst = 4 },
		function(player, slot, aimPos)
			self:_ability(player, slot, aimPos)
		end
	)

	services.CombatService:OnKilled(function(_target, source)
		local h = source and byCharacter[source]
		if h then
			firePassives(h, "OnKill", { Target = _target })
		end
	end)

	Players.PlayerAdded:Connect(function(p)
		self:_add(p)
	end)
	Players.PlayerRemoving:Connect(function(p)
		local h = heroes[p]
		if h and h.Character then
			byCharacter[h.Character] = nil
			services.CombatService:SetDamageModifier(h.Character, nil)
		end
		heroes[p] = nil
	end)
	for _, p in Players:GetPlayers() do
		self:_add(p)
	end
end

-- Lifecycle --------------------------------------------------------------

function HeroService:_add(player: Player)
	if heroes[player] then
		return
	end
	local loadout = table.clone(HeroConfig.DefaultLoadout) :: { [string]: string }
	local h: Hero = {
		Player = player,
		Loadout = loadout,
		Stats = computeStats(player, loadout),
		Passives = collectPassives(player, loadout),
		Bonus = {},
		NextAttack = 0,
		Cooldowns = {},
		HitCount = 0,
		RespawnToken = 0,
	}
	heroes[player] = h
	player.CharacterAdded:Connect(function(char)
		self:_onCharacter(h, char)
	end)
	self:_spawn(h)
end

function HeroService:_spawn(h: Hero)
	h.RespawnToken += 1
	h.Player:SetAttribute("RespawnAt", nil)
	task.spawn(function()
		local ok, err = pcall(h.Player.LoadCharacter, h.Player)
		if not ok then
			warn(`[HeroService] LoadCharacter failed for {h.Player.Name}: {err}`)
		end
	end)
end

function HeroService:_spawnCFrame(): CFrame?
	local keep = services.MatchService:GetKeep()
	if not keep then
		return nil
	end
	local entry = services.CombatService:Get(keep)
	local radius = (if entry then entry.Radius else 6) + 5
	local a = math.random() * math.pi * 2
	local pos = services.CombatService.positionOf(keep)
		+ Vector3.new(math.cos(a) * radius, 0, math.sin(a) * radius)
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	rp.FilterDescendantsInstances = { keep }
	local hit = workspace:Raycast(pos + Vector3.new(0, 50, 0), Vector3.new(0, -200, 0), rp)
	local ground = if hit then hit.Position else pos
	return CFrame.new(ground + Vector3.new(0, 4, 0))
end

function HeroService:_onCharacter(h: Hero, char: Model)
	if h.Character then
		byCharacter[h.Character] = nil
		services.CombatService:SetDamageModifier(h.Character, nil)
	end
	local hum = char:WaitForChild("Humanoid", 10) :: Humanoid?
	local root = char:WaitForChild("HumanoidRootPart", 10) :: BasePart?
	if not hum or not root or char.Parent == nil then
		return
	end
	h.Character, h.Humanoid, h.Root = char, hum, root
	byCharacter[char] = h
	hum.WalkSpeed = HeroConfig.Base.WalkSpeed
	self:_applyHealth(h, 1)
	local cf = self:_spawnCFrame()
	if cf then
		char:PivotTo(cf)
	end
	services.CombatService:SetDamageModifier(char, function(amount, source)
		firePassives(h, "OnDamaged", { Amount = amount, Source = source })
		local armor = h.Stats.Armor
		return amount * (1 - armor / (armor + HeroConfig.ArmorK))
	end)
	hum.Died:Connect(function()
		self:_onDied(h, char)
	end)
	self:_sendState(h)
end

function HeroService:_applyHealth(h: Hero, ratio: number)
	local hum = h.Humanoid
	if hum then
		hum.MaxHealth = h.Stats.MaxHealth
		hum.Health = h.Stats.MaxHealth * ratio
	end
end

function HeroService:_onDied(h: Hero, char: Model)
	if h.Character ~= char then
		return
	end
	byCharacter[char] = nil
	services.CombatService:SetDamageModifier(char, nil)
	h.Humanoid, h.Root = nil, nil
	local delay = if services.MatchService:GetPhase() == "Night"
		then HeroConfig.RespawnNight
		else HeroConfig.RespawnDay
	h.RespawnToken += 1
	local token = h.RespawnToken
	h.Player:SetAttribute("RespawnAt", workspace:GetServerTimeNow() + delay)
	task.delay(delay, function()
		if token == h.RespawnToken and heroes[h.Player] == h then
			self:_spawn(h)
		end
	end)
end

-- Called by MatchService.
function HeroService:OnNight()
	for _, h in heroes do
		firePassives(h, "OnNight")
	end
end

function HeroService:OnDawn()
	for _, h in heroes do
		firePassives(h, "OnDawn")
		if not isAlive(h) and h.Player:GetAttribute("RespawnAt") ~= nil then
			self:_spawn(h)
		end
	end
end

-- Combat -----------------------------------------------------------------

function HeroService:_attack(player: Player, aim: Vector3)
	local h = heroes[player]
	if not h or not isAlive(h) then
		return
	end
	local root = h.Root :: BasePart
	local stats = h.Stats
	local now = os.clock()
	if now < h.NextAttack - HeroConfig.AttackGrace then
		RemoteGuard.reject(player, "HeroAttack", "cooldown")
		return
	end
	local dir = flat(aim)
	if dir.Magnitude < 0.1 then
		RemoteGuard.reject(player, "HeroAttack", "bad aim")
		return
	end
	dir = dir.Unit
	h.NextAttack = now + 1 / stats.AttackRate

	local combat = services.CombatService
	local origin = root.Position
	local reach = stats.Range + HeroConfig.RangeSlack
	local hits: { Instance } = {}
	if stats.Type == "Ranged" then
		local best: Instance?, bestT = nil, math.huge
		for _, e in combat:QueryRadius("Enemy", origin, reach) do
			local rel = flat(combat.positionOf(e.Instance) - origin)
			local t = rel:Dot(dir)
			if
				t > 0
				and t < bestT
				and (rel - dir * t).Magnitude <= e.Radius + HeroConfig.ProjectileRadius
			then
				best, bestT = e.Instance, t
			end
		end
		local endT = if best then bestT else stats.Range
		heroFx:FireAllClients("Shot", { From = origin, To = origin + dir * endT })
		if best then
			table.insert(hits, best)
		end
	else
		local minDot = math.cos(math.rad(HeroConfig.MeleeArc / 2))
		for _, e in combat:QueryRadius("Enemy", origin, reach) do
			local rel = flat(combat.positionOf(e.Instance) - origin)
			if rel.Magnitude <= e.Radius + 1 or rel.Unit:Dot(dir) >= minDot then
				table.insert(hits, e.Instance)
			end
		end
		heroFx:FireAllClients(
			"Swing",
			{ Origin = origin, Dir = dir, Range = stats.Range, Arc = HeroConfig.MeleeArc }
		)
	end
	if #hits == 0 then
		return
	end
	local dmg = stats.Damage * damageMult(h)
	for _, target in hits do
		combat:Damage(target, dmg, h.Character)
		firePassives(h, "OnHit", { Target = target, Amount = dmg }, true)
	end
	h.HitCount += 1
	firePassives(h, "EveryNthHit", { Target = hits[1] }, true)
end

function HeroService:_ability(player: Player, slot: number, aimPos: Vector3)
	local h = heroes[player]
	if not h or not isAlive(h) then
		return
	end
	local id = Weapons[h.Loadout.Weapon].Abilities[slot]
	if not id then
		RemoteGuard.reject(player, "HeroAbility", `no ability in slot {slot}`)
		return
	end
	if os.clock() < (h.Cooldowns[id] or 0) then
		RemoteGuard.reject(player, "HeroAbility", "cooldown")
		return
	end
	if self:CastAbility(h, id, { AimPos = aimPos }) then
		h.Cooldowns[id] = os.clock() + (Abilities[id].Cooldown or 0)
		self:_sendState(h)
	else
		notify:FireClient(player, "No target in range")
	end
end

-- Resolve targeting per Abilities[id].Target and run its effect. Ignores cooldowns (the caller owns them, so
-- passives can cast for free). Returns false if the ability needs a target and none was found.
function HeroService:CastAbility(h: Hero, id: string, opts: { AimPos: Vector3?, Target: Instance? }): boolean
	local def = Abilities[id]
	local effect = def and effects[def.Effect]
	if not def or not effect or not isAlive(h) then
		if def and not effect then
			warn(`[HeroService] Ability {id}: unknown effect {def.Effect}`)
		end
		return false
	end
	local combat = services.CombatService
	local origin = (h.Root :: BasePart).Position
	local range = def.Range or 0
	local aim = opts.AimPos or origin
	local offset = flat(aim - origin)
	if offset.Magnitude > range then
		aim = origin + (if offset.Magnitude > 0 then offset.Unit * range else Vector3.zero)
	end
	local position, target = origin, nil :: Instance?
	if def.Target == "Point" then
		position = Vector3.new(aim.X, origin.Y, aim.Z)
	elseif def.Target == "Enemy" then
		target = opts.Target
		if target and not combat:IsAlive(target) then
			aim, target = combat.positionOf(target), nil
		end
		if not target then
			local e = combat:Nearest("Enemy", aim, HeroConfig.AbilityTargetRadius)
				or combat:Nearest("Enemy", origin, range + HeroConfig.RangeSlack)
			target = e and e.Instance
		end
		if not target then
			return false
		end
		position = combat.positionOf(target)
	end
	local ctx: EffectContext.Ctx = {
		Combat = combat,
		Source = h.Character :: Model,
		Origin = origin,
		Position = position,
		Target = target,
		DamageMult = damageMult(h),
		Key = id,
		Fx = function(data)
			heroFx:FireAllClients(def.VFX or id, data)
		end,
	}
	local ok, err = pcall(effect.apply, ctx, def.Params)
	if not ok then
		warn(`[HeroService] Ability {id} failed: {err}`)
	end
	return ok
end

-- Loadout ----------------------------------------------------------------

function HeroService:Equip(player: Player, itemId: string): boolean
	local h = heroes[player]
	if not h then
		return false
	end
	local slot = if Weapons[itemId] then "Weapon" else (Equipment[itemId] and Equipment[itemId].Slot)
	if not slot then
		return false
	end
	h.Loadout[slot] = itemId
	self:Refresh(player)
	return true
end

function HeroService:GetLoadout(player: Player): { [string]: string }?
	local h = heroes[player]
	return h and h.Loadout
end

-- Recompute stats/passives (loadout or ascension changed), keeping the current health ratio.
function HeroService:Refresh(player: Player)
	local h = heroes[player]
	if not h then
		return
	end
	local ratio = if h.Humanoid and h.Humanoid.MaxHealth > 0
		then h.Humanoid.Health / h.Humanoid.MaxHealth
		else 1
	h.Stats = computeStats(player, h.Loadout)
	h.Passives = collectPassives(player, h.Loadout)
	h.Bonus = {}
	h.HitCount = 0
	if services.MatchService:GetPhase() == "Night" then
		firePassives(h, "OnNight", nil, true)
	end
	if isAlive(h) then
		self:_applyHealth(h, ratio)
	end
	self:_sendState(h)
end

-- Debug-only equip of any item (Studio, place owner, Hero.DebugUserIds); not saved to the profile.
function HeroService:DebugEquip(player: Player, itemId: string)
	local allowed = HeroConfig.DebugEquip
		and (
			RunService:IsStudio()
			or table.find(HeroConfig.DebugUserIds, player.UserId) ~= nil
			or (game.CreatorType == Enum.CreatorType.User and game.CreatorId == player.UserId)
		)
	if not allowed then
		RemoteGuard.reject(player, "EquipItem", "debug equip not allowed")
		return
	end
	if self:Equip(player, itemId) then
		local def = Weapons[itemId] or Equipment[itemId]
		notify:FireClient(player, `Equipped {def.Name}`)
	else
		notify:FireClient(player, `Unknown item {itemId}`)
	end
end

function HeroService:_sendState(h: Hero)
	local now, serverNow = os.clock(), workspace:GetServerTimeNow()
	local abilities = {}
	for _, id in Weapons[h.Loadout.Weapon].Abilities do
		local def = Abilities[id]
		table.insert(abilities, {
			Id = id,
			Cooldown = def and def.Cooldown or 0,
			ReadyAt = serverNow + math.max(0, (h.Cooldowns[id] or 0) - now),
		})
	end
	heroState:FireClient(h.Player, {
		Loadout = h.Loadout,
		Type = h.Stats.Type,
		Range = h.Stats.Range,
		AttackRate = h.Stats.AttackRate,
		Abilities = abilities,
	})
end

return HeroService
