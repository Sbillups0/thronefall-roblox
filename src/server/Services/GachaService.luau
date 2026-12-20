--!strict
-- GachaService: Server-side rolls: weighted rarity -> item, pity counters, duplicate -> shards/ascension. Exposes odds to clients.
local GachaService = {}

local services: { [string]: any }

function GachaService:Init(registry: { [string]: any })
	services = registry
end

function GachaService:Start() end

return GachaService
