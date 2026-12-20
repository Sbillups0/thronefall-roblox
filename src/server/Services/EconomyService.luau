--!strict
-- EconomyService: In-match gold (shared pool, per-player split option) and meta currencies (Gold, Crystals) via DataService.
local EconomyService = {}

local services: { [string]: any }

function EconomyService:Init(registry: { [string]: any })
	services = registry
end

function EconomyService:Start() end

return EconomyService
