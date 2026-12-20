--!strict
-- MatchService: Owns per-match state (players, level, day/night phase, shared gold, scaling by player count). One match per server.
local MatchService = {}

local services: { [string]: any }

function MatchService:Init(registry: { [string]: any })
	services = registry
end

function MatchService:Start() end

return MatchService
