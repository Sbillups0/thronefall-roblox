--!strict
-- Smoke-test client. smoke.py adds it to a throwaway place; it never ships. Runs orders from SmokeProbe so that every
-- intent goes through the real remotes: fire/invoke a remote, move the hero, read GUI text, auto-fight.
local Players = game:GetService("Players")
local LogService = game:GetService("LogService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local order = ReplicatedStorage:WaitForChild("SmokeOrder") :: RemoteFunction

local hero: any = nil -- last HeroState
local squads: any = nil -- last SquadState
local fighting = false
local fightRange = 3

local function root(): BasePart?
	local char = player.Character
	return char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function moveTo(pos: Vector3)
	local r, char = root(), player.Character
	if r and char then
		char:PivotTo(CFrame.new(pos.X, pos.Y, pos.Z))
		r.AssemblyLinearVelocity = Vector3.zero
	end
end

local function nearestEnemy(from: Vector3): BasePart?
	local folder = workspace:FindFirstChild("Enemies")
	local best: BasePart?, bestD = nil, math.huge
	for _, e in (if folder then folder:GetChildren() else {}) :: { any } do
		local d = (e.Position - from).Magnitude
		if d < bestD then
			best, bestD = e, d
		end
	end
	return best
end

(remotes:WaitForChild("HeroState") :: RemoteEvent).OnClientEvent:Connect(function(s)
	hero = s
end);
(remotes:WaitForChild("SquadState") :: RemoteEvent).OnClientEvent:Connect(function(s)
	squads = s
end)

local orders: { [string]: (...any) -> ...any } = {}

function orders.fire(name: string, ...: any)
	(remotes:FindFirstChild(name) :: RemoteEvent):FireServer(...)
end

function orders.invoke(name: string, ...: any): any
	return (remotes:FindFirstChild(name) :: RemoteFunction):InvokeServer(...)
end

orders.moveTo = moveTo

function orders.fight(on: boolean, range: number?)
	fighting = on
	fightRange = range or 3
end

-- Text of a GuiObject under PlayerGui, or nil if it is missing or hidden.
function orders.text(path: string): string?
	local inst: Instance? = player:FindFirstChild("PlayerGui")
	for _, name in string.split(path, ".") do
		inst = inst and inst:FindFirstChild(name)
	end
	local label = inst :: any
	return if label and label.Visible then label.Text else nil
end

function orders.state(): any
	return { Hero = hero, Squads = squads }
end

function orders.errors(): { string }
	local out = {}
	for _, m in LogService:GetLogHistory() do
		if m.messageType == Enum.MessageType.MessageError then
			table.insert(out, m.message)
		end
	end
	return out
end

order.OnClientInvoke = function(name: string, ...: any): ...any
	return orders[name](...)
end

while true do
	local r = root()
	local e = r and fighting and hero and nearestEnemy(r.Position)
	if not e then
		task.wait(0.1)
		continue
	end
	local away = r.Position - e.Position
	away = Vector3.new(away.X, 0, away.Z)
	if away.Magnitude > fightRange + 1 then
		local dir = if away.Magnitude > 0.1 then away.Unit else Vector3.xAxis
		moveTo(e.Position + dir * fightRange + Vector3.new(0, 2, 0))
		task.wait(0.15) -- let the new position replicate before the server range check
	end
	if e.Parent then
		local aim = e.Position - r.Position
		orders.fire("HeroAttack", Vector3.new(aim.X, 0, aim.Z).Unit)
	end
	task.wait(1 / hero.AttackRate)
end
