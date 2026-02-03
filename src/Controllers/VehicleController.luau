local VehicleController = {}
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Essentials = require(ReplicatedStorage.KiwiBird.Essentials)
local AnimationController = require(script.Parent.AnimationController)

-- Reference to RoundController (will be required lazily to avoid circular dependency)
local RoundController = nil

local plr = Players.LocalPlayer
local camera = workspace.CurrentCamera

local VehicleServiceEvent = ReplicatedStorage.RemoteEvents.VehicleService

local currentSeat = nil
local Connections = {}
local velocityState = {}
local isBraking = {}
local isDrifting = {}
local wheelRadiusCache = {} -- Cache for wheel radius

-- Ground impact detection state
local wasAirborne = {}
local previousYVelocity = {}
local AIRBORNE_THRESHOLD = 5
local LANDING_VELOCITY_THRESHOLD = -10
local GROUNDED_VELOCITY_THRESHOLD = 2

-- Flip detection state
local isFlipped = {}
local flipCorrectionActive = {}
local flipStartTime = {}
local FLIP_ANGLE_THRESHOLD = 65
local FLIP_CONFIRMATION_TIME = 2.5
local FLIP_CHECK_INTERVAL = 0.5
local lastFlipCheck = {}

-- Hitbox collision connections
local hitboxConnections = {}

-- Cleanup guard to prevent infinite cleanup loops
local cleanupInProgress = {}

-- Nitro boost state
local isNitroActive = {}
local nitroConnections = {}
local originalMaxSpeed = {}

-- Nitro Configuration
local NitroConfig = {
	maxFuel = 100,
	fuelConsumptionRate = 25,
	fuelRegenRate = 10,
	cooldownTime = 2,
	minFuelToActivate = 15,

	groundSpeedMultiplier = 1.5,
	groundAccelerationBoost = 2.6,

	airForwardForce = 300000,
	airUpwardForce = 50000,

	-- [NEW] Linear Air Rotation Settings
	-- "Linear" means it stops when you stop pressing, and starts immediately.
	airTurnSpeed = 3.5, -- Max Rotation Speed (Higher = spins faster)
	airTurnResponsiveness = 120, -- Snappiness (Higher = stops/starts faster, rigid feel)

	fovBoost = 15,
	shakeMultiplier = 3,

	-- Smoothing
	boostTransitionTime = 0.3,
}

-- Camera Effects Configuration
local CameraEffects = {
	baseFOV = 70,
	maxFOV = 85,
	fovSmoothness = 8,

	baseShakeIntensity = 0,
	maxShakeIntensity = 0.05,
	shakeFrequency = 25,
	landingShakeIntensity = 1,
	landingShakeDuration = 0.5,
	driftShakeMultiplier = 2,

	baseOffset = Vector3.new(0, 0, 0),
	maxAccelerationOffset = Vector3.new(0, -0.3, 0.8),
	maxBrakingOffset = Vector3.new(0, 0.1, -0.5),
	maxFallingOffset = Vector3.new(0, 1.2, 0),
	maxLateralOffset = 0.4,
	offsetSmoothness = 6,
	previousSpeed = 0,

	currentFOV = 70,
	currentOffset = Vector3.new(0, 0, 0),
	currentShake = Vector3.new(0, 0, 0),
	landingShakeTimer = 0,
	shakeTime = 0,
}

-- Utility function for smooth interpolation
local function lerp(a, b, t)
	return a + (b - a) * t
end

local function lerpVector3(a, b, t)
	return Vector3.new(lerp(a.X, b.X, t), lerp(a.Y, b.Y, t), lerp(a.Z, b.Z, t))
end

-- Get wheel radius from vehicle
local function getWheelRadius(seat)
	-- Check if already cached
	if wheelRadiusCache[seat] then
		return wheelRadiusCache[seat]
	end

	-- Try to get from attribute first (allows per-vehicle customization)
	local attributeRadius = seat.Parent:GetAttribute("WheelRadius")
	if attributeRadius then
		wheelRadiusCache[seat] = attributeRadius
		return attributeRadius
	end

	-- Calculate from wheel part
	local wheelBL = seat.Parent:FindFirstChild("wheelBL")
	if wheelBL then
		-- Adjust based on your wheel orientation
		-- For cylinder wheels lying on their side, usually Size.Y / 2
		-- For sphere wheels, Size.X / 2
		local radius = wheelBL.Size.Y / 2
		wheelRadiusCache[seat] = radius
		print("Wheel radius calculated:", radius)
		return radius
	end

	-- Default fallback
	wheelRadiusCache[seat] = 1
	return 1
end

-- Generate perlin-like noise for smooth screen shake
local function getShakeOffset(time, intensity)
	local x = math.sin(time * CameraEffects.shakeFrequency) * math.cos(time * CameraEffects.shakeFrequency * 0.7)
	local y = math.cos(time * CameraEffects.shakeFrequency * 1.3) * math.sin(time * CameraEffects.shakeFrequency * 0.5)
	local z = math.sin(time * CameraEffects.shakeFrequency * 0.9) * math.cos(time * CameraEffects.shakeFrequency * 1.1)

	return Vector3.new(x, y, z) * intensity
end

-- Check if a hit part belongs to a vehicle
local function isVehicle(hitPart)
	if not hitPart then
		return false
	end
	local model = hitPart.Parent
	if model and model:IsA("Model") and model:GetAttribute("vehicle") == true then
		return true
	elseif hitPart.Parent.Parent:GetAttribute("vehicle") then
		return true
	end
	return false
end

-- Get the vehicle seat from a hit part
local function getVehicleSeat(hitPart)
	local model = hitPart.Parent
	if model then
		return model:FindFirstChildWhichIsA("VehicleSeat")
	end
	return nil
end

-- Calculate current power based on velocity and max speed
local function calculatePower(seat, currentVelocity)
	local maxPower = seat.Parent:GetAttribute("power") or 100
	local maxSpeed = originalMaxSpeed[seat] or seat.MaxSpeed
	local speedRatio = math.abs(currentVelocity) / maxSpeed
	return maxPower * math.clamp(speedRatio, 0, 1)
end

-- Check if vehicle is grounded (for nitro system)
local function isVehicleGrounded(seat)
	-- Safety check
	if not seat or not seat.Parent then
		return false
	end

	local TireMark1 = seat.Parent:FindFirstChild("TireMark1")
	local TireMark2 = seat.Parent:FindFirstChild("TireMark2")

	if not TireMark1 or not TireMark2 then
		return false
	end

	local ray1 = Essentials.FireRaycast(TireMark1.Fire1.WorldPosition, Vector3.new(0, -5, 0), { seat.Parent })
	local ray2 = Essentials.FireRaycast(TireMark1.Fire2.WorldPosition, Vector3.new(0, -5, 0), { seat.Parent })
	local ray3 = Essentials.FireRaycast(TireMark2.Fire1.WorldPosition, Vector3.new(0, -5, 0), { seat.Parent })
	local ray4 = Essentials.FireRaycast(TireMark2.Fire2.WorldPosition, Vector3.new(0, -5, 0), { seat.Parent })

	return ray1["hit"] and ray2["hit"] and ray3["hit"] and ray4["hit"]
end

-- Apply air boost forces (Nitro)
local function applyAirBoost(seat, dt)
	if not seat or not seat.Parent then
		return
	end

	local mainPart = seat.Parent:FindFirstChild("Main") or seat.Parent.PrimaryPart or seat
	if not mainPart then
		return
	end

	local lookVector = mainPart.CFrame.LookVector
	local horizontalLook = Vector3.new(lookVector.X, 0, lookVector.Z).Unit

	local forwardForce = -horizontalLook * NitroConfig.airForwardForce * dt
	local upwardForce = Vector3.new(0, NitroConfig.airUpwardForce * dt, 0)

	mainPart:ApplyImpulse(forwardForce + upwardForce)
end

-- [NEW] LINEAR Air Rotation Logic
-- This calculates target velocity vs current velocity to make it snappy
local function applyAirRotation(seat, dt)
	if not seat or not seat.Parent then
		return
	end

	local mainPart = seat.Parent:FindFirstChild("Main") or seat.Parent.PrimaryPart or seat
	if not mainPart then
		return
	end

	-- 1. Determine Desired Speed
	-- If Steer is 0, Target is 0 (this creates the braking effect)
	-- Negative sign because SteerFloat +1 is usually Left/Right depending on axis, usually needs flip for Yaw
	local targetYVelocity = -seat.SteerFloat * NitroConfig.airTurnSpeed

	-- 2. Get Current Rotational Speed (Local Space)
	-- We convert world angular velocity to object space to isolate the Y-yaw
	local currentRotVelocity = mainPart.CFrame:VectorToObjectSpace(mainPart.AssemblyAngularVelocity)

	-- 3. Calculate Difference
	local diffY = targetYVelocity - currentRotVelocity.Y

	-- 4. Apply Correction Impulse
	-- "stiffness" determines how fast we bridge the gap.
	-- We multiply by Mass so heavy cars turn just as fast as light cars.
	local stiffness = NitroConfig.airTurnResponsiveness * mainPart.AssemblyMass * dt

	local torqueImpulse = Vector3.new(0, diffY * stiffness, 0)

	-- Convert back to world space to apply
	local worldImpulse = mainPart.CFrame:VectorToWorldSpace(torqueImpulse)
	mainPart:ApplyAngularImpulse(worldImpulse)
end

-- Cleanup all states for a seat
local function cleanupSeatStates(seat)
	if not seat then
		return
	end

	velocityState[seat] = nil
	isBraking[seat] = nil
	isDrifting[seat] = nil
	wasAirborne[seat] = nil
	previousYVelocity[seat] = nil
	isFlipped[seat] = nil
	flipCorrectionActive[seat] = nil
	flipStartTime[seat] = nil
	lastFlipCheck[seat] = nil
	isNitroActive[seat] = nil
	if nitroConnections[seat] then
		nitroConnections[seat]:Disconnect()
		nitroConnections[seat] = nil
	end
	originalMaxSpeed[seat] = nil
	wheelRadiusCache[seat] = nil
end

-- Setup hitbox collision detection
function VehicleController.SetupHitboxDetection(seat)
	if not seat or not seat.Parent then
		return
	end

	local vehicleModel = seat.Parent
	local forwardHitbox = vehicleModel:WaitForChild("ForwardHitbox", 2)
	local backHitbox = vehicleModel:WaitForChild("BackHitbox", 2)

	local hitDebounce = {}
	local DEBOUNCE_TIME = 0.5

	local function handleHit(hitPart, direction)
		if not hitPart then
			return
		end
		if not seat or not seat.Parent then
			return
		end
		if hitPart:IsDescendantOf(vehicleModel) then
			return
		end

		if isVehicle(hitPart) then
			local hitModel = hitPart.Parent
			if hitPart.Parent:GetAttribute("Vehicle") == true then
				hitModel = hitPart.Parent
			else
				hitModel = hitPart.Parent.Parent
			end
			local hitModelName = hitModel.Name

			if hitDebounce[hitModelName] and tick() - hitDebounce[hitModelName] < DEBOUNCE_TIME then
				return
			end
			hitDebounce[hitModelName] = tick()

			local currentVelocity = velocityState[seat] or 0
			local power = calculatePower(seat, currentVelocity)
			local hitSeat = getVehicleSeat(hitPart)

			local mainPart = seat.Parent:FindFirstChild("Main") or seat.Parent.PrimaryPart or seat
			if not mainPart then
				return
			end

			local pushDirection

			if direction == "FORWARD" then
				pushDirection = -mainPart.CFrame.LookVector
			else
				pushDirection = mainPart.CFrame.LookVector
			end

			local hitbox = (direction == "FORWARD" and forwardHitbox) or backHitbox

			VehicleServiceEvent:FireServer({
				["Action"] = "VehiclePush",
				["HitVehicle"] = hitModel,
				["PushDirection"] = pushDirection,
				["Power"] = power,
				["MaxPower"] = seat.Parent:GetAttribute("power") or 100,
				["OurVelocity"] = currentVelocity,
				["OurSeat"] = seat,
				["HitboxPosition"] = hitbox.Position,
			})

			print(
				"═══════════════════════════════════════════════════"
			)
			print("VEHICLE COLLISION DETECTED!")
			print("Direction:", direction)
			print("Hit Vehicle:", hitModelName)
			print("Our Velocity:", currentVelocity)
			print("Calculated Power:", power)
			print(
				"═══════════════════════════════════════════════════"
			)
		end
	end

	if forwardHitbox then
		hitboxConnections[seat] = hitboxConnections[seat] or {}
		hitboxConnections[seat].forward = forwardHitbox.Touched:Connect(function(hitPart)
			local currentVelocity = velocityState[seat] or 0
			if currentVelocity > 5 then
				handleHit(hitPart, "FORWARD")
			end
		end)
		print("Forward hitbox detection enabled")
	else
		warn("ForwardHitbox not found in vehicle model!")
	end

	if backHitbox then
		hitboxConnections[seat] = hitboxConnections[seat] or {}
		hitboxConnections[seat].back = backHitbox.Touched:Connect(function(hitPart)
			local currentVelocity = velocityState[seat] or 0
			if currentVelocity < -5 then
				handleHit(hitPart, "BACKWARD")
			end
		end)
		print("Back hitbox detection enabled")
	else
		warn("BackHitbox not found in vehicle model!")
	end
end

function VehicleController.CleanupHitboxDetection(seat)
	if hitboxConnections[seat] then
		if hitboxConnections[seat].forward then
			hitboxConnections[seat].forward:Disconnect()
		end
		if hitboxConnections[seat].back then
			hitboxConnections[seat].back:Disconnect()
		end
		hitboxConnections[seat] = nil
		print("Hitbox detection cleaned up")
	end
end

function VehicleController.IsVehicleFlipped(mainPart)
	if not mainPart then
		return false
	end

	local upVector = mainPart.CFrame.UpVector
	local dotProduct = upVector:Dot(Vector3.new(0, 1, 0))
	local angle = math.deg(math.acos(math.clamp(dotProduct, -1, 1)))

	return angle > FLIP_ANGLE_THRESHOLD
end

function VehicleController.FlipVehicle(seat)
	if not seat or not seat.Parent then
		return
	end

	if flipCorrectionActive[seat] then
		return
	end

	local mainPart = seat.Parent:FindFirstChild("Main")
	if not mainPart then
		warn("Main part not found!")
		return
	end

	local bodyGyro = mainPart:FindFirstChildOfClass("BodyGyro")

	if not bodyGyro then
		warn("BodyGyro not found in Main part!")
		return
	end

	flipCorrectionActive[seat] = true
	print("Flipping vehicle upright...")

	local originalD = bodyGyro.D
	local originalP = bodyGyro.P

	bodyGyro.MaxTorque = Vector3.new(500000, 0, 500000)
	bodyGyro.D = 500
	bodyGyro.P = 200

	local currentCFrame = mainPart.CFrame
	local targetCFrame = CFrame.new(currentCFrame.Position) * CFrame.Angles(0, currentCFrame:ToEulerAnglesYXZ(), 0)
	bodyGyro.CFrame = targetCFrame

	local correctionTime = 0
	local maxCorrectionTime = 2

	local connection
	connection = RunService.Heartbeat:Connect(function(dt)
		-- Safety check
		if not seat or not seat.Parent or not mainPart or not mainPart.Parent then
			if connection then
				connection:Disconnect()
			end
			return
		end

		correctionTime = correctionTime + dt

		local currentPos = mainPart.CFrame.Position
		local _, yaw, _ = mainPart.CFrame:ToEulerAnglesYXZ()
		bodyGyro.CFrame = CFrame.new(currentPos) * CFrame.Angles(0, yaw, 0)

		if not VehicleController.IsVehicleFlipped(mainPart) or correctionTime >= maxCorrectionTime then
			bodyGyro.MaxTorque = Vector3.new(0, 0, 0)
			bodyGyro.D = originalD
			bodyGyro.P = originalP

			flipCorrectionActive[seat] = false
			isFlipped[seat] = false
			print("Vehicle flip correction complete!")
			connection:Disconnect()
		end
	end)
end

function VehicleController.UpdateCameraEffects(seat, dt)
	-- Skip camera effects if we're in Results state

	local humanoid = plr.Character and plr.Character:FindFirstChild("Humanoid")
	if not humanoid or not seat or not seat.Parent then
		return
	end

	local mainPart = seat.Parent:FindFirstChild("Main") or seat.Parent.PrimaryPart or seat
	if not mainPart then
		return
	end

	local velocity = mainPart.AssemblyLinearVelocity
	local horizontalVelocity = Vector3.new(velocity.X, 0, velocity.Z)
	local speed = horizontalVelocity.Magnitude
	local maxSpeed = originalMaxSpeed[seat] or seat.MaxSpeed

	local speedPercent = math.clamp(speed / maxSpeed, 0, 1)
	local forwardSpeed = velocity:Dot(-mainPart.CFrame.LookVector)
	local forwardPercent = math.clamp(forwardSpeed / maxSpeed, -1, 1)
	local yVelocity = velocity.Y
	local fallingPercent = math.clamp(-yVelocity / 50, 0, 1)

	-- FOV EFFECT
	local targetFOV = CameraEffects.baseFOV + (CameraEffects.maxFOV - CameraEffects.baseFOV) * speedPercent
	targetFOV = targetFOV + fallingPercent * 10

	-- Add nitro FOV boost
	if isNitroActive[seat] then
		targetFOV = targetFOV + NitroConfig.fovBoost
	end

	CameraEffects.currentFOV = lerp(CameraEffects.currentFOV, targetFOV, dt * CameraEffects.fovSmoothness)
	camera.FieldOfView = CameraEffects.currentFOV

	-- CAMERA OFFSET (DRAG EFFECT)
	local targetOffset = CameraEffects.baseOffset
	local currentVelocity = velocityState[seat] or 0
	local previousSpeed = CameraEffects.previousSpeed or 0
	local acceleration = (speed - previousSpeed) / dt
	CameraEffects.previousSpeed = speed

	local maxAcceleration = 30
	local accelerationPercent = math.clamp(acceleration / maxAcceleration, -1, 1)

	if accelerationPercent > 0.1 then
		local accelIntensity = accelerationPercent * math.min(speedPercent + 0.3, 1)
		targetOffset = targetOffset + CameraEffects.maxAccelerationOffset * accelIntensity
	elseif accelerationPercent < -0.1 or (isBraking[seat] and speed > 5) then
		local brakeIntensity = math.abs(accelerationPercent) * math.min(speedPercent + 0.3, 1)
		targetOffset = targetOffset + CameraEffects.maxBrakingOffset * brakeIntensity
	end

	if yVelocity < -AIRBORNE_THRESHOLD then
		targetOffset = targetOffset + CameraEffects.maxFallingOffset * fallingPercent
	end

	local steerFloat = seat.SteerFloat
	if math.abs(steerFloat) > 0.1 and speed > 10 then
		local lateralIntensity = steerFloat * speedPercent * CameraEffects.maxLateralOffset
		targetOffset = targetOffset + Vector3.new(lateralIntensity, 0, 0)
	end

	CameraEffects.currentOffset =
		lerpVector3(CameraEffects.currentOffset, targetOffset, dt * CameraEffects.offsetSmoothness)

	-- SCREEN SHAKE
	CameraEffects.shakeTime = CameraEffects.shakeTime + dt

	local shakeIntensity = CameraEffects.baseShakeIntensity
		+ (CameraEffects.maxShakeIntensity - CameraEffects.baseShakeIntensity) * (speedPercent ^ 2)

	if isDrifting[seat] then
		shakeIntensity = shakeIntensity * CameraEffects.driftShakeMultiplier
	end

	-- Add nitro shake boost
	if isNitroActive[seat] then
		shakeIntensity = shakeIntensity * NitroConfig.shakeMultiplier
	end

	if speed > maxSpeed * 0.7 then
		shakeIntensity = shakeIntensity * 1.3
	end

	if CameraEffects.landingShakeTimer > 0 then
		CameraEffects.landingShakeTimer = CameraEffects.landingShakeTimer - dt
		local landingProgress = CameraEffects.landingShakeTimer / CameraEffects.landingShakeDuration
		shakeIntensity = shakeIntensity + CameraEffects.landingShakeIntensity * landingProgress
	end

	local shakeOffset = getShakeOffset(CameraEffects.shakeTime, shakeIntensity)
	humanoid.CameraOffset = CameraEffects.currentOffset + shakeOffset
end

function VehicleController.TriggerLandingShake(impactVelocity)
	local intensityMultiplier = math.clamp(impactVelocity / 30, 0.5, 2)
	CameraEffects.landingShakeIntensity = 2 * intensityMultiplier
	CameraEffects.landingShakeTimer = CameraEffects.landingShakeDuration * intensityMultiplier
end

function VehicleController.ResetCameraEffects()
	-- Skip camera reset if we're in Results state (camera is on winstage)

	-- Also check if camera is set to Scriptable (likely on winstage)
	if camera.CameraType == Enum.CameraType.Scriptable then
		print("[VehicleController] Skipping camera reset - camera is Scriptable")
		return
	end

	local humanoid = plr.Character and plr.Character:FindFirstChild("Humanoid")

	TweenService:Create(camera, TweenInfo.new(0.8, Enum.EasingStyle.Quint), {
		FieldOfView = CameraEffects.baseFOV,
	}):Play()

	if humanoid then
		TweenService:Create(humanoid, TweenInfo.new(0.5, Enum.EasingStyle.Quint), {
			CameraOffset = Vector3.new(0, 0, 0),
		}):Play()
	end

	CameraEffects.currentFOV = CameraEffects.baseFOV
	CameraEffects.currentOffset = Vector3.new(0, 0, 0)
	CameraEffects.currentShake = Vector3.new(0, 0, 0)
	CameraEffects.landingShakeTimer = 0
end

function VehicleController.Brake(enabled)
	if not currentSeat or not currentSeat.Parent then
		return
	end

	local constraintFolder = currentSeat.Parent:FindFirstChild("Constraints")
	local wheelBL = currentSeat.Parent:FindFirstChild("wheelBL")
	local wheelBR = currentSeat.Parent:FindFirstChild("wheelBR")

	if not constraintFolder or not wheelBL or not wheelBR then
		return
	end

	local DENSITY = 2
	local ELASTICITY = 1
	local FRICTION_WEIGHT = 1
	local ELASTICITY_WEIGHT = 1

	if enabled then
		local currentSpeed = velocityState[currentSeat] or 0
		local minSpeedRequired = (originalMaxSpeed[currentSeat] or currentSeat.MaxSpeed) * 0.5

		isBraking[currentSeat] = true
		constraintFolder.BR.AngularLimitsEnabled = true
		constraintFolder.BL.AngularLimitsEnabled = true

		if math.abs(currentSpeed) < minSpeedRequired then
			return
		end

		currentSeat.ThrottleFloat = 0

		local startTime = tick()
		local duration = 0.25
		local startFriction = 0.2
		local endFriction = 2
		local seatRef = currentSeat -- Capture reference

		local connection
		connection = RunService.RenderStepped:Connect(function()
			-- Safety check
			if not seatRef or not seatRef.Parent or not wheelBL.Parent or not wheelBR.Parent then
				connection:Disconnect()
				return
			end

			local elapsed = tick() - startTime
			local progress = math.min(elapsed / duration, 1)
			local currentFriction = startFriction + (endFriction - startFriction) * progress

			wheelBL.CustomPhysicalProperties =
				PhysicalProperties.new(DENSITY, currentFriction, ELASTICITY, FRICTION_WEIGHT, ELASTICITY_WEIGHT)
			wheelBR.CustomPhysicalProperties =
				PhysicalProperties.new(DENSITY, currentFriction, ELASTICITY, FRICTION_WEIGHT, ELASTICITY_WEIGHT)

			if progress >= 1 then
				connection:Disconnect()
			end
		end)
	else
		isBraking[currentSeat] = false
		constraintFolder.BR.AngularLimitsEnabled = false
		constraintFolder.BL.AngularLimitsEnabled = false

		local startTime = tick()
		local duration = 0.25
		local startFriction = wheelBL.CustomPhysicalProperties and wheelBL.CustomPhysicalProperties.Friction or 2
		local endFriction = 2
		local seatRef = currentSeat -- Capture reference

		local connection
		connection = RunService.RenderStepped:Connect(function()
			-- Safety check
			if not seatRef or not seatRef.Parent or not wheelBL.Parent or not wheelBR.Parent then
				connection:Disconnect()
				return
			end

			local elapsed = tick() - startTime
			local progress = math.min(elapsed / duration, 1)
			local currentFriction = startFriction + (endFriction - startFriction) * progress

			wheelBL.CustomPhysicalProperties =
				PhysicalProperties.new(DENSITY, currentFriction, ELASTICITY, FRICTION_WEIGHT, ELASTICITY_WEIGHT)
			wheelBR.CustomPhysicalProperties =
				PhysicalProperties.new(DENSITY, currentFriction, ELASTICITY, FRICTION_WEIGHT, ELASTICITY_WEIGHT)

			if progress >= 1 then
				connection:Disconnect()
			end
		end)
	end
end

-- Get current nitro fuel percentage (0 to 1)
function VehicleController.GetNitroFuel()
	if currentSeat and currentSeat.Parent then
		return (currentSeat.Parent:GetAttribute("nitro") or NitroConfig.maxFuel) / NitroConfig.maxFuel
	end
	return 0
end

-- Check if nitro is currently active
function VehicleController.IsNitroActive()
	if currentSeat then
		return isNitroActive[currentSeat] or false
	end
	return false
end

-- Check if nitro is on cooldown
function VehicleController.IsNitroCooldown()
	if currentSeat then
		return currentSeat:GetAttribute("NitroCooldown") or false
	end
	return false
end

function VehicleController.Nitro(enabled)
	if not currentSeat or not currentSeat.Parent then
		return false
	end

	local seat = currentSeat
	local constraints = seat.Parent:FindFirstChild("Constraints")
	local mainPart = seat.Parent:FindFirstChild("Main") or seat.Parent.PrimaryPart or seat

	if not constraints or not mainPart then
		return false
	end

	if enabled then
		-- ACTIVATION CHECKS
		if isNitroActive[seat] then
			return true
		end

		if seat:GetAttribute("NitroCooldown") then
			print("Nitro on cooldown!")
			return false
		end

		local currentFuel = seat.Parent:GetAttribute("nitro") or NitroConfig.maxFuel
		if currentFuel < NitroConfig.minFuelToActivate then
			print("Not enough nitro fuel! Current:", currentFuel)
			return false
		end

		-- ACTIVATE NITRO
		isNitroActive[seat] = true
		print("NITRO ACTIVATED! Requesting server...")

		local baseMaxSpeed = originalMaxSpeed[seat] or seat.MaxSpeed
		local boostedMaxSpeed = baseMaxSpeed * NitroConfig.groundSpeedMultiplier

		-- Notify server (Server handles fuel and effects)
		VehicleServiceEvent:FireServer({
			["Action"] = "SetNitroActive",
			["Enabled"] = true,
			["Seat"] = seat,
		})

		-- Smoothly increase max speed for ground boost
		local speedTween = TweenService:Create(
			seat,
			TweenInfo.new(NitroConfig.boostTransitionTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ MaxSpeed = boostedMaxSpeed }
		)
		speedTween:Play()

		-- NITRO UPDATE LOOP (Physics Only)
		nitroConnections[seat] = RunService.RenderStepped:Connect(function(dt)
			-- Safety check
			if not seat or not seat.Parent or not isNitroActive[seat] or not currentSeat then
				if nitroConnections[seat] then
					nitroConnections[seat]:Disconnect()
					nitroConnections[seat] = nil
				end
				return
			end

			-- Start check: If server disabled nitro (ran out of fuel), we must stop
			-- We check the attribute.
			local isServerActive = seat:GetAttribute("NitroActive")
			-- We allow a small grace period for latency? Or just stop if attribute is false?
			-- Wait, when we first click, attribute might be nil/false until server confirms.
			-- So strictly relying on attribute might cause jitter.
			-- BUT if fuel is 0, we can stop locally.

			local fuel = seat.Parent:GetAttribute("nitro") or 0
			if fuel <= 0 then
				print("Nitro fuel depleted (Local check)!")
				VehicleController.Nitro(false)
				return
			end

			-- If the server Force disables it (via Cooldown attribute maybe?)
			if seat:GetAttribute("NitroCooldown") then
				VehicleController.Nitro(false)
				return
			end

			-- LISTEN TO FORCE STOP?
			-- "ForceNitroOff" event should call VehicleController.Nitro(false) if we hook it up.
			-- For now, reliance on fuel check is good.

			-- APPLY BOOST BASED ON GROUND/AIR STATE
			local grounded = isVehicleGrounded(seat)

			if grounded then
				-- Ground boost: Enhanced acceleration through velocity state
				local currentVelocity = velocityState[seat] or 0
				local targetVelocity = boostedMaxSpeed * seat.ThrottleFloat

				if seat.ThrottleFloat > 0 and currentVelocity < targetVelocity then
					local boostAcceleration = (baseMaxSpeed * 0.2) * NitroConfig.groundAccelerationBoost * dt
					velocityState[seat] = math.min(currentVelocity + boostAcceleration, targetVelocity)
				end
			else
				-- Air boost: Apply thrust forces
				applyAirBoost(seat, dt)
			end
		end)

		return true
	else
		-- DEACTIVATE NITRO
		if not isNitroActive[seat] then
			return false
		end

		isNitroActive[seat] = false
		print("NITRO DEACTIVATED!")

		-- Disconnect update loop
		if nitroConnections[seat] then
			nitroConnections[seat]:Disconnect()
			nitroConnections[seat] = nil
		end

		-- Notify server to stop
		VehicleServiceEvent:FireServer({
			["Action"] = "SetNitroActive",
			["Enabled"] = false,
			["Seat"] = seat,
		})

		-- Get original max speed
		local baseMaxSpeed = originalMaxSpeed[seat] or seat.MaxSpeed / NitroConfig.groundSpeedMultiplier

		-- Smoothly restore original max speed
		local speedTween = TweenService:Create(
			seat,
			TweenInfo.new(NitroConfig.boostTransitionTime * 2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ MaxSpeed = baseMaxSpeed }
		)
		speedTween:Play()

		-- Clamp current velocity if it exceeds original max speed
		if velocityState[seat] and velocityState[seat] > baseMaxSpeed then
			local reduceConnection
			reduceConnection = RunService.RenderStepped:Connect(function(dt)
				-- Safety check
				if not seat or not seat.Parent then
					reduceConnection:Disconnect()
					return
				end

				if velocityState[seat] and velocityState[seat] > baseMaxSpeed then
					velocityState[seat] = velocityState[seat] - (baseMaxSpeed * 0.5 * dt)
				else
					reduceConnection:Disconnect()
				end
			end)
		end

		return true
	end
end

-- Full cleanup function for when vehicle is destroyed or player exits
local function performFullCleanup(seat)
	if not seat then
		return
	end

	-- Guard against infinite cleanup loops
	if cleanupInProgress[seat] then
		return
	end
	cleanupInProgress[seat] = true

	print("Performing full vehicle cleanup...")

	-- Disconnect main movement connection
	if Connections["SeatMovements"] then
		Connections["SeatMovements"]:Disconnect()
		Connections["SeatMovements"] = nil
	end

	-- Disconnect vehicle destroy listener
	if Connections["VehicleDestroy"] then
		Connections["VehicleDestroy"]:Disconnect()
		Connections["VehicleDestroy"] = nil
	end

	-- Deactivate nitro if active
	if isNitroActive[seat] then
		isNitroActive[seat] = false
		if nitroConnections[seat] then
			nitroConnections[seat]:Disconnect()
			nitroConnections[seat] = nil
		end
	end

	-- Cleanup hitbox connections
	VehicleController.CleanupHitboxDetection(seat)

	-- Reset camera effects (will check for Results state internally)
	VehicleController.ResetCameraEffects()

	-- Fire server events for cleanup (only if seat still exists)
	pcall(function()
		VehicleServiceEvent:FireServer({
			["Action"] = "EngineSound",
			["Enabled"] = false,
			["Seat"] = seat,
		})

		if isDrifting[seat] then
			VehicleServiceEvent:FireServer({
				["Action"] = "TireMark",
				["Enabled"] = false,
				["Seat"] = seat,
			})
		end
	end)

	-- Cleanup all states
	cleanupSeatStates(seat)

	currentSeat = nil

	print("Vehicle cleanup complete!")
end

function VehicleController.SeatListener()
	local function setupCharacter(char)
		local hum = char:WaitForChild("Humanoid")
		hum:GetPropertyChangedSignal("SeatPart"):Connect(function()
			print("SeatPart changed!")
			local seat = hum.SeatPart

			if seat and seat:IsA("VehicleSeat") then
				local NitroBarContainer = plr.PlayerGui.MainGameUi.CarNitroBar

				NitroBarContainer.Visible = true

				local NitroBar = NitroBarContainer.NitroHolder.barHolderParent.barHolder.trueBarHolder.bar

				local speedText = NitroBarContainer.TextLabel

				currentSeat = seat
				camera.CameraSubject = char.Humanoid
				hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
				hum:SetStateEnabled(Enum.HumanoidStateType.Freefall, false)

				local vehicleModel = seat.Parent
				if not vehicleModel then
					return
				end

				local TireHinge1 = vehicleModel:WaitForChild("RotateTire1")
					and vehicleModel.RotateTire1:WaitForChild("HingeConstraint")
				local TireHinge2 = vehicleModel:WaitForChild("RotateTire2")
					and vehicleModel.RotateTire2:WaitForChild("HingeConstraint")

				local TireMark1 = vehicleModel:WaitForChild("TireMark1")
				local TireMark2 = vehicleModel:WaitForChild("TireMark2")

				local constraints = vehicleModel:WaitForChild("Constraints")
				local mainPart = vehicleModel:WaitForChild("Main")

				-- -- Verify all critical parts exist
				-- if
				-- 	not TireHinge1
				-- 	or not TireHinge2
				-- 	or not TireMark1
				-- 	or not TireMark2
				-- 	or not constraints
				-- 	or not mainPart
				-- then
				-- 	warn("Vehicle is missing required parts!")
				-- 	return
				-- end

				local animator = plr.Character.Humanoid:FindFirstChild("Animator")
				if not animator then
					animator = Instance.new("Animator")
					animator.Parent = plr.Character.Humanoid
				end

				AnimationController.PlayLoopedAnimation2(
					animator,
					ReplicatedStorage.Assets.Animations.VehicleAnimations.EconoCubeSit,
					2
				)

				local orientation1 = Vector3.new(0, 0, 90)
				local orientation2 = Vector3.new(0, 0, 90)

				-- Initialize all states
				velocityState[seat] = 0
				isBraking[seat] = false
				isDrifting[seat] = false
				wasAirborne[seat] = false
				previousYVelocity[seat] = 0
				isFlipped[seat] = false
				flipCorrectionActive[seat] = false
				flipStartTime[seat] = nil
				lastFlipCheck[seat] = 0

				-- Initialize nitro states
				isNitroActive[seat] = false
				originalMaxSpeed[seat] = seat.MaxSpeed -- Store original max speed

				-- Initialize camera effects
				CameraEffects.currentFOV = CameraEffects.baseFOV
				CameraEffects.currentOffset = Vector3.new(0, 0, 0)
				CameraEffects.shakeTime = 0

				-- Get wheel radius for this vehicle
				local wheelRadius = getWheelRadius(seat)
				print("Vehicle wheel radius:", wheelRadius)

				-- Setup hitbox detection for vehicle collisions
				VehicleController.SetupHitboxDetection(seat)

				-- CHANGED: Increased acceleration rate from 0.2 to 0.35
				local accelerationRate = seat.MaxSpeed * 0.35
				local brakeDecelerationRate = seat.MaxSpeed * 2

				local lastSpeedUpdateTime = tick()

				VehicleServiceEvent:FireServer({
					["Action"] = "EngineSound",
					["Enabled"] = true,
					["Seat"] = seat,
					["Speed"] = 0,
					["MaxSpeed"] = seat.MaxSpeed,
				})

				VehicleController.Brake(false)

				-- Setup vehicle destruction listener
				local destroyConnection
				destroyConnection = vehicleModel.AncestryChanged:Connect(function(_, parent)
					if parent == nil then
						-- Vehicle was destroyed
						print("Vehicle destroyed, cleaning up...")
						destroyConnection:Disconnect()
						performFullCleanup(seat)
					end
				end)
				Connections["VehicleDestroy"] = destroyConnection

				Connections["SeatMovements"] = RunService.RenderStepped:Connect(function(dt)
					-- VALIDITY CHECK: Ensure seat and vehicle still exist
					if not seat or not seat.Parent then
						performFullCleanup(seat)
						return
					end

					-- if
					-- 	not vehicleModel.Parent
					-- 	or not vehicleModel:FindFirstChild("Main")
					-- 	or not vehicleModel:FindFirstChild("TireMark1")
					-- 	or not vehicleModel:FindFirstChild("TireMark2")
					-- 	or not vehicleModel:FindFirstChild("Constraints")
					-- then
					-- 	performFullCleanup(seat)
					-- 	return
					-- end

					NitroBar.Size = UDim2.fromScale(seat.Parent:GetAttribute("nitro") / 100, 1)

					local currentVelocity = velocityState[seat]
					if currentVelocity == nil then
						return
					end

					local targetVelocity = 0

					if not isBraking[seat] then
						targetVelocity = seat.MaxSpeed * seat.ThrottleFloat
					end

					local velocityChange = accelerationRate * dt
					local decelerationChange = brakeDecelerationRate * dt

					-- VELOCITY SYNC FIX
					local velocity = mainPart.AssemblyLinearVelocity
					local horizontalVelocity = Vector3.new(velocity.X, 0, velocity.Z)
					local actualSpeed = horizontalVelocity.Magnitude

					local actualForwardSpeed = velocity:Dot(-mainPart.CFrame.LookVector)

					-- Check if vehicle is on an incline
					local upVector = mainPart.CFrame.UpVector
					local inclineAngle = math.deg(math.acos(math.clamp(upVector:Dot(Vector3.new(0, 1, 0)), -1, 1)))
					local isOnIncline = inclineAngle > 5 -- More than 5 degrees from flat

					-- Only apply speed limiting on flat ground or when truly exceeding max speed
					-- On inclines, allow full torque to fight gravity
					local speedDiscrepancy = math.abs(currentVelocity) - actualSpeed

					if not isOnIncline then
						-- Flat ground: Apply normal sync to prevent exceeding max speed
						if speedDiscrepancy > 10 then
							if actualForwardSpeed >= 0 then
								currentVelocity = math.min(currentVelocity, actualSpeed)
							else
								currentVelocity = math.max(currentVelocity, -actualSpeed)
							end
							velocityState[seat] = currentVelocity
						end
					else
						-- On incline: Only limit if WAY over max speed (physics glitch prevention)
						local maxAllowedSpeed = seat.MaxSpeed * 1.2
						if math.abs(currentVelocity) > maxAllowedSpeed then
							currentVelocity = math.sign(currentVelocity) * maxAllowedSpeed
							velocityState[seat] = currentVelocity
						end
					end

					speedText.Text = math.floor(actualSpeed)

					local ray1 =
						Essentials.FireRaycast(TireMark1.Fire1.WorldPosition, Vector3.new(0, -5, 0), { vehicleModel })
					local ray2 =
						Essentials.FireRaycast(TireMark1.Fire2.WorldPosition, Vector3.new(0, -5, 0), { vehicleModel })
					local ray3 =
						Essentials.FireRaycast(TireMark2.Fire1.WorldPosition, Vector3.new(0, -5, 0), { vehicleModel })
					local ray4 =
						Essentials.FireRaycast(TireMark2.Fire2.WorldPosition, Vector3.new(0, -5, 0), { vehicleModel })

					if ray1["hit"] and ray2["hit"] and ray3["hit"] and ray4["hit"] then
						TireMark1.Attachment1.WorldPosition = ray1["position"] + Vector3.new(0, 0.01, 0)
						TireMark1.Attachment2.WorldPosition = ray2["position"] + Vector3.new(0, 0.01, 0)
						TireMark2.Attachment1.WorldPosition = ray3["position"] + Vector3.new(0, 0.01, 0)
						TireMark2.Attachment2.WorldPosition = ray4["position"] + Vector3.new(0, 0.01, 0)
					end

					local steerAngle = 0
					if seat.SteerFloat > 0 then
						steerAngle = -45
					elseif seat.SteerFloat < 0 then
						steerAngle = 45
					end

					TireHinge1.TargetAngle = steerAngle
					TireHinge2.TargetAngle = steerAngle

					-- CHANGED: Instant direction reversal logic
					-- Detect if player is trying to reverse direction (moving forward + pressing back, or vice versa)
					local isReversingDirection = (currentVelocity > 5 and targetVelocity < 0)
						or (currentVelocity < -5 and targetVelocity > 0)

					if isReversingDirection then
						-- Instant direction change - immediately start moving in the new direction
						-- Reset to a small velocity in the new direction to feel responsive
						currentVelocity = targetVelocity * 0.15
					elseif targetVelocity > currentVelocity then
						currentVelocity = math.min(currentVelocity + velocityChange, targetVelocity)
					elseif targetVelocity < currentVelocity then
						local decelRate = isBraking[seat] and decelerationChange or velocityChange
						currentVelocity = math.max(currentVelocity - decelRate, targetVelocity)
					end

					velocityState[seat] = currentVelocity

					-- FLIP DETECTION AND CORRECTION
					local currentTime = tick()
					if currentTime - lastFlipCheck[seat] >= FLIP_CHECK_INTERVAL then
						lastFlipCheck[seat] = currentTime

						local isCurrentlyFlipped = VehicleController.IsVehicleFlipped(mainPart)

						if isCurrentlyFlipped then
							if not flipStartTime[seat] then
								flipStartTime[seat] = currentTime
								print("Vehicle detected as flipped, waiting for confirmation...")
							else
								local flipDuration = currentTime - flipStartTime[seat]
								if flipDuration >= FLIP_CONFIRMATION_TIME and not isFlipped[seat] then
									isFlipped[seat] = true
									print(
										"Vehicle confirmed flipped for "
											.. flipDuration
											.. " seconds! Initiating flip correction..."
									)
									VehicleController.FlipVehicle(seat)
								end
							end
						else
							if flipStartTime[seat] then
								flipStartTime[seat] = nil
							end
						end
					end

					-- DRIFT DETECTION SYSTEM
					local speed = horizontalVelocity.Magnitude

					local minSpeedForDrift = 15
					local slipAngleThreshold = 12

					local allWheelsGrounded = ray1["hit"] and ray2["hit"] and ray3["hit"] and ray4["hit"]

					-- [NEW] AIR CONTROL LOGIC (Linear Rotation)
					if not allWheelsGrounded then
						applyAirRotation(seat, dt)
					end

					local shouldDrift = false

					if speed > minSpeedForDrift and allWheelsGrounded then
						local forwardVector = -mainPart.CFrame.LookVector
						local horizontalForward = Vector3.new(forwardVector.X, 0, forwardVector.Z).Unit
						local velocityDirection = horizontalVelocity.Unit

						local dotProduct = horizontalForward:Dot(velocityDirection)
						dotProduct = math.clamp(dotProduct, -1, 1)
						local slipAngle = math.deg(math.acos(dotProduct))

						local forwardSpeed = velocity:Dot(-mainPart.CFrame.LookVector)

						shouldDrift = slipAngle > slipAngleThreshold and forwardSpeed > minSpeedForDrift
					end

					if not allWheelsGrounded and isDrifting[seat] then
						isDrifting[seat] = false
						VehicleServiceEvent:FireServer({
							["Action"] = "TireMark",
							["Enabled"] = false,
							["Seat"] = seat,
						})
					end

					if shouldDrift and not isDrifting[seat] then
						isDrifting[seat] = true
						VehicleServiceEvent:FireServer({
							["Action"] = "TireMark",
							["Enabled"] = true,
							["Seat"] = seat,
						})
					elseif not shouldDrift and isDrifting[seat] then
						isDrifting[seat] = false
						VehicleServiceEvent:FireServer({
							["Action"] = "TireMark",
							["Enabled"] = false,
							["Seat"] = seat,
						})
					end

					-- GROUND IMPACT DETECTION SYSTEM
					local yVelocity = velocity.Y
					local prevYVel = previousYVelocity[seat] or 0

					if yVelocity < LANDING_VELOCITY_THRESHOLD and not allWheelsGrounded then
						wasAirborne[seat] = true
					end

					if
						wasAirborne[seat]
						and allWheelsGrounded
						and math.abs(yVelocity) < GROUNDED_VELOCITY_THRESHOLD
					then
						wasAirborne[seat] = false
						local impactVelocity = math.abs(prevYVel)
						print("Vehicle landed! Impact velocity:", impactVelocity)

						VehicleController.TriggerLandingShake(impactVelocity)

						VehicleServiceEvent:FireServer({
							["Action"] = "Fall",
							["Seat"] = currentSeat,
						})

						if impactVelocity > 10 then
							print("Hard landing!")
						elseif impactVelocity > 8 then
							print("Medium landing!")
						else
							print("Soft landing!")
						end
					end

					previousYVelocity[seat] = yVelocity

					-- Update nitro fuel regeneration

					-- Update Camera Effects
					VehicleController.UpdateCameraEffects(seat, dt)

					-- Calculate forward speed for speed update
					local forwardSpeed = velocity:Dot(-mainPart.CFrame.LookVector)

					if tick() - lastSpeedUpdateTime >= 0.1 then
						lastSpeedUpdateTime = tick()
						VehicleServiceEvent:FireServer({
							["Action"] = "UpdateSpeed",
							["Seat"] = seat,
							["Speed"] = math.abs(forwardSpeed),
							["MaxSpeed"] = originalMaxSpeed[seat] or seat.MaxSpeed,
						})
					end

					-- Convert linear velocity to angular velocity using wheel radius
					-- Formula: angularVelocity = linearVelocity / radius
					local angularVelocity = currentVelocity / wheelRadius

					constraints.BL.AngularVelocity = angularVelocity
					constraints.BR.AngularVelocity = angularVelocity

					if seat.SteerFloat > 0 then
						orientation1 = Vector3.new(0, -25, 90)
						orientation2 = Vector3.new(0, -20.4, 90)
					elseif seat.SteerFloat < 0 then
						orientation1 = Vector3.new(0, 20.4, 90)
						orientation2 = Vector3.new(0, 25, 90)
					else
						orientation1 = Vector3.new(0, 0, 90)
						orientation2 = Vector3.new(0, 0, 90)
					end

					-- Safety check before tweening
					local FRattach = mainPart:FindFirstChild("FRattach")
					local FLattach = mainPart:FindFirstChild("FLattach")
					if FRattach and FLattach then
						TweenService:Create(
							FRattach,
							TweenInfo.new(15 / seat.TurnSpeed, Enum.EasingStyle.Quint),
							{ Orientation = orientation1 }
						):Play()
						TweenService:Create(
							FLattach,
							TweenInfo.new(15 / seat.TurnSpeed, Enum.EasingStyle.Quint),
							{ Orientation = orientation2 }
						):Play()
					end
				end)
			else
				-- Player exited vehicle normally
				if currentSeat then
					performFullCleanup(currentSeat)
				end

				local NitroBarContainer = plr.PlayerGui.MainGameUi.CarNitroBar

				NitroBarContainer.Visible = false

				AnimationController.StopLoopedAnimation(false, 2)

				-- Re-enable humanoid states
				if char and char:FindFirstChild("Humanoid") then
					char.Humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
					char.Humanoid:SetStateEnabled(Enum.HumanoidStateType.Freefall, true)
				end
			end
		end)
	end
	if plr.Character then
		setupCharacter(plr.Character)
	end
	plr.CharacterAdded:Connect(setupCharacter)
end

local function setupClientListener()
	VehicleServiceEvent.OnClientEvent:Connect(function(argtable)
		if argtable["Action"] == "ForceNitroOff" then
			print("Server forced nitro off!")
			VehicleController.Nitro(false)
		end
	end)
end

function VehicleController.Handler()
	setupClientListener()
	VehicleController.SeatListener()
end

return VehicleController
