--!strict
-- WaveService: Spawns night waves from Config.Waves along level lanes; scales HP/count via Config.Scaling; ends night when wave cleared.
local WaveService = {}

local services: { [string]: any }

function WaveService:Init(registry: { [string]: any })
	services = registry
end

function WaveService:Start() end

return WaveService
