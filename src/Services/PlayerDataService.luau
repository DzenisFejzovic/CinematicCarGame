local PlayerDataService = {}

local ProfileTemplate = {
	Coins = 0,
	Wins = 0,

	OwnedCars = { "Default" },
}

local ProfileService = require(script.Parent.Parent.Packages.ProfileService)

----- Private Variables -----

local Players = game:GetService("Players")

local ProfileStore = ProfileService.GetProfileStore("PlayerDataV1", ProfileTemplate)

local Profiles = {} -- [player] = profile
local Connections = {} -- [player] = {connection1, connection2, ...}

----- Private Functions -----

local function GiveCash(profile, amount)
	-- If "Coins" was not defined in the ProfileTemplate at game launch,
	--   you will have to perform the following:

	if profile.Data.Coins == nil then
		profile.Data.Coins = 0
	end

	-- Increment the "Coins" value:
	profile.Data.Coins = profile.Data.Coins + amount
end

local function GetData(player)
	local profile = Profiles[player]
	if profile then
		return profile.Data
	end
	return nil
end

local function SetupValueListener(player: Player, valueObject: Instance, dataKey: string)
	if not Connections[player] then
		Connections[player] = {}
	end

	local connection = valueObject.Changed:Connect(function(newValue)
		local data = GetData(player)
		if not data then
			return
		end

		-- Update the data when the value changes
		if data[dataKey] ~= newValue then
			data[dataKey] = newValue
		end
	end)

	table.insert(Connections[player], connection)
end

local function MakeLeaderstats(plr)
	local data = GetData(plr)
	if not data then
		return
	end

	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	leaderstats.Parent = plr

	local Coins = Instance.new("NumberValue")
	Coins.Name = "Coins"
	Coins.Parent = leaderstats
	Coins.Value = data.Coins

	-- Setup listener for Coins
	SetupValueListener(plr, Coins, "Coins")
end

local function MakePlayerstats(plr)
	local data = GetData(plr)
	if not data then
		return
	end

	local playerStats = Instance.new("Folder")
	playerStats.Name = "playerStats"
	playerStats.Parent = plr
end

local function DoSomethingWithALoadedProfile(player, profile)
	-- Initialize LogInTimes if it doesn't exist
	if profile.Data.LogInTimes == nil then
		profile.Data.LogInTimes = 0
	end

	profile.Data.LogInTimes = profile.Data.LogInTimes + 1

	-- Create leaderstats and playerstats after profile is loaded
	MakeLeaderstats(player)
	MakePlayerstats(player)
end


local function PlayerAdded(player)
	local profile = ProfileStore:LoadProfileAsync("Player_" .. player.UserId)
	if profile ~= nil then
		profile:AddUserId(player.UserId) -- GDPR compliance
		profile:Reconcile() -- Fill in missing variables from ProfileTemplate (optional)
		profile:ListenToRelease(function()
			Profiles[player] = nil
			-- The profile could've been loaded on another Roblox server:
			player:Kick()
		end)
		if player:IsDescendantOf(Players) == true then
			Profiles[player] = profile
			-- A profile has been successfully loaded:
			DoSomethingWithALoadedProfile(player, profile)
		else
			-- Player left before the profile loaded:
			profile:Release()
		end
	else
		-- The profile couldn't be loaded possibly due to other
		--   Roblox servers trying to load this profile at the same time:
		player:Kick()
	end
end

local function CleanupConnections(player)
	if Connections[player] then
		for _, connection in ipairs(Connections[player]) do
			connection:Disconnect()
		end
		Connections[player] = nil
	end
end

----- Public Functions -----

function PlayerDataService.Handler()
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(PlayerAdded, player)
	end

	Players.PlayerAdded:Connect(PlayerAdded)

	Players.PlayerRemoving:Connect(function(player)
		local profile = Profiles[player]
		if profile ~= nil then
			profile:Release()
		end
		-- Clean up connections when player leaves
		CleanupConnections(player)
	end)

	-- Connect the RemoteFunction
	local GetDataRemote = game.ReplicatedStorage.RemoteFunctions.GetData
	GetDataRemote.OnServerInvoke = function(player)
		return PlayerDataService.GetDataRemote(player)
	end
end

-- Expose GetData for external use if needed
function PlayerDataService.GetData(player)
	return GetData(player)
end

function PlayerDataService.GetDataRemote(player)
	local data = GetData(player)
	if data then
		return data
	else
		warn("No data found for player: " .. player.Name)
		return nil
	end
end

-- Expose GiveCash for external use
function PlayerDataService.GiveCash(player, amount)
	local profile = Profiles[player]
	if profile then
		GiveCash(profile, amount)
		-- Update the leaderstats value if it exists
		local leaderstats = player:FindFirstChild("leaderstats")
		if leaderstats then
			local coins = leaderstats:FindFirstChild("Coins")
			if coins then
				coins.Value = profile.Data.Coins
			end
		end
	end
end

-- Add a dino to the player's OwnedDinos table
function PlayerDataService.AddDino(player, dinoName)
	local profile = Profiles[player]
	if not profile then
		warn("No profile found for player: " .. player.Name)
		return false
	end

	-- Initialize OwnedDinos if it doesn't exist
	if profile.Data.OwnedDinos == nil then
		print("?")
		profile.Data.OwnedDinos = {}
	end

	-- Check if the dino is already owned
	if PlayerDataService.HasDino(player, dinoName) then
		warn("Player " .. player.Name .. " already owns: " .. dinoName)
		return false
	end

	print(profile.Data.OwnedDinos)

	-- Add the dino
	table.insert(profile.Data.OwnedDinos, dinoName)
	return true
end

-- Check if a player owns a specific dino
function PlayerDataService.HasDino(player, dinoName)
	local profile = Profiles[player]
	if not profile then
		warn("No profile found for player: " .. player.Name)
		return false
	end

	-- Initialize OwnedDinos if it doesn't exist
	if profile.Data.OwnedDinos == nil then
		profile.Data.OwnedDinos = {}
		return false
	end

	-- Check if the dino exists in the table
	for _, ownedDino in ipairs(profile.Data.OwnedDinos) do
		if ownedDino == dinoName then
			return true
		end
	end

	return false
end

-- Get all owned dinos for a player
function PlayerDataService.GetOwnedDinos(player)
	local profile = Profiles[player]
	if not profile then
		warn("No profile found for player: " .. player.Name)
		return {}
	end

	-- Initialize OwnedDinos if it doesn't exist
	if profile.Data.OwnedDinos == nil then
		profile.Data.OwnedDinos = {}
	end

	return profile.Data.OwnedDinos
end

-- Remove a dino from the player's OwnedDinos table
function PlayerDataService.RemoveDino(player, dinoName)
	local profile = Profiles[player]
	if not profile then
		warn("No profile found for player: " .. player.Name)
		return false
	end

	-- Initialize OwnedDinos if it doesn't exist
	if profile.Data.OwnedDinos == nil then
		profile.Data.OwnedDinos = {}
		return false
	end

	-- Find and remove the dino
	for i, ownedDino in ipairs(profile.Data.OwnedDinos) do
		if ownedDino == dinoName then
			table.remove(profile.Data.OwnedDinos, i)
			return true
		end
	end

	warn("Player " .. player.Name .. " does not own: " .. dinoName)
	return false
end

return PlayerDataService
