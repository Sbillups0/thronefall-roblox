--!strict
-- HeroService: Spawns hero per player, applies equipped weapon/equipment stats, validates attack/ability intents (range, cooldown).
local HeroService = {}

local services: { [string]: any }

function HeroService:Init(registry: { [string]: any })
	services = registry
end

function HeroService:Start() end

return HeroService
