--!strict
-- Remote registry. Clients send INTENTS only; server validates everything.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Net = {}

Net.Events = { -- client -> server intents unless noted
	"RequestBuild", -- (spotId, structureId)
	"RequestUpgrade", -- (spotId)
	"HeroAttack", -- (aimDirection)
	"HeroAbility", -- (slot, aimPosition)
	"TroopCommand", -- (squadId | "All", "Rally"|"Follow"|"Hold", position?)
	"DebugTroopStress", -- () Studio-only troop/enemy stress spawn
	"ReadyForNight", -- ()
	"EquipItem", -- (itemId) owned items; Studio/debug users may equip anything
	"AscendItem", -- (itemId) spend shards for the next star
	"PurchaseCrystals", -- (productKey) server checks policy, then prompts the developer product
	"DebugCommand", -- (cmd, arg?) Studio-only: crystals/paid/policy
	"MatchState", -- server -> client: phase/night/gold/keep/ready snapshot
	"Notify", -- server -> client: short feedback text (e.g. build rejected)
	"ProfileState", -- server -> owner: crystals, owned items (stars/shards), loadout, pity, paid-restricted flag
	"HeroState", -- server -> owner: loadout, stats, ability cooldowns (server time)
	"SquadState", -- server -> owner: list of { Id, Label, Command, Alive, Size, Anchor? }
	"HeroFx", -- server -> all: (vfxName, data) hit/ability visuals
}
Net.Unreliable = { -- server -> client, lossy is fine
	"DamageNumber", -- (position, amount, kind?)
}
Net.Functions = {
	"RollBanner", -- (bannerId, count: 1|10) -> results | error
	"GetBannerOdds", -- (bannerId) -> per-rarity + per-item rates
}

local FOLDER = "Remotes"

function Net.createRemotes()
	assert(RunService:IsServer())
	local folder = Instance.new("Folder")
	folder.Name = FOLDER
	for _, n in Net.Events do
		local r = Instance.new("RemoteEvent")
		r.Name = n
		r.Parent = folder
	end
	for _, n in Net.Unreliable do
		local r = Instance.new("UnreliableRemoteEvent")
		r.Name = n
		r.Parent = folder
	end
	for _, n in Net.Functions do
		local r = Instance.new("RemoteFunction")
		r.Name = n
		r.Parent = folder
	end
	folder.Parent = ReplicatedStorage
end

function Net.get(name: string): Instance
	return ReplicatedStorage:WaitForChild(FOLDER):WaitForChild(name)
end

function Net.event(name: string): RemoteEvent
	return Net.get(name) :: RemoteEvent
end

function Net.unreliable(name: string): UnreliableRemoteEvent
	return Net.get(name) :: UnreliableRemoteEvent
end

return Net
