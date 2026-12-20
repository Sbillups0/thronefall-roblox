--!strict
-- InventoryService: Owned weapons/equipment/variants, ascension levels, equip loadout. Validates equip intents.
local InventoryService = {}

local services: { [string]: any }

function InventoryService:Init(registry: { [string]: any })
	services = registry
end

function InventoryService:Start() end

return InventoryService
