local ProximityController = {}

local MarketplaceService = game:GetService("MarketplaceService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")
local UIController = require(script.Parent.UIController)

local camera = workspace.CurrentCamera

local plr = Players.LocalPlayer
local plrGui = plr:WaitForChild("PlayerGui")
local CustomPrompt = ReplicatedStorage.Assets.VFX.Prompt

local VehicleServiceEvent = ReplicatedStorage.RemoteEvents.VehicleService

local activePrompts = {}

function ProximityController.GetScreenGui()
	local screenGui = plrGui:FindFirstChild("ProximityPrompts")
	if not screenGui then
		screenGui = Instance.new("ScreenGui")
		screenGui.Name = "ProximityPrompts"
		screenGui.ResetOnSpawn = false
		screenGui.Parent = plrGui
	end
	return screenGui
end

local function Fade(guiProp, enabled, callback)
	local tweens = {}
	local completedCount = 0

	local function onTweenCompleted()
		completedCount += 1
		if completedCount == #tweens and not enabled then
			guiProp.Enabled = false
			if callback then
				callback()
			end
		end
	end

	guiProp.Enabled = true

	for _, descendant in ipairs(guiProp:GetDescendants()) do
		if descendant:GetAttribute("Fadeable") then
			local props = {}
			if descendant:IsA("TextLabel") or descendant:IsA("TextButton") then
				props.TextTransparency = enabled and 0 or 1
			elseif descendant:IsA("ImageLabel") or descendant:IsA("ImageButton") then
				props.ImageTransparency = enabled and 0 or 1
			elseif descendant:IsA("Frame") then
				props.BackgroundTransparency = enabled and 0 or 1
			end

			if next(props) then
				local tween = TweenService:Create(descendant, TweenInfo.new(enabled and 0.2 or 0.3), props)
				tween.Completed:Connect(onTweenCompleted)
				tween:Play()
				table.insert(tweens, tween)
			end
		end
	end

	if #tweens == 0 and not enabled and callback then
		guiProp.Enabled = false
		callback()
	end
end

function ProximityController.RemovePrompt(prompt)
	local entry = activePrompts[prompt]
	if entry then
		Fade(entry.UI, false, function()
			if entry.UI then
				entry.UI:Destroy()
			end
		end)

		for _, conn in pairs(entry.Connections) do
			if conn.Disconnect then
				conn:Disconnect()
			end
		end

		activePrompts[prompt] = nil
	end
end

function ProximityController.CreatePrompt(prompt, inputType, gui)
	if activePrompts[prompt] then
		return
	end

	local promptUI = CustomPrompt:Clone()
	promptUI.Name = prompt.Parent.Name
	promptUI.Adornee = prompt.Parent
	promptUI.Parent = gui

	local inputFrame = promptUI.Frame.InputFrame.Frame
	if inputType == Enum.ProximityPromptInputType.Touch then
		inputFrame.ButtonImage.Image = "rbxasset://textures/ui/Controls/TouchTapIcon.png"
		inputFrame.ButtonText.Visible = false
	elseif inputType == Enum.ProximityPromptInputType.Gamepad then
		inputFrame.ButtonImage.Image = "rbxasset://textures/ui/Controls/DefaultController/"
			.. prompt.GamepadKeyCode.Name
			.. "@2x.png"
		inputFrame.ButtonText.Visible = false
	elseif inputType == Enum.ProximityPromptInputType.Keyboard then
		inputFrame.ButtonText.Text = prompt.KeyboardKeyCode.Name
	end

	promptUI.Frame.TextFrame.ActionText.Text = prompt.ActionText

	local connections = {}

	table.insert(
		connections,
		promptUI.TextButton.InputBegan:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				prompt:InputHoldBegin()
			end
		end)
	)

	table.insert(
		connections,
		promptUI.TextButton.InputEnded:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				prompt:InputHoldEnd()
			end
		end)
	)

	Fade(promptUI, true)

	activePrompts[prompt] = {
		UI = promptUI,
		Connections = connections,
		Debounce = false,
	}
end

function ProximityController.Interaction(prompt)
	local entry = activePrompts[prompt]
	if not entry or entry.Debounce then
		return
	end

	entry.Debounce = true

	local promptUI = entry.UI
	local originalSize = promptUI.Frame.Size
	local clickSize = UDim2.new(
		originalSize.X.Scale * 0.95,
		originalSize.X.Offset,
		originalSize.Y.Scale * 0.95,
		originalSize.Y.Offset
	)

	local tweenInfo = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local tweenShrink = TweenService:Create(promptUI.Frame, tweenInfo, { Size = clickSize })
	local tweenExpand = TweenService:Create(promptUI.Frame, tweenInfo, { Size = originalSize })

	tweenShrink:Play()
	tweenShrink.Completed:Connect(function()
		tweenExpand:Play()
		tweenExpand.Completed:Connect(function()
			entry.Debounce = false
		end)
	end)
end

function ProximityController.Handler()
	ProximityPromptService.PromptShown:Connect(function(prompt, inputType)
		if prompt.Style ~= Enum.ProximityPromptStyle.Custom then
			return
		end

		local gui = ProximityController.GetScreenGui()
		ProximityController.CreatePrompt(prompt, inputType, gui)
	end)

	ProximityPromptService.PromptHidden:Connect(function(prompt)
		if prompt.Style ~= Enum.ProximityPromptStyle.Custom then
			return
		end

		ProximityController.RemovePrompt(prompt)
	end)

	ProximityPromptService.PromptTriggered:Connect(function(prompt)
		ProximityController.Interaction(prompt)

		if prompt:GetAttribute("type") then
			local type = prompt:GetAttribute("type")

			if type == "vehicle" then
				print("?")
				VehicleServiceEvent:FireServer({ action = "GetIn", prompt = prompt })
			elseif type == "garage" then
				local menuFrame = plr.PlayerGui.MainGameUi.DinoEquipGUIFrame

				local dof = lighting:FindFirstChildOfClass("DepthOfFieldEffect")
				if not dof then
					dof = Instance.new("DepthOfFieldEffect")
					dof.Parent = lighting
				end

				if not menuFrame.Visible then
					TweenService:Create(
						plr.PlayerGui.MainGameUi.RightFrame,
						TweenInfo.new(1, Enum.EasingStyle.Quint),
						{ Position = UDim2.fromScale(1.3, 0.5) }
					):Play()

					UIController.MenuOpenClose(menuFrame)

					local dofTween =
						TweenService:Create(dof, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
							FocusDistance = 0.05,
							InFocusRadius = 30,
							NearIntensity = 0,
							FarIntensity = 0,
						})
					dofTween:Play()

					TweenService:Create(
						plr.PlayerGui.MainGameUi.BlackScreen,
						TweenInfo.new(0.5, Enum.EasingStyle.Quint),
						{ BackgroundTransparency = 0 }
					):Play()

					task.delay(0.5, function()
						camera.CameraType = Enum.CameraType.Scriptable
						camera.CFrame = workspace.Garage.Cam.CFrame

						TweenService:Create(
							plr.PlayerGui.MainGameUi.BlackScreen,
							TweenInfo.new(0.4, Enum.EasingStyle.Quint),
							{ BackgroundTransparency = 1 }
						):Play()
					end)
				end
			end
		end
	end)
end

return ProximityController
