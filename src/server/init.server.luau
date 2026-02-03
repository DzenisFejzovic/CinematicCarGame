for _, v in pairs(script.Parent.Services:GetChildren()) do
	if v:IsA("ModuleScript") then
		require(v).Handler()
		print(v)
	end
end
