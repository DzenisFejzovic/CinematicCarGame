local CharacterService = {}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

function CharacterService.PlayerValues(plr)
	local ValueHolder = Instance.new("Folder")
	ValueHolder.Name = "Values"
	ValueHolder.Parent = plr

	-----

	local HitBy = Instance.new("StringValue")
	HitBy.Name = "HitBy"
	HitBy.Parent = ValueHolder
	HitBy.Value = ""

	local Car = Instance.new("StringValue")
	Car.Name = "Car"
	Car.Parent = ValueHolder
	Car.Value = ""
end

function CharacterService.Handler()
	Players.PlayerAdded:Connect(function(plr)
		CharacterService.PlayerValues(plr)

		plr.CharacterAdded:Connect(function(char)
			print("char added: ", plr.Name)
		end)
	end)
end

return CharacterService
