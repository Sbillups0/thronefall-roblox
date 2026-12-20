--!strict
-- MonetizationService: Crystal developer products (ProcessReceipt, idempotent on PurchaseId) and PolicyService
-- gating. Players with ArePaidRandomItemsRestricted (or whose policy is unknown) can't buy Crystals and roll
-- with CrystalsFree only. Studio: products with ProductId 0 are mock-granted; DebugCommand tweaks currency/policy.
local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")
local MarketplaceService = game:GetService("MarketplaceService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local Shared = game:GetService("ReplicatedStorage").Shared
local Products = require(Shared.Config.Products) :: { [string]: any }
local Net = require(Shared.Net)
local RemoteGuard = require(script.Parent.Parent.Util.RemoteGuard)

local T = RemoteGuard.T

local HISTORY_MAX = 100 -- receipt ids kept for idempotency (Roblox retries recent receipts only)
local POLICY_RETRIES = 3

local MonetizationService = {}

local services: { [string]: any }
local notify: RemoteEvent
local restricted: { [Player]: boolean } = {}
local productKeyById: { [number]: string } = {}

function MonetizationService:Init(registry: { [string]: any })
	services = registry
end

function MonetizationService:Start()
	notify = Net.event("Notify")
	for key, p in Products do
		if p.ProductId ~= 0 then
			productKeyById[p.ProductId] = key
		end
	end
	MarketplaceService.ProcessReceipt = function(info)
		return self:_processReceipt(info)
	end
	RemoteGuard.on("PurchaseCrystals", { args = { T.keyOf(Products) }, rate = 1, burst = 2 }, function(p, key)
		self:_prompt(p, key)
	end)
	RemoteGuard.on(
		"DebugCommand",
		{ args = { T.string(16), T.optional(T.string(16)) }, rate = 2, burst = 4 },
		function(p, cmd, arg)
			self:_debug(p, cmd, arg)
		end
	)
	Players.PlayerAdded:Connect(function(p)
		self:_checkPolicy(p)
	end)
	Players.PlayerRemoving:Connect(function(p)
		restricted[p] = nil
	end)
	for _, p in Players:GetPlayers() do
		task.spawn(self._checkPolicy, self, p)
	end
end

-- Unknown policy counts as restricted (fail closed).
function MonetizationService:IsPaidRandomRestricted(player: Player): boolean
	return restricted[player] ~= false
end

function MonetizationService:_checkPolicy(player: Player)
	for attempt = 1, POLICY_RETRIES do
		local ok, info = pcall(PolicyService.GetPolicyInfoForPlayerAsync, PolicyService, player)
		if player.Parent ~= Players then
			return
		end
		if ok and type(info) == "table" then
			restricted[player] = info.ArePaidRandomItemsRestricted == true
			services.InventoryService:Push(player)
			return
		end
		warn(`[Monetization] policy lookup failed for {player.UserId} (attempt {attempt}): {info}`)
		task.wait(2 ^ attempt)
	end
end

function MonetizationService:_prompt(player: Player, key: string)
	if self:IsPaidRandomRestricted(player) then
		notify:FireClient(player, "Crystal purchases aren't available in your region.")
		return
	end
	local product = Products[key]
	if product.ProductId ~= 0 then
		MarketplaceService:PromptProductPurchase(player, product.ProductId)
	elseif RunService:IsStudio() then
		self:_grant(player, key, `MOCK-{HttpService:GenerateGUID(false)}`)
		notify:FireClient(player, `[Studio mock] +{product.Crystals} Crystals`)
	else
		notify:FireClient(player, "That product isn't set up yet.")
	end
end

-- Grants a product once per receipt id; the id and currency are written in the same synchronous update.
function MonetizationService:_grant(player: Player, key: string, receiptId: string): boolean
	local granted = services.DataService:Update(player, function(data: any)
		local history = data.PurchaseHistory
		if table.find(history, receiptId) then
			return true -- already granted (retry)
		end
		table.insert(history, receiptId)
		if #history > HISTORY_MAX then
			table.remove(history, 1)
		end
		data.Currencies.CrystalsPaid += Products[key].Crystals
		return true
	end)
	if granted then
		services.InventoryService:Push(player)
	end
	return granted == true
end

function MonetizationService:_processReceipt(info: any): Enum.ProductPurchaseDecision
	local key = productKeyById[info.ProductId]
	local player = Players:GetPlayerByUserId(info.PlayerId)
	if not key then
		warn(`[Monetization] receipt for unknown product {info.ProductId}`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	elseif not player or not self:_grant(player, key, info.PurchaseId) then
		return Enum.ProductPurchaseDecision.NotProcessedYet -- retried on next join / server
	end
	-- TODO(M5): only return PurchaseGranted after the profile save confirms.
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

-- Studio-only: crystals <n> (free), paid <n>, policy restricted|open.
function MonetizationService:_debug(player: Player, cmd: string, arg: string?)
	if not RunService:IsStudio() then
		RemoteGuard.reject(player, "DebugCommand", "not in Studio")
		return
	end
	local n = tonumber(arg)
	if cmd == "crystals" and n then
		services.EconomyService:GrantCurrency(player, "CrystalsFree", math.floor(n))
	elseif cmd == "paid" and n then
		services.EconomyService:GrantCurrency(player, "CrystalsPaid", math.floor(n))
	elseif cmd == "policy" and (arg == "restricted" or arg == "open") then
		restricted[player] = arg == "restricted"
		services.InventoryService:Push(player)
		notify:FireClient(player, `Paid random items: {arg}`)
	else
		notify:FireClient(player, "Usage: /crystals n | /paid n | /policy restricted|open")
	end
end

return MonetizationService
