--!strict
-- TroopService: Squads from barracks; executes Rally/Follow/Hold commands; simple target acquisition.
local TroopService = {}

local services: { [string]: any }

function TroopService:Init(registry: { [string]: any })
	services = registry
end

function TroopService:Start() end

return TroopService
