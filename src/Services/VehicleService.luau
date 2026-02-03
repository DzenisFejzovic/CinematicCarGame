local VehicleService = {}

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local VehicleServiceEvent = ReplicatedStorage.RemoteEvents.VehicleService
local RunService = game:GetService("RunService")

local Essentials = require(ReplicatedStorage.KiwiBird.Essentials)
local PlayerDataService = require(script.Parent.PlayerDataService)
local VfxService = require(script.Parent.VfxService)

local VfxServiceEvent: RemoteEvent = ReplicatedStorage.RemoteEvents.VfxService

local PITCH_MIN = 0.8
local PITCH_MAX = 1.5

local engineSounds = {}
local nitroSounds = {}

-- Nitro State
local nitroActiveVehicles = {}
local nitroCooldowns = {}

local NitroConfig = {
	maxFuel = 100,
	fuelConsumptionRate = 25,
	fuelRegenRate = 5,
	cooldownTime = 2,
	minFuelToActivate = 15,
}

local playerConnections = {}
local playerCurrentSeat = {}

local PUSH_FORCE_MULTIPLIER = 50
local PUSH_UPWARD_FORCE = 0.15
local PUSH_DURATION = 0.3

local NITRO_FADE_IN_TIME = 0.1
local NITRO_FADE_OUT_TIME = 0.25
local NITRO_MAX_VOLUME = 1

local VEHICLE_FADE_DELAY = 3 -- Time before fade starts (after explosion)
local VEHICLE_FADE_TIME = 2 -- How long the fade takes

local function calculatePitchFromSpeed(speed, maxSpeed)
	local speedNormalized = speed / maxSpeed
	speedNormalized = math.clamp(speedNormalized, 0, 1)
	return PITCH_MIN + (PITCH_MAX - PITCH_MIN) * speedNormalized
end

local function getEngineSoundId(seat)
	local vehicleName = seat.Parent.Name
	local soundAsset = ReplicatedStorage.Assets.Sounds.Cars:FindFirstChild(vehicleName)

	if soundAsset and soundAsset:IsA("Sound") then
		return soundAsset.SoundId
	else
		warn("No engine sound found for vehicle: " .. vehicleName)
		return nil
	end
end

local function createEngineSound(seat)
	if engineSounds[seat] then
		return engineSounds[seat]
	end

	local soundId = getEngineSoundId(seat)
	if not soundId then
		return nil
	end

	local sound = Instance.new("Sound")
	sound.Name = "EngineSound"
	sound.SoundId = soundId
	sound.Looped = true
	sound.Volume = 0.3
	sound.RollOffMode = Enum.RollOffMode.Linear
	sound.RollOffMinDistance = 10
	sound.RollOffMaxDistance = 100
	sound.PlaybackSpeed = PITCH_MIN
	sound.Parent = seat

	engineSounds[seat] = sound
	return sound
end

local function destroyEngineSound(seat)
	if engineSounds[seat] then
		engineSounds[seat]:Destroy()
		engineSounds[seat] = nil
	end
end

local function fadeInSound(sound, targetVolume, fadeTime)
	if not sound then
		return
	end

	sound.Volume = 0
	sound:Play()

	local tweenInfo = TweenInfo.new(fadeTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local tween = TweenService:Create(sound, tweenInfo, { Volume = targetVolume })
	tween:Play()

	return tween
end

local function fadeOutSound(sound, fadeTime, destroyAfter)
	if not sound then
		return
	end

	local tweenInfo = TweenInfo.new(fadeTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local tween = TweenService:Create(sound, tweenInfo, { Volume = 0 })
	tween:Play()

	if destroyAfter then
		tween.Completed:Connect(function()
			if sound and sound.Parent then
				sound:Destroy()
			end
		end)
	end

	return tween
end

local function createNitroSound(vehicle)
	local mainPart = vehicle:FindFirstChild("Main")
	if not mainPart then
		return nil
	end

	if nitroSounds[vehicle] then
		nitroSounds[vehicle]:Destroy()
		nitroSounds[vehicle] = nil
	end

	local nitroAsset = ReplicatedStorage.Assets.Sounds.Nitro
	if not nitroAsset then
		warn("No nitro sound found in Assets.Sounds")
		return nil
	end

	local sound = nitroAsset:Clone()
	sound.Name = "NitroSound"
	sound.Looped = true
	sound.Volume = 0

	local pitchVariation = 0.1
	sound.PlaybackSpeed = 1 + (math.random() * 2 - 1) * pitchVariation

	sound.Parent = mainPart
	nitroSounds[vehicle] = sound

	fadeInSound(sound, NITRO_MAX_VOLUME, NITRO_FADE_IN_TIME)

	return sound
end

local function destroyNitroSound(vehicle)
	local sound = nitroSounds[vehicle]
	if sound and sound.Parent then
		fadeOutSound(sound, NITRO_FADE_OUT_TIME, true)
		nitroSounds[vehicle] = nil
	end
end

-- ═══════════════════════════════════════════════════════════════════════════
-- VEHICLE FADE OUT AND DESTROY
-- ═══════════════════════════════════════════════════════════════════════════

local function fadeOutAndDestroyVehicle(vehicle)
	if not vehicle or not vehicle.Parent then
		return
	end

	local tweenInfo = TweenInfo.new(VEHICLE_FADE_TIME, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	local tweensCompleted = 0
	local totalTweens = 0

	-- Count and fade all BaseParts
	for _, descendant in ipairs(vehicle:GetDescendants()) do
		if descendant:IsA("BasePart") then
			totalTweens = totalTweens + 1

			pcall(function()
				local fadeTween = TweenService:Create(descendant, tweenInfo, {
					Transparency = 1,
				})
				fadeTween:Play()

				fadeTween.Completed:Connect(function()
					tweensCompleted = tweensCompleted + 1

					-- When all tweens are done, destroy the vehicle
					if tweensCompleted >= totalTweens then
						if vehicle and vehicle.Parent then
							vehicle:Destroy()
						end
					end
				end)
			end)
		end

		-- Also fade out any decals or textures
		if descendant:IsA("Decal") or descendant:IsA("Texture") then
			pcall(function()
				local fadeTween = TweenService:Create(descendant, tweenInfo, {
					Transparency = 1,
				})
				fadeTween:Play()
			end)
		end
	end

	-- Fallback: If no parts found or something goes wrong, destroy after fade time
	if totalTweens == 0 then
		task.delay(VEHICLE_FADE_TIME, function()
			if vehicle and vehicle.Parent then
				vehicle:Destroy()
			end
		end)
	end
end

-- ═══════════════════════════════════════════════════════════════════════════
-- VEHICLE DEATH HANDLER
-- ═══════════════════════════════════════════════════════════════════════════

local function handleVehicleDeath(seat)
	if not seat then
		warn("[DEATH HANDLER] Seat is nil!")
		return
	end

	if not seat.Parent then
		warn("[DEATH HANDLER] Seat parent is nil!")
		return
	end

	local vehicle = seat.Parent

	-- Skip death effects if vehicle was destroyed due to round ending
	if vehicle:GetAttribute("roundEnded") then
		print("[DEATH HANDLER] Skipping death effects - round ended cleanup")
		return
	end

	if vehicle:GetAttribute("destroyed") then
		return
	end

	vehicle:SetAttribute("destroyed", true)

	VfxServiceEvent:FireAllClients("Explosion", "", { pos = seat.Position })

	destroyEngineSound(seat)
	destroyNitroSound(vehicle)

	local tireMark1 = vehicle:FindFirstChild("TireMark1")
	local tireMark2 = vehicle:FindFirstChild("TireMark2")
	if tireMark1 and tireMark1:FindFirstChild("Trail") then
		tireMark1.Trail.Enabled = false
	end
	if tireMark2 and tireMark2:FindFirstChild("Trail") then
		tireMark2.Trail.Enabled = false
	end

	-- Find ALL wheels
	local wheelsFound = {}

	for _, descendant in ipairs(vehicle:GetDescendants()) do
		local lowerName = string.lower(descendant.Name)
		if string.find(lowerName, "wheel") and descendant:IsA("BasePart") then
			table.insert(wheelsFound, descendant)
		end
	end

	-- Process each wheel
	for _, wheel in ipairs(wheelsFound) do
		-- Break constraints in wheel
		for _, constraint in ipairs(wheel:GetChildren()) do
			if constraint:IsA("Constraint") or constraint:IsA("WeldConstraint") or constraint:IsA("Weld") then
				constraint:Destroy()
			end
		end

		-- Break constraints in Constraints folder
		local constraints = vehicle:FindFirstChild("Constraints")
		if constraints then
			for _, constraint in ipairs(constraints:GetChildren()) do
				if constraint:IsA("Constraint") then
					pcall(function()
						local attachment0 = constraint.Attachment0
						local attachment1 = constraint.Attachment1

						if
							attachment0 and attachment0.Parent == wheel
							or attachment1 and attachment1.Parent == wheel
						then
							constraint:Destroy()
						end
					end)
				end
			end
		end

		wheel.Anchored = false
		wheel.CanCollide = true

		local randomForce = Vector3.new(math.random(-100, 100), math.random(50, 150), math.random(-100, 100))
		pcall(function()
			wheel:ApplyImpulse(randomForce * wheel.Mass)
		end)

		local randomTorque = Vector3.new(math.random(-50, 50), math.random(-50, 50), math.random(-50, 50))
		pcall(function()
			wheel:ApplyAngularImpulse(randomTorque * wheel.Mass)
		end)

		task.delay(5, function()
			if wheel and wheel.Parent then
				wheel:Destroy()
			end
		end)
	end

	-- Turn all parts black
	local partsChanged = 0
	for _, descendant in ipairs(vehicle:GetDescendants()) do
		if descendant:IsA("BasePart") then
			partsChanged = partsChanged + 1

			local tweenInfo = TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			pcall(function()
				local colorTween = TweenService:Create(descendant, tweenInfo, {
					Color = Color3.new(0.05, 0.05, 0.05),
				})
				colorTween:Play()
			end)
		end

		if descendant:IsA("Light") then
			descendant.Enabled = false
		end

		if descendant:IsA("ParticleEmitter") then
			descendant.Enabled = false
		end
	end

	seat.Disabled = true

	-- ═══════════════════════════════════════════════════════════════════════════
	-- FADE OUT AND DELETE VEHICLE AFTER DELAY
	-- ═══════════════════════════════════════════════════════════════════════════
	task.delay(VEHICLE_FADE_DELAY, function()
		if vehicle and vehicle.Parent then
			fadeOutAndDestroyVehicle(vehicle)
		end
	end)
end

-- ═══════════════════════════════════════════════════════════════════════════
-- PLAYER-BASED VEHICLE TRACKING - REMEMBERS SEAT
-- ═══════════════════════════════════════════════════════════════════════════

local function cleanupPlayer(player)
	if playerConnections[player] then
		for _, connection in pairs(playerConnections[player]) do
			if typeof(connection) == "RBXScriptConnection" then
				connection:Disconnect()
			end
		end
		playerConnections[player] = nil
	end
	playerCurrentSeat[player] = nil
end

local function setupPlayer(player)
	cleanupPlayer(player)

	playerConnections[player] = {}

	local function onCharacterAdded(character)
		local humanoid = character:WaitForChild("Humanoid", 10)
		if not humanoid then
			return
		end

		-- Track when player enters/exits seats
		playerConnections[player].seatChanged = humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
			local seatPart = humanoid.SeatPart

			if seatPart and seatPart:IsA("VehicleSeat") then
				-- Player entered a VehicleSeat - REMEMBER IT
				playerCurrentSeat[player] = seatPart
			else
				-- Player exited seat - but DON'T clear it immediately!
				-- We'll clear it after a short delay so the Died event can still use it
				task.delay(0.5, function()
					-- Only clear if they haven't entered a new seat
					if humanoid.SeatPart == nil then
						playerCurrentSeat[player] = nil
					end
				end)
			end
		end)

		-- Check if already in a seat
		if humanoid.SeatPart and humanoid.SeatPart:IsA("VehicleSeat") then
			playerCurrentSeat[player] = humanoid.SeatPart
		end

		-- Connect to death - USE THE REMEMBERED SEAT
		playerConnections[player].died = humanoid.Died:Connect(function()
			-- Use the REMEMBERED seat, not humanoid.SeatPart (which is nil now)
			local rememberedSeat = playerCurrentSeat[player]

			if rememberedSeat and rememberedSeat.Parent then
				handleVehicleDeath(rememberedSeat)
			end

			-- Clear the seat after handling death
			playerCurrentSeat[player] = nil
		end)
	end

	if player.Character then
		onCharacterAdded(player.Character)
	end

	playerConnections[player].characterAdded = player.CharacterAdded:Connect(function(character)
		-- Clear seat when respawning
		playerCurrentSeat[player] = nil
		onCharacterAdded(character)
	end)
end

local function initializePlayerTracking()
	for _, player in ipairs(Players:GetPlayers()) do
		setupPlayer(player)
	end

	Players.PlayerAdded:Connect(setupPlayer)

	Players.PlayerRemoving:Connect(cleanupPlayer)
end

-- ═══════════════════════════════════════════════════════════════════════════
-- NITRO SYSTEM LOOP
-- ═══════════════════════════════════════════════════════════════════════════

RunService.Heartbeat:Connect(function(dt)
	-- Process ONE list of all vehicles? Or iterate players?
	-- Iterating all vehicles might be better if we track them in a table.
	-- For now let's find all vehicles or track them when they report in.
	-- Better: Track vehicles that have interacted with nitro system or just all vehicle seats.

	-- We can iterate through Players to find their seats.
	for _, player in ipairs(Players:GetPlayers()) do
		local seat = playerCurrentSeat[player]
		if seat and seat.Parent then
			-- Initialize Fuel Attribute if missing
			local currentFuel = seat.Parent:GetAttribute("nitro")
			if not currentFuel then
				currentFuel = NitroConfig.maxFuel
				seat.Parent:SetAttribute("nitro", currentFuel)
			end

			local isNitroOn = seat:GetAttribute("NitroActive") == true

			if isNitroOn then
				-- CONSUME
				local newFuel = currentFuel - (NitroConfig.fuelConsumptionRate * dt)

				if newFuel <= 0 then
					newFuel = 0
					-- Depleted
					seat:SetAttribute("NitroActive", false)
					seat.Parent:SetAttribute("nitro", 0)

					-- Trigger Cooldown
					seat:SetAttribute("NitroCooldown", true)
					task.delay(NitroConfig.cooldownTime, function()
						if seat and seat.Parent then
							seat:SetAttribute("NitroCooldown", false)
						end
					end)

					-- Notify client to turn off effects?
					-- Client receives AttributeChanged signal, so it should react locally.
					-- But we also have NitroEffect event... let's keep using it for specific FX if needed,
					-- OR rely on the attribute change for everything.
					-- To ensure sync, we can fire the event too.
					VehicleServiceEvent:FireClient(player, {
						["Action"] = "ForceNitroOff", -- New action for client to handle
					})
					-- Also turn off FX for everyone else
					local vehicle = seat.Parent
					destroyNitroSound(vehicle)
					for _, v in vehicle.ParticleHolder:GetDescendants() do
						if v:IsA("ParticleEmitter") then
							v.Enabled = false
						end
					end
				else
					seat.Parent:SetAttribute("nitro", newFuel)
				end
			else
				-- REGEN
				if not seat:GetAttribute("NitroCooldown") then
					if currentFuel < NitroConfig.maxFuel then
						local newFuel = math.min(currentFuel + (NitroConfig.fuelRegenRate * dt), NitroConfig.maxFuel)
						seat.Parent:SetAttribute("nitro", newFuel)
					end
				end
			end
		end
	end
end)

-- Apply push force to a vehicle
local function applyVehiclePush(hitVehicle, pushDirection, power, player, hitboxPosition, maxPower)
	if not hitVehicle or not hitVehicle:IsA("Model") then
		return
	end

	local hitMainPart = hitVehicle:FindFirstChild("Main") or hitVehicle.PrimaryPart
	if not hitMainPart then
		return
	end

	local pushForce = pushDirection.Unit * power * PUSH_FORCE_MULTIPLIER
	pushForce = pushForce + Vector3.new(0, power * PUSH_UPWARD_FORCE * PUSH_FORCE_MULTIPLIER, 0)

	local existingBV = hitMainPart:FindFirstChild("PushForce")
	if existingBV then
		existingBV:Destroy()
	end

	local bodyVelocity = Instance.new("BodyVelocity")
	bodyVelocity.Name = "PushForce"
	bodyVelocity.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
	bodyVelocity.Velocity = hitMainPart.AssemblyLinearVelocity + pushForce
	bodyVelocity.Parent = hitMainPart

	-- ═══════════════════════════════════════════════════════════════════════════
	-- UNWELD MECHANIC
	-- ═══════════════════════════════════════════════════════════════════════════
	if hitboxPosition and maxPower then
		local numToUnweld = 0
		local isHighPower = power >= (maxPower * 0.85) -- Slightly more lenient threshold

		if isHighPower then
			numToUnweld = 5
		else
			numToUnweld = math.random(2, 3)
		end

		print(
			string.format(
				"[UNWELD] Power: %.1f / %.1f (High: %s) -> Target: %d",
				power,
				maxPower,
				tostring(isHighPower),
				numToUnweld
			)
		)

		local candidates = {}
		for _, descendant in ipairs(hitVehicle:GetDescendants()) do
			if descendant:IsA("BasePart") then
				local dist = (descendant.Position - hitboxPosition).Magnitude
				-- Increased radius to 15 to account for server latency at high speeds
				if dist <= 15 and descendant.Transparency < 1 and descendant.Parent.Name ~= "Chassis" then
					table.insert(candidates, descendant)
				end
			end
		end

		print(string.format("[UNWELD] Found %d candidate parts near impact", #candidates))

		-- Shuffle candidates
		for i = #candidates, 2, -1 do
			local j = math.random(i)
			candidates[i], candidates[j] = candidates[j], candidates[i]
		end

		local count = 0
		for _, part in ipairs(candidates) do
			if count >= numToUnweld then
				break
			end

			-- Find weld for this specific part
			local foundWeld = false
			for _, v in ipairs(hitVehicle:GetDescendants()) do
				if v:IsA("WeldConstraint") then
					if v.Part0 == part or v.Part1 == part then
						v:Destroy()
						foundWeld = true
					end
				end
			end

			if foundWeld then
				part.CanCollide = true
				part.Anchored = false
				count = count + 1
			end
		end

		print(string.format("[UNWELD] Successfully unwelded %d parts", count))
	end

	if Players:FindFirstChild(hitVehicle:GetAttribute("owner")) then
		local ownerPlayer = Players:FindFirstChild(hitVehicle:GetAttribute("owner"))

		ownerPlayer.Values.HitBy.Value = player.Name
	end

	task.delay(PUSH_DURATION, function()
		if bodyVelocity and bodyVelocity.Parent then
			bodyVelocity:Destroy()
		end
	end)
end

function VehicleService.Listener()
	VehicleServiceEvent.OnServerEvent:Connect(function(player, argtable)
		if argtable["Action"] == "TireMark" then
			argtable["Seat"].Parent.TireMark1.Trail.Enabled = argtable["Enabled"]
			argtable["Seat"].Parent.TireMark2.Trail.Enabled = argtable["Enabled"]

			if argtable["Enabled"] == true then
				Essentials.PlaySoundLoopRandomSpeed(ReplicatedStorage.Assets.Sounds.TireSkid, argtable["Seat"], 2)
			else
				for _, child in ipairs(argtable["Seat"]:GetChildren()) do
					if
						child:IsA("Sound")
						and child.Name ~= "EngineSound"
						and child.Name ~= "Land"
						and child.Name ~= "NitroSound"
					then
						child:Destroy()
					end
				end
			end
		elseif argtable["Action"] == "EngineSound" then
			local seat = argtable["Seat"]

			if argtable["Enabled"] then
				local sound = createEngineSound(seat)
				if sound then
					local speed = argtable["Speed"] or 0
					local maxSpeed = argtable["MaxSpeed"] or 50
					sound.PlaybackSpeed = calculatePitchFromSpeed(speed, maxSpeed)
					sound:Play()
				end
			else
				destroyEngineSound(seat)
			end
		elseif argtable["Action"] == "UpdateSpeed" then
			local seat = argtable["Seat"]
			local speed = argtable["Speed"]
			local maxSpeed = argtable["MaxSpeed"] or 50

			if engineSounds[seat] then
				engineSounds[seat].PlaybackSpeed = calculatePitchFromSpeed(speed, maxSpeed)
			end
		elseif argtable["Action"] == "Fall" then
			local seat = argtable["Seat"]
			Essentials.PlaySoundRandomSpeed(ReplicatedStorage.Assets.Sounds:FindFirstChild("Land"), seat, 4)
		elseif argtable["Action"] == "VehiclePush" then
			local hitVehicle = argtable["HitVehicle"]
			local pushDirection = argtable["PushDirection"]
			local power = argtable["Power"]
			local hitboxPosition = argtable["HitboxPosition"]
			local maxPower = argtable["MaxPower"]

			if hitVehicle and pushDirection and power then
				if hitVehicle:GetAttribute("vehicle") == true then
					applyVehiclePush(hitVehicle, pushDirection, power, player, hitboxPosition, maxPower)

					local hitSeat = hitVehicle:FindFirstChildWhichIsA("VehicleSeat")
					if hitSeat then
						if argtable["OurVelocity"] >= 0 then
							if argtable["OurVelocity"] <= 30 then
								local random =
									math.random(1, #ReplicatedStorage.Assets.Sounds.Crash.Light:GetChildren())
								local sound = ReplicatedStorage.Assets.Sounds.Crash.Light:GetChildren()[random]
								Essentials.PlaySoundRandomSpeed(sound, hitVehicle.Main, 2)
							else
								local random = math.random(1, #ReplicatedStorage.Assets.Sounds.Crash.Hard:GetChildren())
								local sound = ReplicatedStorage.Assets.Sounds.Crash.Hard:GetChildren()[random]
								Essentials.PlaySoundRandomSpeed(sound, hitVehicle.Main, 2)
							end
						elseif argtable["OurVelocity"] <= 0 then
							if argtable["OurVelocity"] >= -30 then
								local random =
									math.random(1, #ReplicatedStorage.Assets.Sounds.Crash.Light:GetChildren())
								local sound = ReplicatedStorage.Assets.Sounds.Crash.Light:GetChildren()[random]
								Essentials.PlaySoundRandomSpeed(sound, hitVehicle.Main, 2)
							else
								local random = math.random(1, #ReplicatedStorage.Assets.Sounds.Crash.Hard:GetChildren())
								local sound = ReplicatedStorage.Assets.Sounds.Crash.Hard:GetChildren()[random]
								Essentials.PlaySoundRandomSpeed(sound, hitVehicle.Main, 2)
							end
						end
					end
				end
			end
		elseif argtable["Action"] == "SetNitroActive" then
			local seat = argtable["Seat"]
			local enabled = argtable["Enabled"]

			if not seat or not seat.Parent then
				return
			end

			-- Validation
			if enabled then
				if seat:GetAttribute("NitroCooldown") then
					return
				end
				local fuel = seat.Parent:GetAttribute("nitro") or NitroConfig.maxFuel
				if fuel < NitroConfig.minFuelToActivate then
					return
				end

				seat:SetAttribute("NitroActive", true)

				-- Visually enable nitro for everyone
				-- (Reuse existing logic or copy it here)
				local vehicle = seat.Parent
				for _, v in vehicle.ParticleHolder:GetDescendants() do
					if v:IsA("ParticleEmitter") then
						v.Enabled = true
					end
				end
				createNitroSound(vehicle)
			else
				seat:SetAttribute("NitroActive", false)

				-- Visually disable nitro for everyone
				local vehicle = seat.Parent
				destroyNitroSound(vehicle)
				for _, v in vehicle.ParticleHolder:GetDescendants() do
					if v:IsA("ParticleEmitter") then
						v.Enabled = false
					end
				end
			end
		end
	end)
end

function VehicleService.Handler()
	VehicleService.Listener()
	initializePlayerTracking()
end

return VehicleService
