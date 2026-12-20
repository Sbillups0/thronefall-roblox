--!strict
-- EconomyService: In-match shared gold pool. Income is scaled by Scaling.GoldIncomeMult[playerCount].
-- Meta currencies live in the profile (DataService): Gold, CrystalsPaid (Robux), CrystalsFree (earned). Spend free first.
local Scaling = require(game:GetService("ReplicatedStorage").Shared.Config.Scaling)

local EconomyService = {}

local services: { [string]: any }
local gold = 0
local fraction = 0 -- carries sub-1 remainders from scaled income

local function changed()
	services.MatchService:MarkDirty()
end

function EconomyService:Init(registry: { [string]: any })
	services = registry
end

function EconomyService:Start() end

function EconomyService:Reset(amount: number)
	gold = amount
	fraction = 0
	changed()
end

function EconomyService:GetGold(): number
	return gold
end

function EconomyService:TrySpend(amount: number): boolean
	if amount < 0 or gold < amount then
		return false
	end
	gold -= amount
	changed()
	return true
end

-- Base income (bounties, farms); applies co-op multiplier.
function EconomyService:AddIncome(base: number)
	if base <= 0 then
		return
	end
	local mult = Scaling.GoldIncomeMult[services.MatchService:GetPlayerCount()] or 1
	local v = base * mult + fraction
	local whole = math.floor(v)
	fraction = v - whole
	gold += whole
	changed()
end

-- Meta currencies ------------------------------------------------------------

export type MetaCurrency = "Gold" | "CrystalsPaid" | "CrystalsFree"

function EconomyService:GetCrystals(player: Player): (number, number) -- paid, free
	local data = services.DataService:GetData(player)
	if not data then
		return 0, 0
	end
	return data.Currencies.CrystalsPaid, data.Currencies.CrystalsFree
end

function EconomyService:GrantCurrency(player: Player, key: MetaCurrency, amount: number): boolean
	if amount <= 0 or amount % 1 ~= 0 then
		return false
	end
	local ok = services.DataService:Update(player, function(data: any)
		data.Currencies[key] += amount
		return true
	end)
	if ok then
		services.InventoryService:Push(player)
	end
	return ok == true
end

-- Spends free Crystals first; paid only when allowPaid (PolicyService gating for random items).
function EconomyService:TrySpendCrystals(player: Player, amount: number, allowPaid: boolean): boolean
	local ok = services.DataService:Update(player, function(data: any)
		local c = data.Currencies
		local fromFree = math.min(c.CrystalsFree, amount)
		local fromPaid = amount - fromFree
		if fromPaid > 0 and (not allowPaid or c.CrystalsPaid < fromPaid) then
			return false
		end
		c.CrystalsFree -= fromFree
		c.CrystalsPaid -= fromPaid
		return true
	end)
	if ok then
		services.InventoryService:Push(player)
	end
	return ok == true
end

return EconomyService
