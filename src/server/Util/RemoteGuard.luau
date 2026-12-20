--!strict
-- RemoteGuard: shared validation for every client->server intent.
-- Per-arg type checkers, arg-count check, per-player per-remote token-bucket rate limit.
-- Rejected calls are dropped and logged (log throttled per player/remote).
local Players = game:GetService("Players")
local Net = require(game:GetService("ReplicatedStorage").Shared.Net)

export type Check = (value: any) -> (boolean, string?)
export type Spec = {
	args: { Check }, -- one checker per positional arg; extra args are rejected
	rate: number, -- sustained calls per second
	burst: number?, -- bucket size (default ceil(rate))
}

local RemoteGuard = {}
local T = {}
RemoteGuard.T = T

local LOG_INTERVAL = 2

local function finite(n: number): boolean
	return n == n and n > -math.huge and n < math.huge
end

function T.string(maxLen: number?): Check
	local max = maxLen or 64
	return function(v)
		if type(v) ~= "string" then
			return false, "expected string"
		elseif #v > max then
			return false, "string too long"
		end
		return true
	end
end

function T.number(min: number?, max: number?): Check
	return function(v)
		if type(v) ~= "number" or not finite(v) then
			return false, "expected finite number"
		elseif (min and v < min) or (max and v > max) then
			return false, "number out of range"
		end
		return true
	end
end

function T.integer(min: number?, max: number?): Check
	local num = T.number(min, max)
	return function(v)
		local ok, err = num(v)
		if not ok then
			return false, err
		elseif v % 1 ~= 0 then
			return false, "expected integer"
		end
		return true
	end
end

function T.vector3(maxMagnitude: number?): Check
	return function(v)
		if typeof(v) ~= "Vector3" then
			return false, "expected Vector3"
		elseif not (finite(v.X) and finite(v.Y) and finite(v.Z)) then
			return false, "non-finite Vector3"
		elseif maxMagnitude and v.Magnitude > maxMagnitude then
			return false, "Vector3 too large"
		end
		return true
	end
end

function T.oneOf(options: { any }): Check
	local set = {}
	for _, o in options do
		set[o] = true
	end
	return function(v)
		if v == nil or set[v] == nil then
			return false, "value not allowed"
		end
		return true
	end
end

-- String that is a key of `tbl` (e.g. a Config table).
function T.keyOf(tbl: { [string]: any }, maxLen: number?): Check
	local str = T.string(maxLen)
	return function(v)
		local ok, err = str(v)
		if not ok then
			return false, err
		elseif tbl[v] == nil then
			return false, "unknown key"
		end
		return true
	end
end

function T.optional(check: Check): Check
	return function(v)
		if v == nil then
			return true
		end
		return check(v)
	end
end

type Bucket = { tokens: number, last: number }
local buckets: { [Player]: { [string]: Bucket } } = {}
local lastLog: { [Player]: { [string]: number } } = {}

Players.PlayerRemoving:Connect(function(p)
	buckets[p] = nil
	lastLog[p] = nil
end)

function RemoteGuard.reject(player: Player, name: string, reason: string)
	local logs = lastLog[player]
	if not logs then
		logs = {}
		lastLog[player] = logs
	end
	local now = os.clock()
	if (logs[name] or -math.huge) + LOG_INTERVAL <= now then
		logs[name] = now
		warn(`[RemoteGuard] {player.Name} ({player.UserId}) {name} rejected: {reason}`)
	end
end

local function take(player: Player, name: string, rate: number, burst: number): boolean
	local pb = buckets[player]
	if not pb then
		pb = {}
		buckets[player] = pb
	end
	local now = os.clock()
	local b = pb[name]
	if not b then
		b = { tokens = burst, last = now }
		pb[name] = b
	end
	b.tokens = math.min(burst, b.tokens + (now - b.last) * rate)
	b.last = now
	if b.tokens < 1 then
		return false
	end
	b.tokens -= 1
	return true
end

-- Rate limit + arg checks shared by events and functions. Returns true if the call may proceed.
local function admit(player: Player, name: string, spec: Spec, burst: number, ...: any): boolean
	if not take(player, name, spec.rate, burst) then
		RemoteGuard.reject(player, name, "rate limited")
		return false
	end
	local n = select("#", ...)
	if n > #spec.args then
		RemoteGuard.reject(player, name, `too many args ({n} > {#spec.args})`)
		return false
	end
	local args = table.pack(...)
	for i, check in spec.args do
		local ok, err = check(args[i])
		if not ok then
			RemoteGuard.reject(player, name, `arg {i}: {err}`)
			return false
		end
	end
	return true
end

-- Connect a validated handler to RemoteEvent `name`. Handler only runs with checked args.
function RemoteGuard.on(name: string, spec: Spec, handler: (Player, ...any) -> ())
	local burst = spec.burst or math.max(1, math.ceil(spec.rate))
	Net.event(name).OnServerEvent:Connect(function(player: Player, ...: any)
		if admit(player, name, spec, burst, ...) then
			handler(player, ...)
		end
	end)
end

-- Validated OnServerInvoke for RemoteFunction `name`. Rejected calls return { Ok = false, Error = ... }.
function RemoteGuard.onInvoke(name: string, spec: Spec, handler: (Player, ...any) -> any)
	local burst = spec.burst or math.max(1, math.ceil(spec.rate))
	local remote = Net.get(name) :: RemoteFunction
	remote.OnServerInvoke = function(player: Player, ...: any): any
		if not admit(player, name, spec, burst, ...) then
			return { Ok = false, Error = "Request rejected." }
		end
		return handler(player, ...)
	end
end

return RemoteGuard
