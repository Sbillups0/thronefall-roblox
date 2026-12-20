--!strict
-- EconomyService: In-match shared gold pool. Income is scaled by Scaling.GoldIncomeMult[playerCount].
-- Meta currencies (Gold, Crystals) via DataService arrive in M4/M5.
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

return EconomyService
