--!strict
-- MatchService: One match per server. Owns level, day/night phase, ready-up, win/lose, and the MatchState broadcast.
-- Day ends when every player sent ReadyForNight; in co-op the first ready starts a READY_TIMEOUT countdown.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local Shared = game:GetService("ReplicatedStorage").Shared
local Levels = require(Shared.Config.Levels)
local Scaling = require(Shared.Config.Scaling)
local Net = require(Shared.Net)
local RemoteGuard = require(script.Parent.Parent.Util.RemoteGuard)

export type Phase = "Day" | "Night" | "Won" | "Lost"

local READY_TIMEOUT = 60
local KEEP_PROMPT_HOLD = 1 -- seconds; hold the Keep prompt to ready up
local DEFAULT_KEEP_HEALTH = 500
local BROADCAST_INTERVAL = 0.1

local MatchService = {}

local services: { [string]: any }
local levelId: string
local level: any
local phase: Phase = "Day"
local night = 0 -- nights started so far
local ready: { [Player]: boolean } = {}
local readyDeadline: number? -- server time (GetServerTimeNow)
local phaseToken = 0 -- invalidates pending ready timers
local keep: Instance?
local keepPrompt: ProximityPrompt?
local dirty = true
local matchState: RemoteEvent

function MatchService:Init(registry: { [string]: any })
	services = registry
	local attr = workspace:GetAttribute("LevelId")
	levelId = if type(attr) == "string" and Levels[attr] then attr else "Meadow"
	level = Levels[levelId]
end

function MatchService:Start()
	matchState = Net.event("MatchState")
	self:_registerKeep()

	RemoteGuard.on("ReadyForNight", { args = {}, rate = 1, burst = 3 }, function(player)
		self:_onReady(player)
	end)
	Players.PlayerAdded:Connect(function()
		dirty = true
	end)
	Players.PlayerRemoving:Connect(function(player)
		ready[player] = nil
		dirty = true
		task.defer(function()
			self:_checkReady()
		end)
	end)

	self:_beginDay(true)
	while true do
		task.wait(BROADCAST_INTERVAL)
		if dirty then
			dirty = false
			self:_broadcast()
		end
	end
end

-- Queries ----------------------------------------------------------------

function MatchService:GetLevelId(): string
	return levelId
end

function MatchService:GetPhase(): Phase
	return phase
end

function MatchService:GetKeep(): Instance?
	return keep
end

function MatchService:GetPlayerCount(): number
	return math.clamp(#Players:GetPlayers(), 1, #Scaling.EnemyHealthMult)
end

function MatchService:MarkDirty()
	dirty = true
end

-- Phase flow -------------------------------------------------------------

function MatchService:_registerKeep()
	local tagged = CollectionService:GetTagged("Keep")
	keep = tagged[1]
	if not keep then
		warn("[MatchService] No instance tagged 'Keep'; match cannot be lost.")
		return
	end
	local maxHp = keep:GetAttribute("MaxHealth")
	services.CombatService:Register(keep, {
		Team = "Defender",
		Kind = "Keep",
		MaxHealth = if type(maxHp) == "number" and maxHp > 0 then maxHp else DEFAULT_KEEP_HEALTH,
		OnDeath = function()
			self:_endMatch(false)
		end,
		OnHealthChanged = function()
			dirty = true
		end,
	})

	-- Server-side prompt: Triggered gives an authenticated player, so no remote is involved.
	local anchor = if keep:IsA("Model") then keep.PrimaryPart else keep
	if anchor and anchor:IsA("BasePart") then
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "ReadyPrompt"
		prompt.ActionText = "Start Night"
		prompt.ObjectText = "Keep"
		prompt.HoldDuration = KEEP_PROMPT_HOLD
		prompt.MaxActivationDistance = 20
		prompt.RequiresLineOfSight = false
		prompt.Parent = anchor
		prompt.Triggered:Connect(function(player)
			self:_onReady(player)
		end)
		keepPrompt = prompt
	end
end

function MatchService:_setPromptEnabled(enabled: boolean)
	if keepPrompt then
		keepPrompt.Enabled = enabled
	end
end

function MatchService:_beginDay(first: boolean)
	phaseToken += 1
	phase = "Day"
	table.clear(ready)
	readyDeadline = nil
	self:_setPromptEnabled(true)
	if first then
		services.EconomyService:Reset(level.StartingGold)
	else
		services.BuildService:OnDawn()
		if keep then
			services.CombatService:Restore(keep)
		end
		services.HeroService:OnDawn()
	end
	dirty = true
end

function MatchService:_onReady(player: Player)
	if phase ~= "Day" then
		RemoteGuard.reject(player, "ReadyForNight", `wrong phase ({phase})`)
		return
	end
	if ready[player] then
		return
	end
	ready[player] = true
	dirty = true
	if not readyDeadline and #Players:GetPlayers() > 1 then
		readyDeadline = workspace:GetServerTimeNow() + READY_TIMEOUT
		local token = phaseToken
		task.delay(READY_TIMEOUT, function()
			if token == phaseToken and phase == "Day" then
				self:_beginNight()
			end
		end)
	end
	self:_checkReady()
end

function MatchService:_checkReady()
	if phase ~= "Day" or next(ready) == nil then
		return
	end
	for _, p in Players:GetPlayers() do
		if not ready[p] then
			return
		end
	end
	self:_beginNight()
end

function MatchService:_beginNight()
	phaseToken += 1
	phase = "Night"
	night += 1
	readyDeadline = nil
	self:_setPromptEnabled(false)
	dirty = true
	services.WaveService:StartNight(levelId, night, self:GetPlayerCount())
	services.HeroService:OnNight()
end

-- Called by WaveService when the night's spawns are exhausted and all enemies are dead.
function MatchService:OnNightCleared()
	if phase ~= "Night" then
		return
	end
	if night >= level.Nights then
		self:_endMatch(true)
	else
		self:_beginDay(false)
	end
end

function MatchService:_endMatch(won: boolean)
	if phase == "Won" or phase == "Lost" then
		return
	end
	phaseToken += 1
	phase = if won then "Won" else "Lost"
	readyDeadline = nil
	self:_setPromptEnabled(false)
	services.WaveService:Clear()
	dirty = true
	if won then -- per-player meta rewards (no co-op penalty)
		local reward = level.Reward or {}
		for _, p in Players:GetPlayers() do
			services.EconomyService:GrantCurrency(p, "Gold", reward.Gold or 0)
			services.EconomyService:GrantCurrency(p, "CrystalsFree", reward.CrystalsFree or 0)
		end
	end
end

function MatchService:_broadcast()
	local readyIds = {}
	for p in ready do
		table.insert(readyIds, p.UserId)
	end
	local keepEntry = keep and services.CombatService:Get(keep)
	matchState:FireAllClients({
		Phase = phase,
		Night = night,
		Nights = level.Nights,
		LevelName = level.Name,
		Gold = services.EconomyService:GetGold(),
		ReadyIds = readyIds,
		PlayerCount = #Players:GetPlayers(),
		ReadyDeadline = readyDeadline,
		KeepHealth = keepEntry and math.ceil(keepEntry.Health),
		KeepMaxHealth = keepEntry and keepEntry.MaxHealth,
		EnemiesLeft = services.WaveService:GetRemaining(),
	})
end

return MatchService
