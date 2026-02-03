local Replicated = game:GetService("ReplicatedStorage")

for _, v in pairs(Replicated.Controllers:GetChildren()) do
	if v:IsA("ModuleScript") then
		print(v, "module")
		require(v).Handler()
	end
end
