--!strict
-- BuildService: Validates build/upgrade intents on predefined BuildSpots; charges gold; instantiates tower/barracks/wall/economy structures.
local BuildService = {}

local services: { [string]: any }

function BuildService:Init(registry: { [string]: any })
	services = registry
end

function BuildService:Start() end

return BuildService
