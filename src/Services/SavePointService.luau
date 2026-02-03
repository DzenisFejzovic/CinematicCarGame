local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SavePointService = {}

local SavepointEvent = ReplicatedStorage.RemoteEvents.SavePointService

function SavePointService.Listener()
	SavepointEvent.OnServerEvent:Connect(function(plr, argtable)
		if argtable["Action"] == "SetSavePoint" then
			print("?")
			if plr.playerStats.SavePointConsumable.Value ~= true then
				return
			end
			print("?2")
			plr.playerStats.SavePointConsumable.Value = false
			plr.playerStats.SavePoint.Value = plr.Character.HumanoidRootPart.Position
		elseif argtable["Action"] == "Buy" then
			-- if plr.leaderstats.Coins.Value >= 1000 then
			-- plr.leaderstats.Coins.Value -= 1000
			plr.playerStats.SavePointConsumable.Value = true
			-- end
		end
	end)
end

function SavePointService.Handler()
	print("just testin ")
	SavePointService.Listener()
end

return SavePointService
