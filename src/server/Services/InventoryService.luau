--!strict
-- InventoryService: owned items in the profile (Inventory[id] = { Ascension, Shards }), duplicate shards,
-- ascension, equip from inventory (loadout saved to the profile) and the ProfileState push to the owner.
local Shared = game:GetService("ReplicatedStorage").Shared
local Rarities = require(Shared.Config.Rarities)
local HeroConfig = require(Shared.Config.Hero)
local Items = require(Shared.Items)
local Net = require(Shared.Net)
local RemoteGuard = require(script.Parent.Parent.Util.RemoteGuard)

local T = RemoteGuard.T

local InventoryService = {}

local services: { [string]: any }
local profileState: RemoteEvent
local notify: RemoteEvent

function InventoryService:Init(registry: { [string]: any })
	services = registry
end

function InventoryService:Start()
	profileState = Net.event("ProfileState")
	notify = Net.event("Notify")

	RemoteGuard.on("EquipItem", { args = { T.string(32) }, rate = 2, burst = 4 }, function(player, itemId)
		self:_equip(player, itemId)
	end)
	RemoteGuard.on("AscendItem", { args = { T.string(32) }, rate = 2, burst = 4 }, function(player, itemId)
		self:_ascend(player, itemId)
	end)

	services.DataService:OnLoaded(function(player: Player, data: any)
		services.DataService:Update(player, function(d: any)
			for _, id in HeroConfig.DefaultLoadout do -- starter gear is always owned
				if not d.Inventory[id] then
					d.Inventory[id] = { Ascension = 0, Shards = 0 }
				end
			end
		end)
		for _, id in data.Loadout do
			if id ~= "" and self:Owns(player, id) then
				services.HeroService:Equip(player, id)
			end
		end
		services.HeroService:Refresh(player) -- apply ascension stars to default gear too
		self:Push(player)
	end)
end

function InventoryService:Owns(player: Player, itemId: string): boolean
	local data = services.DataService:GetData(player)
	return data ~= nil and data.Inventory[itemId] ~= nil
end

function InventoryService:GetStars(player: Player, itemId: string): number
	local data = services.DataService:GetData(player)
	local e = data and data.Inventory[itemId]
	return if e then e.Ascension else 0
end

-- Adds an item; duplicates convert to the rarity's DupeShards. Synchronous (used inside gacha commits).
function InventoryService:Grant(player: Player, itemId: string): { New: boolean, Shards: number }
	local item = Items.get(itemId)
	local res = services.DataService:Update(player, function(data: any)
		local e = data.Inventory[itemId]
		if not e then
			data.Inventory[itemId] = { Ascension = 0, Shards = 0 }
			return { New = true, Shards = 0 }
		end
		local shards = if item then Rarities.Tiers[item.Rarity].DupeShards else 1
		e.Shards += shards
		return { New = false, Shards = shards }
	end)
	return res or { New = false, Shards = 0 }
end

function InventoryService:_equip(player: Player, itemId: string)
	local item = Items.get(itemId)
	if item and item.Kind ~= "Variant" and self:Owns(player, itemId) then
		if services.HeroService:Equip(player, itemId) then
			services.DataService:Update(player, function(data: any)
				data.Loadout[item.Slot :: string] = itemId
			end)
			notify:FireClient(player, `Equipped {item.Name}`)
			self:Push(player)
		end
	else
		services.HeroService:DebugEquip(player, itemId) -- rejects + logs for non-debug users
	end
end

function InventoryService:_ascend(player: Player, itemId: string)
	local item = Items.get(itemId)
	if not item then
		RemoteGuard.reject(player, "AscendItem", "unknown item")
		return
	end
	local stars = services.DataService:Update(player, function(data: any): number?
		local e = data.Inventory[itemId]
		local cost = e and Items.nextStarCost(e.Ascension)
		if not e or not cost or e.Shards < cost then
			return nil
		end
		e.Shards -= cost
		e.Ascension += 1
		return e.Ascension
	end)
	if not stars then
		notify:FireClient(player, "Can't ascend: not enough shards or max stars.")
		return
	end
	notify:FireClient(player, `{item.Name} ascended to {stars}★`)
	services.HeroService:Refresh(player)
	self:Push(player)
end

-- Full owner snapshot. Cheap enough to resend on every change at M4 scale.
function InventoryService:Push(player: Player)
	local data = services.DataService:GetData(player)
	if not data or not profileState then
		return
	end
	local items = {}
	for id, e in data.Inventory do
		items[id] = { Stars = e.Ascension, Shards = e.Shards }
	end
	profileState:FireClient(player, {
		Crystals = { Paid = data.Currencies.CrystalsPaid, Free = data.Currencies.CrystalsFree },
		Gold = data.Currencies.Gold,
		Items = items,
		Loadout = services.HeroService:GetLoadout(player) or data.Loadout,
		Pity = data.Pity,
		PaidRestricted = services.MonetizationService:IsPaidRandomRestricted(player),
	})
end

return InventoryService
