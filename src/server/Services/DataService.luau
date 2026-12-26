--!strict
-- DataService: ProfileStore wrapper. Session-locked player profiles; all other services read/write through here.
local Players = game:GetService("Players")
local ProfileStore = require(script.Parent.Parent.Vendor.ProfileStore)

local TEMPLATE = {
	Version = 1,
	Currencies = { Gold = 0, CrystalsPaid = 0, CrystalsFree = 0 }, -- paid/free split for policy + refunds
	Inventory = {} :: { [string]: { Ascension: number, Shards: number } }, -- keyed by item id
	Loadout = { Weapon = "", Armor = "", Trinket = "" },
	Pity = {} :: { [string]: { SinceEpic: number, SinceLegendary: number, SinceMythic: number } }, -- keyed by pity group
	Progress = { LevelsCleared = {} :: { [string]: number } },
	PurchaseHistory = {} :: { string }, -- processed receipt ids (idempotency)
}

local DataService = {}
local store = ProfileStore.New("PlayerData_v1", TEMPLATE)
local profiles: { [Player]: any } = {}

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
	else
		prof:EndSession()
	end
end

function DataService:GetData(player: Player): typeof(TEMPLATE)?
	local prof = profiles[player]
	return prof and prof.Data
end

return DataService
