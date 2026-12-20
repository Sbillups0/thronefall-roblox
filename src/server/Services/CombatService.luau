--!strict
-- CombatService: Single authority for damage: applies hits from heroes, towers, troops, enemies; resolves ability effects via Effects modules.
local CombatService = {}

local services: { [string]: any }

function CombatService:Init(registry: { [string]: any })
	services = registry
end

function CombatService:Start() end

return CombatService
