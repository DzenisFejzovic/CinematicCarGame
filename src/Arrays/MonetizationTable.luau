local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Essentials = require(ReplicatedStorage.KiwiBird.Essentials)

local MonetizationTable = {
	-- Cash Purchases
	["3447804181"] = function(plr)
		plr.playerStats.SavePointConsumable.Value = true
	end,
	["3457687884"] = function(plr, PlayerDataService) --stB
		PlayerDataService.AddDino(plr, "Stable Blocky")
	end,
	["3457687885"] = function(plr, PlayerDataService) --juB
		PlayerDataService.AddDino(plr, "Jump Blocky")
	end,
	["3457687886"] = function(plr, PlayerDataService) --faB
		PlayerDataService.AddDino(plr, "Fast Blocky")
	end,

	-- ["3367512988"] = function(plr)
	-- 	plr.leaderstats.Cash.Value += 5000
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3367512986"] = function(plr)
	-- 	plr.leaderstats.Cash.Value += 10000
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3367512985"] = function(plr)
	-- 	plr.leaderstats.Cash.Value += 50000
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3367512979"] = function(plr)
	-- 	plr.leaderstats.Cash.Value += 100000
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3367512978"] = function(plr)
	-- 	plr.leaderstats.Cash.Value += 250000
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,

	-- Item Purchases
	-- ["3368181270"] = function(plr, inventoryService) -- NormalBlock
	-- 	inventoryService.AddInventoryItem(plr, "NormalBlock", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181275"] = function(plr, inventoryService) -- StarterFuel
	-- 	inventoryService.AddInventoryItem(plr, "StarterFuel", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181269"] = function(plr, inventoryService) -- Thruster
	-- 	inventoryService.AddInventoryItem(plr, "Thruster", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181267"] = function(plr, inventoryService) -- Wing
	-- 	inventoryService.AddInventoryItem(plr, "Wing", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181266"] = function(plr, inventoryService) -- simpleFuel
	-- 	inventoryService.AddInventoryItem(plr, "simpleFuel", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181264"] = function(plr, inventoryService) -- GlassBlock
	-- 	inventoryService.AddInventoryItem(plr, "GlassBlock", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181256"] = function(plr, inventoryService) -- SteelBlock
	-- 	inventoryService.AddInventoryItem(plr, "SteelBlock", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181254"] = function(plr, inventoryService) -- BetterThruster
	-- 	inventoryService.AddInventoryItem(plr, "BetterThruster", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181253"] = function(plr, inventoryService) -- BetterWing
	-- 	inventoryService.AddInventoryItem(plr, "BetterWing", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181252"] = function(plr, inventoryService) -- CarbonFiberBlock
	-- 	inventoryService.AddInventoryItem(plr, "CarbonFiberBlock", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181251"] = function(plr, inventoryService) -- GoodFuel
	-- 	inventoryService.AddInventoryItem(plr, "GoodFuel", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181250"] = function(plr, inventoryService) -- GreaterWing
	-- 	inventoryService.AddInventoryItem(plr, "GreaterWing", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181249"] = function(plr, inventoryService) -- BestWing
	-- 	inventoryService.AddInventoryItem(plr, "BestWing", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368181248"] = function(plr, inventoryService) -- BestThruster
	-- 	inventoryService.AddInventoryItem(plr, "BestThruster", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368191827"] = function(plr, inventoryService) -- bestFuel
	-- 	inventoryService.AddInventoryItem(plr, "bestFuel", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
	-- ["3368388193"] = function(plr, inventoryService) -- bestFuel
	-- 	inventoryService.AddInventoryItem(plr, "bestFuel", true)
	-- 	inventoryService.AddInventoryItem(plr, "BestThruster", true)
	-- 	inventoryService.AddInventoryItem(plr, "BestWing", true)
	-- 	Essentials.PlaySound(ReplicatedStorage.Assets.Sounds.InGameSounds.buy2, plr.Character.HumanoidRootPart)
	-- end,
}

return MonetizationTable
