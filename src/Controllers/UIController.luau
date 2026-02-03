local UIController = {}

local AvatarEditorService = game:GetService("AvatarEditorService")
local ContentProvider = game:GetService("ContentProvider")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local lighting = game:GetService("Lighting")

local Essentials = require(ReplicatedStorage.KiwiBird.Essentials)
local CameraController = require(script.Parent.CameraController)

local VehicleServiceEvent = ReplicatedStorage.RemoteEvents:FindFirstChild("VehicleService")
local SavePointEvent = ReplicatedStorage.RemoteEvents.SavePointService
local CheckpointEvent = ReplicatedStorage.RemoteEvents.SavePointService

UIController.Settings = {
	MuteMusic = false,
}

local camera = workspace.CurrentCamera

local animConnection = nil

local sounds = ReplicatedStorage.Assets.Sounds

local plr = Players.LocalPlayer

local stocksMenuOpened = false

local launchLock = false

-- Add this variable to track the spinning connection
local dinoSpinConnection = nil

local function Fade(guiProp, enabled, callback)
	local tweens = {}
	local completedCount = 0

	local function onTweenCompleted()
		completedCount += 1
		if completedCount == #tweens and not enabled then
			guiProp.Visible = false
			if callback then
				callback()
			end
		end
	end

	guiProp.Visible = true

	for _, descendant in ipairs(guiProp:GetDescendants()) do
		if descendant:GetAttribute("Fadeable") then
			local props = {}
			if descendant:IsA("TextLabel") or descendant:IsA("TextButton") then
				props.TextTransparency = enabled and 0 or 1
			elseif descendant:IsA("ImageLabel") or descendant:IsA("ImageButton") then
				props.ImageTransparency = enabled and 0 or 1
			elseif descendant:IsA("Frame") then
				props.BackgroundTransparency = enabled and 0 or 1
			elseif descendant:IsA("UIStroke") then
				props.Transparency = enabled and 0 or 1
			end

			if next(props) then
				local tween = TweenService:Create(descendant, TweenInfo.new(enabled and 0.3 or 0.3), props)
				tween.Completed:Connect(onTweenCompleted)
				tween:Play()
				table.insert(tweens, tween)
			end
		end
	end

	if #tweens == 0 and not enabled and callback then
		guiProp.Visible = false
		callback()
	end
end

local notifCount = 0
local lastPressTime = 0

--functions
function UIController.showNotification(msg: string)
	local notifGUI = plr.PlayerGui.Notifications
	local notification = notifGUI.Notification

	notifGUI.Enabled = true
	notification.Visible = false
	local currentTime = tick()
	-- reset counter
	if currentTime - lastPressTime > 1 then
		notifCount = 0
	end

	lastPressTime = currentTime
	notifCount += 1
	local displayMsg = "(x" .. tostring(notifCount) .. ") " .. msg

	local notif = notification:Clone()
	notif.Parent = notifGUI
	notif.Text = displayMsg
	notif.Visible = true

	task.spawn(function()
		task.wait(0.2)
		notif:TweenPosition(UDim2.fromScale(0.5, 0.8), "Out", "Sine", 1)
		task.wait(0.5)
		for i = 0, 1, 0.05 do
			notif.TextTransparency = i
			notif.UIStroke.Transparency = i
			task.wait(0.01)
		end
		notif.Visible = false
		notif:Destroy()
	end)
end

local a = 1

function UIController.Animation(folder, stop)
	if not stop then
		if animConnection then
			animConnection:Disconnect()
		end
		a = 1
		animConnection = RunService.Heartbeat:Connect(function(dt)
			if tick() % 0.1 < dt then
				a += 1
				if not folder:FindFirstChild(tostring(a)) then
					a = 1
				end
				for _, v in folder:GetChildren() do
					v.Visible = false
				end
				folder:FindFirstChild(tostring(a)).Visible = true
			end
		end)
	else
		if animConnection then
			animConnection:Disconnect()
			animConnection = nil
		end
		for _, v in folder:GetChildren() do
			v.Visible = false
		end
		if folder:FindFirstChild("1") then
			folder["1"].Visible = true
		end
	end
end

function UIController.buttonInteraction(button)
	local gui = plr:WaitForChild("PlayerGui"):WaitForChild("MainGameUi")

	if button then
		local v = button

		local originalSize = v.Size
		local isHovering = false
		local targetSize = originalSize
		local currentVelocity = { x = 0, y = 0 }
		local currentSize = {
			x = originalSize.X.Scale,
			y = originalSize.Y.Scale,
		}

		local hoverSize = UDim2.new(
			originalSize.X.Scale * 1.15,
			originalSize.X.Offset,
			originalSize.Y.Scale * 1.15,
			originalSize.Y.Offset
		)
		local clickSize = UDim2.new(
			originalSize.X.Scale * 0.9,
			originalSize.X.Offset,
			originalSize.Y.Scale * 0.9,
			originalSize.Y.Offset
		)

		-- Spring physics for BOUNCY effect like a rock in water
		local stiffness = 400 -- How fast it tries to reach target
		local damping = 10 -- Very low = lots of bounces!

		local connection
		connection = RunService.RenderStepped:Connect(function(dt)
			-- CLAMP dt to prevent lag spike issues
			dt = math.min(dt, 0.1)

			-- Calculate distance to target
			local offsetX = targetSize.X.Scale - currentSize.x
			local offsetY = targetSize.Y.Scale - currentSize.y

			-- Spring force (pulls toward target)
			local forceX = offsetX * stiffness
			local forceY = offsetY * stiffness

			-- Damping force (slows down velocity)
			local dampingX = currentVelocity.x * damping
			local dampingY = currentVelocity.y * damping

			-- Update velocity with spring physics
			currentVelocity.x = currentVelocity.x + (forceX - dampingX) * dt
			currentVelocity.y = currentVelocity.y + (forceY - dampingY) * dt

			-- Update position based on velocity
			currentSize.x = currentSize.x + currentVelocity.x * dt
			currentSize.y = currentSize.y + currentVelocity.y * dt

			-- Apply to button
			v.Size = UDim2.new(currentSize.x, originalSize.X.Offset, currentSize.y, originalSize.Y.Offset)

			-- Stop when settled
			local distance = math.sqrt(offsetX ^ 2 + offsetY ^ 2)
			local speed = math.sqrt(currentVelocity.x ^ 2 + currentVelocity.y ^ 2)
			if distance < 0.001 and speed < 0.01 then
				currentSize.x = targetSize.X.Scale
				currentSize.y = targetSize.Y.Scale
				v.Size = targetSize
				currentVelocity.x = 0
				currentVelocity.y = 0
			end
		end)

		v.MouseEnter:Connect(function()
			isHovering = true
			sounds.InGameSounds.UISounds.ButtonHover:Play()
			targetSize = hoverSize
		end)

		v.MouseLeave:Connect(function()
			isHovering = false
			targetSize = originalSize
		end)

		v.MouseButton1Down:Connect(function()
			sounds.InGameSounds.UISounds.ButtonClick:Play()
			targetSize = clickSize
		end)

		v.MouseButton1Up:Connect(function()
			targetSize = originalSize
		end)
	else
		for _, v in pairs(gui:GetDescendants()) do
			if v:IsA("ImageButton") or v:IsA("TextButton") then
				local originalSize = v.Size
				local isHovering = false
				local targetSize = originalSize
				local currentVelocity = { x = 0, y = 0 }
				local currentSize = {
					x = originalSize.X.Scale,
					y = originalSize.Y.Scale,
				}

				local hoverSize = UDim2.new(
					originalSize.X.Scale * 1.08,
					originalSize.X.Offset,
					originalSize.Y.Scale * 1.08,
					originalSize.Y.Offset
				)
				local clickSize = UDim2.new(
					originalSize.X.Scale * 0.9,
					originalSize.X.Offset,
					originalSize.Y.Scale * 0.9,
					originalSize.Y.Offset
				)

				-- Spring physics for BOUNCY effect like a rock in water
				local stiffness = 400 -- How fast it tries to reach target
				local damping = 10 -- Very low = lots of bounces!

				local connection
				connection = RunService.RenderStepped:Connect(function(dt)
					-- CLAMP dt to prevent lag spike issues
					dt = math.min(dt, 0.1)

					-- Calculate distance to target
					local offsetX = targetSize.X.Scale - currentSize.x
					local offsetY = targetSize.Y.Scale - currentSize.y

					-- Spring force (pulls toward target)
					local forceX = offsetX * stiffness
					local forceY = offsetY * stiffness

					-- Damping force (slows down velocity)
					local dampingX = currentVelocity.x * damping
					local dampingY = currentVelocity.y * damping

					-- Update velocity with spring physics
					currentVelocity.x = currentVelocity.x + (forceX - dampingX) * dt
					currentVelocity.y = currentVelocity.y + (forceY - dampingY) * dt

					-- Update position based on velocity
					currentSize.x = currentSize.x + currentVelocity.x * dt
					currentSize.y = currentSize.y + currentVelocity.y * dt

					-- Apply to button
					v.Size = UDim2.new(currentSize.x, originalSize.X.Offset, currentSize.y, originalSize.Y.Offset)

					-- Stop when settled
					local distance = math.sqrt(offsetX ^ 2 + offsetY ^ 2)
					local speed = math.sqrt(currentVelocity.x ^ 2 + currentVelocity.y ^ 2)
					if distance < 0.001 and speed < 0.01 then
						currentSize.x = targetSize.X.Scale
						currentSize.y = targetSize.Y.Scale
						v.Size = targetSize
						currentVelocity.x = 0
						currentVelocity.y = 0
					end
				end)

				v.MouseEnter:Connect(function()
					isHovering = true
					sounds.InGameSounds.UISounds.ButtonHover:Play()
					targetSize = hoverSize
				end)

				v.MouseLeave:Connect(function()
					isHovering = false
					targetSize = originalSize
				end)

				v.MouseButton1Down:Connect(function()
					sounds.InGameSounds.UISounds.ButtonClick:Play()
					targetSize = clickSize
				end)

				v.MouseButton1Up:Connect(function()
					targetSize = originalSize
				end)
			end
		end
	end
end

-- function UIController.ExitVehicle()
-- 	local button = plr.PlayerGui.MainGameUi.DismountButtonFrame.DismountButton

-- 	button.MouseButton1Click:Connect(function()
-- 		VehicleController.Exit()
-- 	end)
-- end

-- function UIController.NitroVehicle()
-- 	local button = plr.PlayerGui.MainGameUi.NitroButtonFrame.NitroButton

-- 	button.MouseButton1Click:Connect(function()
-- 		VehicleController.Nitro()
-- 	end)
-- end

-- function UIController.MobileButtons()
-- 	local Jump = plr.PlayerGui.MainGameUi.DinoMobileButtons.Jump

-- 	Jump.MouseButton1Click:Connect(function()
-- 		VehicleController.Jump()
-- 	end)
-- end

function UIController.MenuCameraEffect(enabled)
	local camera = workspace.CurrentCamera

	local fade = plr.PlayerGui.MainGameUi.Fade

	local dof = lighting:FindFirstChildOfClass("DepthOfFieldEffect")
	if not dof then
		dof = Instance.new("DepthOfFieldEffect")
		dof.Parent = lighting
	end

	if enabled then
		local cameraTween = TweenService:Create(
			camera,
			TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ FieldOfView = 85 }
		)
		cameraTween:Play()

		local fadeTween = TweenService:Create(
			fade,
			TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ ImageTransparency = 0.65 }
		)

		fadeTween:Play()

		dof.Enabled = true
		local dofTween = TweenService:Create(dof, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			FocusDistance = 0,
			InFocusRadius = 0,
			NearIntensity = 1,
			FarIntensity = 1,
		})
		dofTween:Play()
	else
		local cameraTween = TweenService:Create(
			camera,
			TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ FieldOfView = 70 }
		)
		cameraTween:Play()

		local fadeTween = TweenService:Create(
			fade,
			TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ ImageTransparency = 1 }
		)

		fadeTween:Play()

		local dofTween = TweenService:Create(dof, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			FocusDistance = 0.05,
			InFocusRadius = 30,
			NearIntensity = 0,
			FarIntensity = 0,
		})
		dofTween:Play()

		dofTween.Completed:Connect(function()
			dof.Enabled = false
		end)
	end
end

-- Add this near the top with other variables
local currentOpenMenu = nil
local menuAnimationConnection = nil

-- Replace the MenuOpenClose function with this fixed version
function UIController.MenuOpenClose(Frame)
	-- Disconnect any existing animation to prevent interference
	if menuAnimationConnection then
		menuAnimationConnection:Disconnect()
		menuAnimationConnection = nil
	end

	-- If trying to open a menu while another is open, close the previous one first
	if currentOpenMenu and currentOpenMenu ~= Frame and currentOpenMenu.Visible then
		-- Reset size to original before closing
		local originalSize = currentOpenMenu:GetAttribute("OriginalSize")
		if originalSize then
			currentOpenMenu.Size = originalSize
		end
		currentOpenMenu.Visible = false
		UIController.MenuCameraEffect(false)
		ReplicatedStorage.Assets.Sounds.InGameSounds.UISounds.close:Play()
		currentOpenMenu = nil
		task.wait(0.1) -- Small delay for smoother transition
	end

	if Frame.Visible then
		-- Reset size to original before closing
		local originalSize = Frame:GetAttribute("OriginalSize")
		if originalSize then
			Frame.Size = originalSize
		end
		Frame.Visible = false
		ReplicatedStorage.Assets.Sounds.InGameSounds.UISounds.close:Play()
		UIController.MenuCameraEffect(false)
		currentOpenMenu = nil
		return
	end

	-- Store original size as attribute if not already stored
	if not Frame:GetAttribute("OriginalSize") then
		Frame:SetAttribute("OriginalSize", Frame.Size)
	end

	local originalSize = Frame:GetAttribute("OriginalSize")

	Frame.Visible = true
	currentOpenMenu = Frame
	ReplicatedStorage.Assets.Sounds.InGameSounds.UISounds.open:Play()
	UIController.MenuCameraEffect(true)

	local currentVelocity = { x = 0, y = 0 }
	local currentSize = {
		x = 0,
		y = 0,
	}

	Frame.Size = UDim2.fromScale(0, 0)

	local targetSize = originalSize

	local stiffness = 400
	local damping = 15

	menuAnimationConnection = RunService.RenderStepped:Connect(function(dt)
		dt = math.min(dt, 0.1)

		local offsetX = targetSize.X.Scale - currentSize.x
		local offsetY = targetSize.Y.Scale - currentSize.y

		local forceX = offsetX * stiffness
		local forceY = offsetY * stiffness

		local dampingX = currentVelocity.x * damping
		local dampingY = currentVelocity.y * damping

		currentVelocity.x = currentVelocity.x + (forceX - dampingX) * dt
		currentVelocity.y = currentVelocity.y + (forceY - dampingY) * dt

		currentSize.x = currentSize.x + currentVelocity.x * dt
		currentSize.y = currentSize.y + currentVelocity.y * dt

		-- Clamp size to prevent overshooting beyond reasonable bounds
		currentSize.x = math.max(0, math.min(currentSize.x, targetSize.X.Scale * 1.5))
		currentSize.y = math.max(0, math.min(currentSize.y, targetSize.Y.Scale * 1.5))

		Frame.Size = UDim2.new(currentSize.x, originalSize.X.Offset, currentSize.y, originalSize.Y.Offset)

		local distance = math.sqrt(offsetX ^ 2 + offsetY ^ 2)
		local speed = math.sqrt(currentVelocity.x ^ 2 + currentVelocity.y ^ 2)
		if distance < 0.001 and speed < 0.01 then
			currentSize.x = targetSize.X.Scale
			currentSize.y = targetSize.Y.Scale
			Frame.Size = targetSize
			menuAnimationConnection:Disconnect()
			menuAnimationConnection = nil
		end
	end)
end

function UIController.shopMenu()
	local gui = plr:WaitForChild("PlayerGui").MainGameUi
	local LeftContainer = gui.LeftButtons
	local shopContainer = gui.Shop

	LeftContainer.Shop.MouseButton1Click:Connect(function()
		UIController.MenuOpenClose(shopContainer)
	end)

	shopContainer.ShopMenu.Close.MouseButton1Click:Connect(function()
		UIController.MenuOpenClose(shopContainer)
	end)

	-- for _, v in pairs(shopContainer.ShopMenu.background:GetChildren()) do
	-- 	if v.Name == "buyables" then
	-- 		local function GetPrice(assetId: number)
	-- 			local asset = MarketplaceService:GetProductInfo(assetId, Enum.InfoType.Product)

	-- 			return asset.PriceInRobux
	-- 		end

	-- 		local RobuxPrice = GetPrice(v:GetAttribute("ID"))

	-- 		v.TextButton.Text = RobuxPrice .. " R$"

	-- 		v.TextButton.MouseButton1Click:Connect(function()
	-- 			local productId = v:GetAttribute("ID")
	-- 			MarketplaceService:PromptProductPurchase(plr, productId)
	-- 		end)
	-- 	end
	-- end
end

function UIController.IndexMenu()
	local gui = plr:WaitForChild("PlayerGui").MainGameUi
	local LeftContainer = gui.LeftButtons
	local IndexContainer = gui.Index

	LeftContainer.Index.MouseButton1Click:Connect(function()
		UIController.MenuOpenClose(IndexContainer)
	end)

	IndexContainer.IndexMenu.Close.MouseButton1Click:Connect(function()
		UIController.MenuOpenClose(IndexContainer)
	end)
end

function UIController.Shockwave(uiElement)
	if not uiElement then
		warn("Shockwave: No UI element provided")
		return
	end

	local gui = plr:WaitForChild("PlayerGui"):WaitForChild("MainGameUi")

	local absPos = uiElement.AbsolutePosition
	local absSize = uiElement.AbsoluteSize

	local centerX = absPos.X + (absSize.X / 2)
	local centerY = absPos.Y + (absSize.Y / 2)

	local shockwave = Instance.new("ImageLabel")
	shockwave.Name = "Shockwave"
	shockwave.AnchorPoint = Vector2.new(0.5, 0.5)
	shockwave.Position = UDim2.fromOffset(centerX, centerY)
	shockwave.Size = UDim2.fromOffset(0, 0)
	shockwave.BackgroundTransparency = 1
	shockwave.Image = "rbxassetid://2916153928"
	shockwave.ImageTransparency = 0
	shockwave.ZIndex = 1000
	shockwave.Parent = gui

	local maxSize = 500
	local duration = 0.8
	local duration2 = 1.5

	local tweenInfo = TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local tweenInfo2 = TweenInfo.new(duration2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	local tween = TweenService:Create(shockwave, tweenInfo, {
		Size = UDim2.fromOffset(maxSize, maxSize),
		ImageTransparency = 1,
	})

	local tween2 = TweenService:Create(shockwave, tweenInfo2, {
		ImageTransparency = 1,
	})

	tween:Play()
	tween2:Play()

	tween2.Completed:Connect(function()
		shockwave:Destroy()
	end)
end

local hasFavorited = false

function UIController.PreloadUIAssets()
	local gui = plr:WaitForChild("PlayerGui"):WaitForChild("MainGameUi")
	local assetsToPreload = {}

	for _, descendant in pairs(gui:GetDescendants()) do
		if descendant:IsA("ImageLabel") or descendant:IsA("ImageButton") then
			if descendant.Image ~= "" then
				table.insert(assetsToPreload, descendant.Image)
			end
		elseif descendant:IsA("Decal") then
			if descendant.Texture ~= "" then
				table.insert(assetsToPreload, descendant.Texture)
			end
		end
	end

	if #assetsToPreload > 0 then
		ContentProvider:PreloadAsync(assetsToPreload)
		print("Preloaded " .. #assetsToPreload .. " UI assets")
	end
end

-- function UIController.SpawnDino()
-- 	local gui = plr.PlayerGui.MainGameUi.LeftFrame.SpawnDino

-- 	gui.MouseButton1Click:Connect(function()
-- 		VehicleController.SpawnDino()
-- 	end)
-- end

function UIController.Handler()
	UIController.PreloadUIAssets()
	UIController.buttonInteraction()

	-- UIController.shopMenu()
	-- UIController.IndexMenu()

	-- UIController.ExitVehicle()
	-- UIController.NitroVehicle()
	-- UIController.MobileButtons()
	-- UIController.SavePoint()
	-- UIController.DinoMenu()
	-- UIController.SpinMenu()
	-- UIController.WorldsMenu()
	-- task.delay(0.3, function()
	-- 	UIController.MoneyListener()
	-- end)

	-- UIController.shopMenu()
	-- UIController.CharacterListener()
	-- UIController.ValueListener()

	-- task.spawn(function()
	-- 	while true do
	-- 		task.wait(150) -- 3 minuteslocal moneytext = plr.PlayerGui.MainGameUi.Hud.LeftContainer.Money.MoneyText
	-- 		UIController.PromptFavoriteGame()
	-- 	end
	-- end)
end

return UIController
