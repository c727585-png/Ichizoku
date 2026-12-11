-- Display copy for the mannequin (EditableMesh content does not replicate or save).
-- Waits until the mannequin has loaded on this client before building it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local rig = workspace:WaitForChild("VAIROTH_R6Base", 30)
if rig and rig:WaitForChild("HumanoidRootPart", 30) and rig:WaitForChild("Torso", 30) then
	require(ReplicatedStorage:WaitForChild("RibcageBuilder")).build()
end
