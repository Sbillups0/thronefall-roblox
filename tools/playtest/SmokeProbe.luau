--!strict
-- Smoke-test service. smoke.py adds it to Services/ in a throwaway place; it never ships. Runs one scenario against the
-- live services, drives clients through SmokePuppet and returns the checks through StudioTestService:EndTest.
-- Scenarios: solo (build, command, fight and win Meadow), coop (2 players win Meadow), lose (Keep falls),
-- gacha (rolls, policy, inventory, variant tower).
local HttpService = game:GetService("HttpService")
local LogService = game:GetService("LogService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StudioTestService = game:GetService("StudioTestService") :: any
local Config = ReplicatedStorage.Shared.Config
local Levels = require(Config.Levels) :: any
local Scaling = require(Config.Scaling) :: any
local Towers = require(Config.Towers) :: any
local Waves = require(Config.Waves) :: any

local MATCH_LIMIT = 150 -- seconds before a stuck scenario is reported
local NIGHT_LIMIT = 60

local SmokeProbe = {}

local S: { [string]: any }
local order: RemoteFunction
local results: { { any } } = {}
local damage: { { [string]: any } } = {} -- every CombatService:Damage call
local kills = 0
local bounty = 0

local function check(name: string, ok: any, detail: any?)
	local passed = ok ~= nil and ok ~= false
	table.insert(results, { name, passed, if passed then nil else tostring(detail) })
	return passed
end

local function waitFor(limit: number, fn: () -> any): any
	local deadline = os.clock() + limit
	while true do
		local v = fn()
		if v or os.clock() > deadline then
			return v
		end
		task.wait(0.05)
	end
end

local function ask(p: Player, name: string, ...: any): any
	return order:InvokeClient(p, name, ...)
end

local function fire(p: Player, remote: string, ...: any)
	ask(p, "fire", remote, ...)
	task.wait(0.35) -- stay under the RemoteGuard rate limits
end

local function phase(): string
	return S.MatchService:GetPhase()
end

local function gold(): number
	return S.EconomyService:GetGold()
end

local function spot(id: string): BasePart
	for _, inst in game:GetService("CollectionService"):GetTagged("BuildSpot") do
		if inst:GetAttribute("SpotId") == id then
			return inst :: BasePart
		end
	end
	error(`no BuildSpot {id}`)
end

local function rootOf(p: Player): BasePart?
	return p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function goTo(p: Player, pos: Vector3)
	ask(p, "moveTo", pos + Vector3.new(0, 4, 0))
	waitFor(2, function()
		local r = rootOf(p)
		return r and ((r.Position - pos) * Vector3.new(1, 0, 1)).Magnitude < 3
	end)
end

local function build(p: Player, id: string, structure: string)
	goTo(p, spot(id).Position + Vector3.new(0, 0, 7))
	local before = gold()
	fire(p, "RequestBuild", id, structure)
	local cost = Towers[structure].Levels[1].Cost
	check(
		`build {structure}`,
		spot(id):GetAttribute("StructureId") == structure and before - gold() == cost,
		`spot={spot(id):GetAttribute("StructureId")} gold {before} -> {gold()}, cost {cost}`
	)
end

local function rejected(remote: string): boolean
	for _, m in LogService:GetLogHistory() do
		if string.find(m.message, `{remote} rejected`, 1, true) then
			return true
		end
	end
	return false
end

local function dealt(filter: (any) -> boolean): boolean
	for _, d in damage do
		if filter(d) then
			return true
		end
	end
	return false
end

local function troops(): { BasePart }
	return workspace.Troops:GetChildren() :: any
end

local function troopCenter(): Vector3
	local sum, list = Vector3.zero, troops()
	for _, t in list do
		sum += t.Position
	end
	return sum / math.max(1, #list)
end

local function near(a: Vector3, b: Vector3, d: number): boolean
	return ((a - b) * Vector3.new(1, 0, 1)).Magnitude <= d
end

local function clearNight(n: number)
	local t0 = os.clock()
	local done = waitFor(NIGHT_LIMIT, function()
		return phase() ~= "Night"
	end)
	check(`night {n} clears`, done, `{S.WaveService:GetRemaining()} enemies left after {NIGHT_LIMIT}s`)
	print(`[Smoke] night {n}: {math.floor(os.clock() - t0)}s after fight start`)
end

-- Boot + remote validation -----------------------------------------------------

local function boot(p: Player)
	check(
		"hero spawns",
		waitFor(10, function()
			local r = rootOf(p)
			local keep = S.CombatService.positionOf(S.MatchService:GetKeep())
			return r and near(r.Position, keep, 20)
		end),
		`at {rootOf(p) and (rootOf(p) :: BasePart).Position}`
	)
	local hum = waitFor(5, function()
		local h = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
		return h and h.MaxHealth == 120 and h
	end)
	check("hero gets its stats", hum, "MaxHealth is not 120, so HeroService did not register the character")
end

local function bootChecks(p: Player)
	local top
	waitFor(3, function()
		top = ask(p, "text", "Hud.Top")
		return top and string.find(top, "DAY 1", 1, true)
	end)
	check("HUD shows day and gold", top and string.find(top, "Gold 40", 1, true), top)
end

local function spoofChecks(p: Player)
	fire(p, "RequestBuild", 123, {})
	fire(p, "RequestUpgrade", "nope")
	fire(p, "HeroAttack", "north")
	fire(p, "HeroAbility", 0 / 0, Vector3.zero)
	fire(p, "TroopCommand", "All", "Dance")
	fire(p, "ReadyForNight", "extra")
	fire(p, "EquipItem", { "IronSword" })
	for _, r in
		{
			"RequestBuild",
			"RequestUpgrade",
			"HeroAttack",
			"HeroAbility",
			"TroopCommand",
			"ReadyForNight",
			"EquipItem",
		}
	do
		check(`spoofed {r} rejected and logged`, rejected(r), "no RemoteGuard log")
	end
	check("spoofs change nothing", phase() == "Day" and gold() == 40, `{phase()} gold={gold()}`)
	fire(p, "RequestBuild", "E_Tower1", "ArcherTower") -- hero is at the Keep, 75 studs away
	check("far build rejected", spot("E_Tower1"):GetAttribute("StructureId") == "", "built")
end

-- Day 1: build, upgrade, troops --------------------------------------------------

local function buildChecks(p: Player)
	build(p, "Farm1", "Farm")
	goTo(p, spot("K_East").Position + Vector3.new(0, 0, 7))
	fire(p, "RequestBuild", "K_East", "Barracks") -- 30 > 25 left
	check(
		"unaffordable build refused",
		spot("K_East"):GetAttribute("StructureId") == "" and gold() == 25,
		gold()
	)
	S.EconomyService:AddIncome(200) -- test funds; the rest of the match uses real income
	fire(p, "RequestBuild", "K_East", "Farm")
	check("wrong category refused", spot("K_East"):GetAttribute("StructureId") == "", "built")
	build(p, "K_West", "Barracks")
	build(p, "N_Wall", "Wall")
	build(p, "N_Tower2", "ArcherTower")
	local before = gold()
	fire(p, "RequestUpgrade", "N_Tower2")
	check(
		"upgrade",
		spot("N_Tower2"):GetAttribute("Level") == 2 and before - gold() == 35,
		`{before} -> {gold()}`
	)
	fire(p, "RequestUpgrade", "N_Tower2")
	check(
		"upgrade past max refused",
		spot("N_Tower2"):GetAttribute("Level") == 2 and before - gold() == 35,
		gold()
	)
end

local function troopChecks(p: Player)
	check("Barracks spawns squad", #troops() == 3, #troops())
	local sq = ask(p, "state").Squads
	check("client sees squad", sq and sq[1] and sq[1].Size == 3, sq and #sq)
	goTo(p, Vector3.new(-40, 0, 5))
	fire(p, "TroopCommand", "All", "Follow")
	check(
		"Follow",
		waitFor(4, function()
			return near(troopCenter(), Vector3.new(-40, 0, 5), 9)
		end),
		troopCenter()
	)
	fire(p, "TroopCommand", "All", "Hold")
	local held = troopCenter()
	local rally = Vector3.new(-20, 0, 22)
	goTo(p, rally + Vector3.new(0, 0, 14))
	task.wait(0.7)
	check("Hold", near(troopCenter(), held, 4), `{held} -> {troopCenter()}`)
	fire(p, "TroopCommand", "All", "Rally", rally)
	check(
		"Rally",
		waitFor(4, function()
			return near(troopCenter(), rally, 4)
		end),
		troopCenter()
	)
	fire(p, "TroopCommand", "All", "Rally", Vector3.new(0, 0, -32)) -- guard the north lane
end

-- M4: gacha + inventory ------------------------------------------------------------

local function gachaChecks(p: Player)
	local eco, data = S.EconomyService, nil :: any
	data = waitFor(10, function()
		return S.DataService:GetData(p)
	end)
	if not check("profile loads", data, "no profile") then
		return
	end
	local function roll(count: any): any
		task.wait(1.05) -- RollBanner allows 1/s
		return ask(p, "invoke", "RollBanner", "Standard", count)
	end
	for _, id in { "Standard", "StormRateUp" } do
		local odds = ask(p, "invoke", "GetBannerOdds", id)
		local tiers, items = 0, 0
		for _, r in odds.Rarities or {} do
			tiers += r.Percent
		end
		for _, i in odds.Items or {} do
			items += i.Percent
		end
		check(
			`{id} odds sum to 100%`,
			math.abs(tiers - 100) < 0.01 and math.abs(items - 100) < 0.01,
			`tiers {tiers}, items {items}`
		)
	end
	fire(p, "DebugCommand", "policy", "restricted")
	local r = roll(1)
	local _, free = eco:GetCrystals(p)
	check("starter roll", r.Ok and #r.Results == 1 and free == 0, HttpService:JSONEncode(r))
	r = roll(1)
	check("roll without Crystals refused", not r.Ok, HttpService:JSONEncode(r))
	r = roll(5)
	check(
		"roll count 5 rejected",
		not (r and r.Ok) and rejected("RollBanner"),
		HttpService:JSONEncode(r or {})
	)

	fire(p, "DebugCommand", "paid", "900")
	r = roll(10)
	check(
		"restricted player can't roll with paid",
		not r.Ok and eco:GetCrystals(p) == 900,
		eco:GetCrystals(p)
	)
	fire(p, "PurchaseCrystals", "Crystals_300")
	check("restricted player can't buy", eco:GetCrystals(p) == 900, eco:GetCrystals(p))
	fire(p, "DebugCommand", "policy", "open")
	r = roll(10)
	local epic = false
	for _, x in r.Results or {} do
		epic = epic or table.find({ "Epic", "Legendary", "Mythic" }, x.Rarity) ~= nil
	end
	check("10-pull has Epic or better", r.Ok and #r.Results == 10 and epic, HttpService:JSONEncode(r))
	check("10-pull costs 900", eco:GetCrystals(p) == 0, eco:GetCrystals(p))
	S.MonetizationService:_grant(p, "Crystals_300", "SMOKE-1")
	S.MonetizationService:_grant(p, "Crystals_300", "SMOKE-1")
	check("receipt granted once", eco:GetCrystals(p) == 300, eco:GetCrystals(p))

	data.Inventory.LeatherVest = { Ascension = 0, Shards = 2 }
	fire(p, "AscendItem", "LeatherVest")
	local hum = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
	check(
		"ascension spends shards and raises stats",
		data.Inventory.LeatherVest.Ascension == 1
			and data.Inventory.LeatherVest.Shards == 0
			and hum
			and hum.MaxHealth > 120,
		`{HttpService:JSONEncode(data.Inventory.LeatherVest)} hp={hum and hum.MaxHealth}`
	)

	data.Inventory.FlameArcherTower = nil
	goTo(p, spot("N_Tower1").Position + Vector3.new(0, 0, 7))
	fire(p, "RequestBuild", "N_Tower1", "FlameArcherTower")
	check("locked variant refused", spot("N_Tower1"):GetAttribute("StructureId") == "", "built")
	S.InventoryService:Grant(p, "FlameArcherTower")
	S.EconomyService:AddIncome(100)
	build(p, "N_Tower1", "FlameArcherTower")
end

-- Nights ---------------------------------------------------------------------------

local function startNight(players: { Player })
	for _, p in players do
		ask(p, "fire", "ReadyForNight")
	end
	return waitFor(3, function()
		return phase() == "Night"
	end)
end

local function heroHit(kind: string?, char: Instance?): boolean
	return dealt(function(d)
		return d.Source == char and d.Team == "Enemy" and d.Kind == kind
	end)
end

local function solo(p: Player)
	boot(p)
	bootChecks(p)
	spoofChecks(p)
	buildChecks(p)
	troopChecks(p)
	local m4 = S.InventoryService.Owns ~= nil

	-- smoke.py sees this attribute and holds the real key, which covers the HUD's input path.
	workspace:SetAttribute("SmokeKey", "N")
	if
		not check(
			"holding N starts the night",
			waitFor(10, function()
				return phase() == "Night"
			end),
			phase()
		)
	then
		startNight({ p })
	end

	-- Night 1: structures and troops fight alone while the hero dies and respawns.
	local before, bountyBefore = gold(), bounty
	fire(p, "RequestBuild", "E_Wall", "Wall")
	check("night build refused", spot("E_Wall"):GetAttribute("StructureId") == "", "built")
	local first = p.Character
	S.CombatService:Damage(first, 1e6)
	local died = os.clock()
	check(
		"hero respawns",
		waitFor(14, function()
			return p.Character ~= first and rootOf(p)
		end),
		"no new character"
	)
	local took = os.clock() - died
	check("night respawn takes ~10s", took > 9 and took < 13, took)
	waitFor(8, function()
		return dealt(function(d)
			return d.TargetCategory == "Wall"
		end) or phase() ~= "Night"
	end)
	check(
		"tower damages enemies",
		dealt(function(d)
			return d.SourceName == "ArcherTower_N_Tower2"
		end),
		"no tower hits"
	)
	check(
		"troops damage enemies",
		dealt(function(d)
			return d.SourceName == "Footman"
		end),
		"no troop hits"
	)
	ask(p, "fight", true, 3)
	clearNight(1)
	check(
		"enemies attack the wall",
		dealt(function(d)
			return d.TargetCategory == "Wall"
		end),
		"wall never hit"
	)
	task.wait(0.2)
	local want = before + bounty - bountyBefore + Towers.Farm.Levels[1].GoldPerDay
	check("bounties and farm income paid", gold() == want, `{gold()}, expected {want}`)
	local wall = workspace.Structures:FindFirstChild("Wall_N_Wall")
	check(
		"dawn repairs structures",
		wall and wall:GetAttribute("Health") == 300,
		wall and wall:GetAttribute("Health")
	)

	-- Night 2: Frostbow (ranged, slow).
	if m4 then
		S.InventoryService:Grant(p, "Frostbow")
	end
	fire(p, "EquipItem", "Frostbow")
	check("equip Frostbow", ask(p, "state").Hero.Loadout.Weapon == "Frostbow", "HeroState not updated")
	if m4 then
		check(
			"owned weapon saved to loadout",
			S.DataService:GetData(p).Loadout.Weapon == "Frostbow",
			"not saved"
		)
	end
	table.clear(damage)
	ask(p, "fight", true, 10)
	startNight({ p })
	local slowed = false
	local slowConn = RunService.Heartbeat:Connect(function()
		for _, e in workspace.Enemies:GetChildren() do
			slowed = slowed or e:GetAttribute("SlowedUntil") ~= nil
		end
	end)
	check(
		"Frostbow hits at range",
		waitFor(15, function()
			return heroHit(nil, p.Character)
		end),
		"no hits"
	)
	check(
		"Frostbow passive slows",
		waitFor(3, function()
			return slowed
		end),
		"no slow"
	)
	local speeds = 1
	fire(p, "HeroAbility", 1, Vector3.zero)
	for _, e in workspace.Enemies:GetChildren() do
		speeds = math.min(speeds, S.CombatService:GetSpeedMult(e))
	end
	check("FrostNova slows 40%", speeds <= 0.61, speeds)
	local hero = ask(p, "state").Hero
	check(
		"ability cooldown starts",
		hero.Abilities[1].ReadyAt > workspace:GetServerTimeNow() + 5,
		"still ready"
	)
	clearNight(2)
	slowConn:Disconnect()

	-- Night 3: Stormcaller (melee, Cleave, StormArc, chain passive).
	fire(p, "EquipItem", "Stormcaller")
	check("equip Stormcaller", ask(p, "state").Hero.Loadout.Weapon == "Stormcaller", "HeroState not updated")
	table.clear(damage)
	local meta = m4 and table.clone(S.DataService:GetData(p).Currencies)
	ask(p, "fight", true, 3)
	startNight({ p })
	waitFor(15, function()
		return heroHit(nil, p.Character)
	end)
	check("Stormcaller hits", heroHit(nil, p.Character), "no hits")
	waitFor(8, function()
		return #workspace.Enemies:GetChildren() >= 1
	end)
	fire(p, "HeroAbility", 1, Vector3.zero)
	fire(p, "HeroAbility", 2, rootOf(p) and (rootOf(p) :: BasePart).Position or Vector3.zero)
	check("abilities deal damage", heroHit("Ability", p.Character), "no ability hits")
	clearNight(3)
	check("match won", phase() == "Won", phase())
	task.wait(0.3)
	check("HUD shows VICTORY", ask(p, "text", "Hud.Result") == "VICTORY", ask(p, "text", "Hud.Result"))
	if meta then
		local now, reward = S.DataService:GetData(p).Currencies, Levels.Meadow.Reward
		check(
			"win rewards paid",
			now.Gold - meta.Gold == reward.Gold
				and now.CrystalsFree - meta.CrystalsFree == reward.CrystalsFree,
			HttpService:JSONEncode(now)
		)
	end
end

local function gacha(p: Player)
	if not S.InventoryService.Owns then
		return -- ref from before M4; smoke.py reports a run without checks as skipped
	end
	boot(p)
	gachaChecks(p)
	goTo(p, Vector3.new(0, 0, 60))
	startNight({ p })
	local function by(kind: string?): () -> boolean
		return function()
			return dealt(function(d)
				return d.SourceName == "FlameArcherTower_N_Tower1" and d.Kind == kind
			end)
		end
	end
	check("FlameArcherTower shoots", waitFor(20, by(nil)), "no hits")
	check("FlameArcherTower burns", waitFor(3, by("DoT")), "no burn damage")
end

local function coop(a: Player, b: Player)
	boot(a)
	boot(b)
	build(a, "K_West", "Barracks")
	local squad = `B_K_West`
	goTo(b, Vector3.new(0, 0, 40))
	fire(b, "TroopCommand", squad, "Follow")
	check("can't command a teammate's squad", rejected("TroopCommand"), "accepted")
	for night = 1, Levels.Meadow.Nights do
		local startKills = kills
		for _, p in { a, b } do
			fire(p, "EquipItem", "Stormcaller")
			ask(p, "fight", true, 3)
		end
		if night == 1 then
			ask(a, "fire", "ReadyForNight")
			task.wait(0.5)
			check("night waits for both players", phase() == "Day", phase())
			local text = ask(b, "text", "Hud.Ready")
			check("HUD shows 1/2 ready", text and string.find(text, "(1/2)", 1, true), text)
			startNight({ b })
		else
			startNight({ a, b })
		end
		local count = 0
		for _, g in Waves.Meadow[night] do
			count += math.floor(g.Count * Scaling.EnemyCountMult[2] + 0.5)
		end
		clearNight(night)
		check(
			`night {night} scales to 2 players`,
			kills - startKills == count,
			`{kills - startKills} of {count}`
		)
	end
	check("co-op match won", phase() == "Won", phase())
	for _, p in { a, b } do
		check(
			`{p.Name} dealt damage`,
			dealt(function(d)
				return d.SourceName == p.Name
			end),
			"none"
		)
	end
end

local function lose(p: Player)
	boot(p)
	goTo(p, Vector3.new(0, 0, 60))
	local keep = S.MatchService:GetKeep()
	S.CombatService:Damage(keep, 485) -- leave three hits so the match ends quickly
	startNight({ p })
	check(
		"undefended Keep falls",
		waitFor(45, function()
			return phase() == "Lost"
		end),
		`{phase()}, keep={keep:GetAttribute("Health")}`
	)
	task.wait(0.3)
	check("HUD shows DEFEAT", ask(p, "text", "Hud.Result") == "DEFEAT", ask(p, "text", "Hud.Result"))
	check("enemies cleared", #workspace.Enemies:GetChildren() == 0, #workspace.Enemies:GetChildren())
	fire(p, "ReadyForNight")
	check("lost match stays over", phase() == "Lost", phase())
end

-- Runner -----------------------------------------------------------------------------

function SmokeProbe:Init(registry: { [string]: any })
	S = registry
	order = Instance.new("RemoteFunction")
	order.Name = "SmokeOrder"
	order.Parent = ReplicatedStorage

	local combat = registry.CombatService
	local original = combat.Damage
	combat.Damage = function(this: any, target: Instance, amount: number, source: Instance?, kind: string?)
		local e = this:Get(target)
		table.insert(damage, {
			Source = source,
			SourceName = source and source.Name,
			Kind = kind,
			Team = e and e.Team,
			TargetCategory = e and e.Category,
		})
		return original(this, target, amount, source, kind)
	end
end

function SmokeProbe:Start()
	local args = StudioTestService:GetTestArgs()
	local scenario = type(args) == "table" and args.Scenario
	if not scenario then
		return
	end
	local Enemies = require(Config.Enemies) :: any
	S.CombatService:OnKilled(function(target)
		if Enemies[target.Name] then
			kills += 1
			bounty += Enemies[target.Name].GoldBounty
		end
	end)
	local need = if scenario == "coop" then 2 else 1
	local t0, frames, nightTime = os.clock(), 0, 0
	RunService.Heartbeat:Connect(function(dt)
		if phase() == "Night" then
			frames += 1
			nightTime += dt
		end
	end)

	local finished = false
	local thread = task.spawn(function()
		local ok, err = xpcall(function()
			waitFor(60, function() -- co-op clients can take a while to open
				return #Players:GetPlayers() >= need
			end)
			local list = Players:GetPlayers()
			assert(#list >= need, `only {#list} of {need} players joined`)
			if scenario == "coop" then
				coop(list[1], list[2])
			elseif scenario == "lose" then
				lose(list[1])
			elseif scenario == "gacha" then
				gacha(list[1])
			else
				solo(list[1])
			end
		end, debug.traceback)
		if not ok then
			check("scenario runs to the end", false, err)
		end
		finished = true
	end)
	if not waitFor(MATCH_LIMIT, function()
		return finished
	end) then
		task.cancel(thread)
		check("scenario runs to the end", false, `stuck after {MATCH_LIMIT}s, phase {phase()}`)
	end

	local errors, warnings = {}, {}
	for _, m in LogService:GetLogHistory() do
		if m.messageType == Enum.MessageType.MessageError then
			table.insert(errors, `server: {m.message}`)
		elseif m.messageType == Enum.MessageType.MessageWarning then
			table.insert(warnings, m.message)
		end
	end
	for _, p in Players:GetPlayers() do
		local ok, list = pcall(ask, p, "errors")
		for _, e in if ok then list else { `could not read log: {list}` } do
			table.insert(errors, `{p.Name}: {e}`)
		end
	end
	StudioTestService:EndTest(HttpService:JSONEncode({
		Checks = results,
		Errors = errors,
		Warnings = warnings,
		Seconds = math.floor(os.clock() - t0),
		NightFps = if nightTime > 0 then math.floor(frames / nightTime) else 0,
	}))
end

return SmokeProbe
