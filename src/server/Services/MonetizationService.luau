--!strict
-- MonetizationService: Developer products (Crystals), ProcessReceipt, PolicyService gating of paid random items (ArePaidRandomItemsRestricted).
local MonetizationService = {}

local services: { [string]: any }

function MonetizationService:Init(registry: { [string]: any })
	services = registry
end

function MonetizationService:Start() end

return MonetizationService
