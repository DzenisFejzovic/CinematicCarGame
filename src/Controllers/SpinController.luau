local SpinController = {}
local TweenService = game:GetService("TweenService")

-- Define rarities and their items
local RARITIES = {
	{ name = "CatCannon", weight = 1, rotation = 0 },
	{ name = "Revive", weight = 2, rotation = { -45, 45 } },
	{ name = "Banana", weight = 3, rotation = { -90, 90, -180, 180 } },
	{ name = "Mine", weight = 3, rotation = { -135, 135 } },
}

-- Map rotations to items for easy lookup
local ROTATION_TO_ITEM = {
	[0] = "CatCannon",
	[-45] = "Revive",
	[45] = "Revive",
	[-90] = "Banana",
	[90] = "Banana",
	[-180] = "Banana",
	[180] = "Banana",
	[-135] = "Mine",
	[135] = "Mine",
}

-- All possible rotation positions for tick detection
local TICK_POSITIONS = { -180, -135, -90, -45, 0, 45, 90, 135, 180 }

-- Calculate total weight for weighted random selection
local function calculateTotalWeight()
	local total = 0
	for _, rarity in ipairs(RARITIES) do
		local count = type(rarity.rotation) == "table" and #rarity.rotation or 1
		total += rarity.weight * count
	end
	return total
end

-- Select a random item based on rarity weights
local function selectRandomItem()
	local totalWeight = calculateTotalWeight()
	local random = math.random() * totalWeight
	local currentWeight = 0

	for _, rarity in ipairs(RARITIES) do
		local rotations = type(rarity.rotation) == "table" and rarity.rotation or { rarity.rotation }
		for _, rotation in ipairs(rotations) do
			currentWeight += rarity.weight
			if random <= currentWeight then
				return rotation, rarity.name
			end
		end
	end

	-- Fallback (shouldn't happen)
	return 0, "CatCannon"
end

-- Normalize angle to -180 to 180 range
local function normalizeAngle(angle)
	angle = angle % 360
	if angle > 180 then
		angle = angle - 360
	elseif angle < -180 then
		angle = angle + 360
	end
	return angle
end

-- Get the item name based on final rotation
local function getItemAtRotation(rotation)
	local normalized = normalizeAngle(rotation)

	-- Find closest tick position
	local closestTick = TICK_POSITIONS[1]
	local minDiff = math.abs(normalized - closestTick)

	for _, tickPos in ipairs(TICK_POSITIONS) do
		local diff = math.abs(normalized - tickPos)
		if diff < minDiff then
			minDiff = diff
			closestTick = tickPos
		end
	end

	return ROTATION_TO_ITEM[closestTick] or "CatCannon"
end

-- Check if we've crossed a tick position
local function checkTickCrossing(oldRotation, newRotation)
	local oldNorm = normalizeAngle(oldRotation)
	local newNorm = normalizeAngle(newRotation)

	for _, tickPos in ipairs(TICK_POSITIONS) do
		-- Check if we crossed this position
		if (oldNorm < tickPos and newNorm >= tickPos) or (oldNorm > tickPos and newNorm <= tickPos) then
			return true
		end
	end
	return false
end

function SpinController.Spin(plr)
	local Spinner = plr.PlayerGui.SpinUI.SpinFrame.Spinner

	-- Get random item
	local targetRotation, itemName = selectRandomItem()
	local fullRotations = math.random(5, 10) * 360
	local finalRotation = fullRotations + targetRotation

	print("Target item:", itemName, "at rotation:", targetRotation)

	-- Store initial rotation and calculate relative final rotation
	local startRotation = Spinner.Rotation
	local relativeFinalRotation = startRotation + finalRotation

	-- Create spin animation
	local spinInfo = TweenInfo.new(
		3, -- Duration in seconds
		Enum.EasingStyle.Quart, -- Easing style (starts fast, slows down)
		Enum.EasingDirection.Out -- Easing direction
	)

	local spinTween = TweenService:Create(Spinner, spinInfo, {
		Rotation = relativeFinalRotation,
	})

	-- Track rotation for tick sounds
	local lastRotation = startRotation
	local connection

	connection = game:GetService("RunService").Heartbeat:Connect(function()
		local currentRotation = Spinner.Rotation

		-- Check if we crossed a tick position
		if checkTickCrossing(lastRotation, currentRotation) then
			local sound = script["rng roll"]:Clone()

			sound.Parent = plr.Character.HumanoidRootPart

			sound:play()

			task.delay(1, function()
				sound:Destroy()
			end)
		end

		lastRotation = currentRotation
	end)

	spinTween:Play()

	-- Wait for spin to complete, then print result
	spinTween.Completed:Connect(function()
		-- Disconnect the tick checker
		connection:Disconnect()

		local sound = script["unlock"]:Clone()

		sound.Parent = plr.Character.HumanoidRootPart

		sound:play()

		task.delay(1, function()
			sound:Destroy()
		end)

		-- Get the actual item based on final rotation
		local finalItem = getItemAtRotation(Spinner.Rotation)
		print("Landed on:", finalItem, "at rotation:", normalizeAngle(Spinner.Rotation))

		if finalItem == "Banana" then
			plr.Items.Bananas.Value += 1
		elseif finalItem == "Mine" then
			plr.Items.Mines.Value += 1
		elseif finalItem == "Revive" then
			plr:SetAttribute("Revives", plr:GetAttribute("Revives") + 1)
		elseif finalItem == "CatCannon" then
			if plr["Owned Skins"]["Cat Cannon"].Value == true then
				plr:SetAttribute("Revives", plr:GetAttribute("Revives") + 1)
			else
				Spinner.ImageLabel.Image = "rbxassetid://81624414088498"
				plr["Owned Skins"]["Cat Cannon"].Value = true
			end
		end
	end)
end

function SpinController.Handler() end

return SpinController
