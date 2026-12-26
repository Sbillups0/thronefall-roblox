--!strict
-- Bootstrap: require every ModuleScript in Services, call Init() on all, then Start() on all.
local Services = script:WaitForChild("Services")
local Net = require(game:GetService("ReplicatedStorage").Shared.Net)

Net.createRemotes() -- server owns remote instances

local loaded: { [string]: any } = {}
for _, mod in Services:GetChildren() do
	if mod:IsA("ModuleScript") then
		loaded[mod.Name] = (require :: any)(mod)
	end
end
for _, svc in loaded do
	if svc.Init then
		svc:Init(loaded)
	end
end
for _, svc in loaded do
	if svc.Start then
		task.spawn(svc.Start, svc)
	end
end
