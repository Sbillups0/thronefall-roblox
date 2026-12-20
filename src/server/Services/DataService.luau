--!strict
-- DataService: ProfileStore wrapper. Session-locked player profiles; all other services read/write through here.
local Players = game:GetService("Players")
local ProfileStore = require(script.Parent.Parent.Vendor.ProfileStore)
local Rewards = require(game:GetService("ReplicatedStorage").Shared.Config.Rewards)

local TEMPLATE = {
	Version = 1,
	Currencies = { Gold = 0, CrystalsPaid = 0, CrystalsFree = Rewards.StarterCrystalsFree }, -- paid/free split for policy + refunds
	Inventory = {} :: { [string]: { Ascension: number, Shards: number } }, -- keyed by item id
	Loadout = { Weapon = "", Armor = "", Trinket = "" },
	Pity = {} :: {
		[string]: {
			SinceEpic: number,
			SinceLegendary: number,
			SinceMythic: number,
			FeaturedGuaranteed: boolean,
		},
	}, -- keyed by pity group
	Progress = { LevelsCleared = {} :: { [string]: number } },
	PurchaseHistory = {} :: { string }, -- processed receipt ids (idempotency)
}

local DataService = {}
local store = ProfileStore.New("PlayerData_v1", TEMPLATE)
local profiles: { [Player]: any } = {}
local loadedCallbacks: { (Player, any) -> () } = {}

function DataService:Init(_registry) end

function DataService:Start()
	Players.PlayerAdded:Connect(function(p)
		self:_load(p)
	end)
	Players.PlayerRemoving:Connect(function(p)
		local prof = profiles[p]
		if prof then
			prof:EndSession()
		end
	end)
	for _, p in Players:GetPlayers() do
		task.spawn(self._load, self, p)
	end
end

function DataService:_load(player: Player)
	local prof = store:StartSessionAsync(`Player_{player.UserId}`, {
		Cancel = function()
			return player.Parent ~= Players
		end,
	})
	if not prof then
		player:Kick("Data failed to load, please rejoin.")
		return
	end
	prof:AddUserId(player.UserId)
	prof:Reconcile()
	prof.OnSessionEnd:Connect(function()
		profiles[player] = nil
		player:Kick("Session ended (joined elsewhere?).")
	end)
	if player.Parent == Players then
		profiles[player] = prof
		for _, cb in loadedCallbacks do
			task.spawn(cb, player, prof.Data)
		end
	else
		prof:EndSession()
	end
end

-- Runs `cb` for every profile that loads from now on (and ones already loaded).
function DataService:OnLoaded(cb: (Player, any) -> ())
	table.insert(loadedCallbacks, cb)
	for p, prof in profiles do
		task.spawn(cb, p, prof.Data)
	end
end

function DataService:GetData(player: Player): typeof(TEMPLATE)?
	local prof = profiles[player]
	return prof and prof.Data
end

-- The write path: `fn` mutates the profile synchronously (must not yield) and its result is returned.
-- Returns nil when the profile isn't loaded. M5 adds versioning/save hooks here.
function DataService:Update<R>(player: Player, fn: (typeof(TEMPLATE)) -> R): R?
	local prof = profiles[player]
	if not prof then
		return nil
	end
	return fn(prof.Data)
end

return DataService
