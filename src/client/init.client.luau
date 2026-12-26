--!strict
-- Client bootstrap: Init/Start every controller. Controllers send intents via Shared.Net and render feedback only.
local Controllers = script:WaitForChild("Controllers")
local loaded: { [string]: any } = {}
for _, mod in Controllers:GetChildren() do
	if mod:IsA("ModuleScript") then
		loaded[mod.Name] = (require :: any)(mod)
	end
end
for _, c in loaded do
	if c.Init then
		c:Init(loaded)
	end
end
for _, c in loaded do
	if c.Start then
		task.spawn(c.Start, c)
	end
end
