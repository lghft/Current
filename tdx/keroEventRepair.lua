-- Kero | TDX Auto Repair & Rebuild (Shield Towers + Main Base + Turrets)
-- Zero outgoing hooks. Uses live ProximityPrompts + MapEntityClass.

if not game:IsLoaded() then
	game.Loaded:Wait()
end

local Env = type(getgenv) == "function" and getgenv() or _G
if Env.KeroTDXRepair and type(Env.KeroTDXRepair.Destroy) == "function" then
	pcall(Env.KeroTDXRepair.Destroy)
end

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")

local SETTINGS_FOLDER = "KeroTDXRepair"
local SETTINGS_PATH = SETTINGS_FOLDER .. "/Settings.json"
local UI_WIDTH = 290
local UI_HEIGHT = 406

local Priorities = { "Shield First", "Main Base First", "Lowest HP%" }

local S = {
	RepairShield = true,
	RepairBase = true,
	RepairTurrets = false,
	RebuildTurrets = true,
	Priority = "Shield First",
	ReturnAfter = true,
	AutoAimCamera = true,
	PosX = nil,
	PosY = nil,
}

local H = {
	Running = true,
	Settings = S,
	SettingsPath = SETTINGS_PATH,
	Status = "Ready",
	ActivePrompt = nil,
	ActiveKey = nil,
	ActiveId = nil,
	ActiveMode = nil,
	HoldStartedAt = 0,
	LastProgressAt = 0,
	LastEffectiveHp = nil,
	SavedCFrame = nil,
	SavedCamCFrame = nil,
	ShownPrompts = setmetatable({}, { __mode = "k" }),
	Connections = {},
	Gui = nil,
	MEC = nil,
	LastMECTry = 0,
}
Env.KeroTDXRepair = H

local function GetPlayer()
	return Players.LocalPlayer
end

local function IsFiniteNumber(v)
	return type(v) == "number" and v == v and v > -1e9 and v < 1e9
end

local function SaveSettings()
	pcall(function()
		if type(writefile) ~= "function" then
			return
		end
		if type(isfolder) == "function" and type(makefolder) == "function" then
			if not isfolder(SETTINGS_FOLDER) then
				makefolder(SETTINGS_FOLDER)
			end
		end
		local payload = {
			RepairShield = S.RepairShield == true,
			RepairBase = S.RepairBase == true,
			RepairTurrets = S.RepairTurrets == true,
			RebuildTurrets = S.RebuildTurrets == true,
			Priority = S.Priority,
			ReturnAfter = S.ReturnAfter == true,
			AutoAimCamera = S.AutoAimCamera == true,
			PosX = IsFiniteNumber(S.PosX) and math.round(S.PosX) or nil,
			PosY = IsFiniteNumber(S.PosY) and math.round(S.PosY) or nil,
		}
		writefile(SETTINGS_PATH, HttpService:JSONEncode(payload))
	end)
end

local function LoadSettings()
	local loaded = false
	pcall(function()
		if type(isfile) ~= "function" or type(readfile) ~= "function" then
			return
		end
		if not isfile(SETTINGS_PATH) then
			return
		end
		local raw = readfile(SETTINGS_PATH)
		if type(raw) ~= "string" or raw == "" then
			return
		end
		local data = HttpService:JSONDecode(raw)
		if type(data) ~= "table" then
			return
		end
		for _, k in ipairs({ "RepairShield", "RepairBase", "RepairTurrets", "RebuildTurrets", "ReturnAfter", "AutoAimCamera" }) do
			if type(data[k]) == "boolean" then
				S[k] = data[k]
			end
		end
		if type(data.Priority) == "string" and table.find(Priorities, data.Priority) then
			S.Priority = data.Priority
		end
		if IsFiniteNumber(data.PosX) then
			S.PosX = data.PosX
		end
		if IsFiniteNumber(data.PosY) then
			S.PosY = data.PosY
		end
		loaded = true
	end)
	if not loaded then
		SaveSettings()
	end
end

H.SaveSettings = SaveSettings
H.LoadSettings = LoadSettings

local function Connect(sig, fn)
	if not sig or not sig.Connect then
		return nil
	end
	local ok, conn = pcall(sig.Connect, sig, fn)
	if ok and conn then
		H.Connections[#H.Connections + 1] = conn
		return conn
	end
	return nil
end

local function GetRoot()
	local lp = GetPlayer()
	local char = lp and lp.Character
	if not char then
		return nil, nil
	end
	local hrp = char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hrp or (hum and hum.Health <= 0) then
		return nil, nil
	end
	return hrp, hum
end

local function GetMEC()
	if type(H.MEC) == "table" and type(H.MEC.GetMapEntities) == "function" then
		return H.MEC
	end
	local now = os.clock()
	if H.LastMECTry > 0 and (now - H.LastMECTry) < 1.0 then
		return nil
	end
	H.LastMECTry = now

	local lp = GetPlayer()
	if not lp then
		return nil
	end
	local ps = lp:FindFirstChild("PlayerScripts")
	local cl = ps and ps:FindFirstChild("Client")
	local gc = cl and cl:FindFirstChild("GameClass")
	local m = gc and gc:FindFirstChild("MapEntityClass")
	if not m then
		return nil
	end

	local ok, req = pcall(require, m)
	if ok and type(req) == "table" and type(req.GetMapEntities) == "function" then
		H.MEC = req
		return req
	end

	-- Fallback for executors requiring identity 2 for game ModuleScripts
	if type(setthreadidentity) == "function" then
		local prevId = nil
		if type(getthreadidentity) == "function" then
			local gOk, gVal = pcall(getthreadidentity)
			if gOk then
				prevId = gVal
			end
		end
		pcall(setthreadidentity, 2)
		ok, req = pcall(require, m)
		pcall(setthreadidentity, prevId or 8)
		if ok and type(req) == "table" and type(req.GetMapEntities) == "function" then
			H.MEC = req
			return req
		end
	end

	return nil
end

local function GetMapEntitiesFolder()
	local g = Workspace:FindFirstChild("Game")
	return g and g:FindFirstChild("MapEntities") or nil
end

local function GetPromptsFolder()
	local g = Workspace:FindFirstChild("Game")
	local m = g and g:FindFirstChild("Map")
	return m and m:FindFirstChild("ProximityPrompts") or nil
end

local function ClassifyTarget(partName, repairId, objectText)
	local p = tostring(partName or "")
	local id = tostring(repairId or "")
	local obj = tostring(objectText or ""):lower()
	if id == "HQ" or p:find("HQ", 1, true) or obj:find("hq", 1, true) or obj:find("base", 1, true) then
		return "Base"
	end
	if id:find("Shield", 1, true) or p:find("Shield", 1, true) or obj:find("shield", 1, true) then
		return "Shield"
	end
	return "Turret"
end

local function CategoryEnabled(cat)
	if cat == "Shield" then
		return S.RepairShield == true
	elseif cat == "Base" then
		return S.RepairBase == true
	elseif cat == "Turret" then
		return S.RepairTurrets == true
	end
	return false
end

local function FormatNum(n)
	n = tonumber(n) or 0
	if n >= 1000000 then
		return string.format("%.2fM", n / 1000000)
	elseif n >= 1000 then
		return string.format("%.1fK", n / 1000)
	end
	return tostring(math.floor(n + 0.5))
end

local function MatchEntityForPos(pos, liveEntities)
	if not liveEntities then
		return nil
	end
	local best, bestDist = nil, 15
	for _, ent in pairs(liveEntities) do
		if type(ent) == "table" and ent.Position then
			local dx = ent.Position.X - pos.X
			local dz = ent.Position.Z - pos.Z
			local d = math.sqrt(dx * dx + dz * dz)
			if d < bestDist then
				bestDist = d
				best = ent
			end
		end
	end
	return best
end

local function ReadHealthPair(hh)
	if not hh then
		return nil, nil
	end
	local hp, maxHp = nil, nil
	local okHp, vHp = pcall(function()
		if type(hh.GetHealth) == "function" then
			return hh:GetHealth()
		end
		return hh.Health
	end)
	if okHp then
		hp = tonumber(vHp)
	end
	local okMax, vMax = pcall(function()
		if type(hh.GetMaxHealth) == "function" then
			return hh:GetMaxHealth()
		end
		return hh.MaxHealth
	end)
	if okMax then
		maxHp = tonumber(vMax)
	end
	return hp, maxHp
end

function H.ScanTargets()
	local pf = GetPromptsFolder()
	if not pf then
		return {}
	end
	local mec = GetMEC()
	local liveEntities = nil
	if mec and type(mec.GetMapEntities) == "function" then
		local ok, res = pcall(mec.GetMapEntities)
		if ok and type(res) == "table" then
			liveEntities = res
		end
	end

	local targets = {}
	for _, part in ipairs(pf:GetChildren()) do
		if part:IsA("BasePart") then
			local pp = part:FindFirstChildOfClass("ProximityPrompt")
			if pp then
				local pType = tostring(pp:GetAttribute("PromptType") or "")
				local action = tostring(pp.ActionText or "")
				if pType == "RepairMapEntity" or action:lower():find("repair", 1, true) then
					local repairId = tostring(pp:GetAttribute("MapEntityRepairId") or part.Name)
					local objText = tostring(pp.ObjectText or part.Name)
					local cat = ClassifyTarget(part.Name, repairId, objText)
					local ent = MatchEntityForPos(part.Position, liveEntities)
					local hh = ent and ent.HealthHandler or nil
					local hp, maxHp = ReadHealthPair(hh)
					local shield = ent and tonumber(ent.ShieldHealth) or nil
					local maxShield = ent and tonumber(ent.MaxShieldHealth) or nil
					local hpPct = (hp and maxHp and maxHp > 0) and math.clamp(hp / maxHp * 100, 0, 100) or 100
					local shieldPct = (shield and maxShield and maxShield > 0) and math.clamp(shield / maxShield * 100, 0, 100) or nil
					local effPct = shieldPct and math.min(hpPct, shieldPct) or hpPct
					local effHp = (hp or 0) + (shield or 0)

					local isAlive = nil
					if ent ~= nil and type(ent.IsAlive) == "boolean" then
						isAlive = ent.IsAlive
					end

					local reb = ent and ent.RebuildHandler or nil
					local canRebuild = (ent and ent.Config and (tonumber(ent.Config.RebuildTime) or 0) > 0) or (reb ~= nil)
					local isRebuilding = false
					local rebuildProg = nil
					local rebuildTimeLeft = nil
					if reb then
						local okR, rVal = pcall(function()
							return reb:IsRebuilding() == true
						end)
						if okR then
							isRebuilding = rVal
						end
						local okP, pVal = pcall(function()
							return reb:GetProgress()
						end)
						if okP and type(pVal) == "number" then
							rebuildProg = pVal
						end
						rebuildTimeLeft = tonumber(reb.TimeLeft)
					end
					local needsRebuild = (cat == "Turret") and canRebuild and (isAlive == false or isRebuilding)

					targets[#targets + 1] = {
						key = part.Name,
						id = repairId,
						label = objText .. (repairId:match("%d+") and (" " .. repairId:match("%d+")) or ""),
						category = cat,
						part = part,
						prompt = pp,
						pos = part.Position,
						maxDist = tonumber(pp.MaxActivationDistance) or 15,
						enabled = pp.Enabled == true,
						hp = hp,
						maxHp = maxHp,
						hpPct = hpPct,
						shield = shield,
						maxShield = maxShield,
						shieldPct = shieldPct,
						effPct = effPct,
						effHp = effHp,
						isAlive = isAlive,
						canRebuild = canRebuild,
						isRebuilding = isRebuilding,
						rebuildProg = rebuildProg,
						rebuildTimeLeft = rebuildTimeLeft,
						needsRebuild = needsRebuild,
					}
				end
			end
		end
	end

	table.sort(targets, function(a, b)
		if a.category ~= b.category then
			local order = { Base = 1, Shield = 2, Turret = 3 }
			return (order[a.category] or 9) < (order[b.category] or 9)
		end
		return a.key < b.key
	end)
	return targets
end

local function IsSpotClear(pos, meFolder, overlapParams)
	if not meFolder then
		return true
	end
	local boxCF = CFrame.new(pos.X, pos.Y + 0.2, pos.Z)
	local parts = Workspace:GetPartBoundsInBox(boxCF, Vector3.new(2.5, 4.5, 2.5), overlapParams)
	for _, p in ipairs(parts) do
		if p:IsA("BasePart") and p.CanCollide then
			return false
		end
	end
	return true
end

function H.FindSafePosition(target, mode)
	local promptPos = target.pos
	local maxDist = math.max(8, target.maxDist or 15)
	local idealR
	local radii

	if target.category == "Base" then
		idealR = math.clamp(18, 10, maxDist - 3.5)
		radii = { idealR }
		local rHigh = math.min(maxDist - 2.6, idealR + 2.5)
		if rHigh > idealR + 0.5 then
			radii[#radii + 1] = rHigh
		end
		local rLow = math.max(6, idealR - 2.5)
		if rLow < idealR - 0.5 then
			radii[#radii + 1] = rLow
		end
	elseif target.category == "Shield" then
		idealR = math.clamp(14.5, 10, maxDist - 3.5)
		radii = { idealR }
		local rHigh = math.min(maxDist - 2.6, idealR + 2.5)
		if rHigh > idealR + 0.5 then
			radii[#radii + 1] = rHigh
		end
		local rLow = math.max(6, idealR - 2.5)
		if rLow < idealR - 0.5 then
			radii[#radii + 1] = rLow
		end
	else
		-- Turret (Repair or Rebuild): stay close inside both prompt and rebuild radius
		idealR = math.clamp(8.5, 5.5, math.min(11.5, maxDist - 3.0))
		local rHigh = math.min(maxDist - 2.6, 11.5)
		radii = { idealR, 6.5 }
		if rHigh > idealR + 0.5 then
			radii[#radii + 1] = rHigh
		end
	end

	local toCenter = Vector3.new(28 - promptPos.X, 0, 180 - promptPos.Z)
	local prefDir = toCenter.Magnitude > 0.1 and toCenter.Unit or Vector3.new(0, 0, -1)

	local meFolder = GetMapEntitiesFolder()
	local lp = GetPlayer()
	local char = lp and lp.Character
	local gameFolder = Workspace:FindFirstChild("Game")
	local rayExclude = {}
	if char then
		rayExclude[#rayExclude + 1] = char
	end
	if meFolder then
		rayExclude[#rayExclude + 1] = meFolder
	end
	if gameFolder then
		local enemies = gameFolder:FindFirstChild("Enemies")
		local towers = gameFolder:FindFirstChild("Towers")
		if enemies then
			rayExclude[#rayExclude + 1] = enemies
		end
		if towers then
			rayExclude[#rayExclude + 1] = towers
		end
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = rayExclude

	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Include
	overlapParams.FilterDescendantsInstances = meFolder and { meFolder } or {}

	local angles = { 0, 45, -45, 90, -90, 135, -135, 180 }
	local baseAngle = math.atan2(prefDir.Z, prefDir.X)
	for _, r in ipairs(radii) do
		for _, deg in ipairs(angles) do
			local ang = baseAngle + math.rad(deg)
			local cx = promptPos.X + math.cos(ang) * r
			local cz = promptPos.Z + math.sin(ang) * r
			local rayOrigin = Vector3.new(cx, promptPos.Y + 25, cz)
			local hit = Workspace:Raycast(rayOrigin, Vector3.new(0, -60, 0), rayParams)
			local groundY = hit and hit.Position.Y or (promptPos.Y - 3)
			local candPos = Vector3.new(cx, groundY + 3.2, cz)
			if (candPos - promptPos).Magnitude <= maxDist - 2.2 then
				if IsSpotClear(candPos, meFolder, overlapParams) then
					return candPos
				end
			end
		end
	end

	return Vector3.new(promptPos.X, promptPos.Y + 3, promptPos.Z) + prefDir * math.max(5.5, maxDist - 4)
end

function H.ReleaseHold()
	if H.ActivePrompt then
		local p = H.ActivePrompt
		pcall(function()
			p:InputHoldEnd()
		end)
	end
	H.ActivePrompt = nil
	H.ActiveKey = nil
	H.ActiveId = nil
	H.ActiveMode = nil
	H.HoldStartedAt = 0
	H.LastProgressAt = 0
	H.LastEffectiveHp = nil
end

local function ReturnToSavedSpot()
	if not S.ReturnAfter then
		H.SavedCFrame = nil
		H.SavedCamCFrame = nil
		return
	end
	if H.SavedCFrame then
		local root = GetRoot()
		if root then
			pcall(function()
				root.CFrame = H.SavedCFrame
				root.AssemblyLinearVelocity = Vector3.zero
			end)
		end
		H.SavedCFrame = nil
	end
	if H.SavedCamCFrame then
		local cam = Workspace.CurrentCamera
		if cam then
			pcall(function()
				cam.CFrame = H.SavedCamCFrame
			end)
		end
		H.SavedCamCFrame = nil
	end
end

local function IsTargetOnScreen(pos)
	local cam = Workspace.CurrentCamera
	if not cam then
		return false
	end
	local vp, onScreen = cam:WorldToViewportPoint(pos)
	if not onScreen or vp.Z <= 0 then
		return false
	end
	local size = cam.ViewportSize
	return vp.X >= 20 and vp.X <= (size.X - 20) and vp.Y >= 20 and vp.Y <= (size.Y - 20)
end

local function AimCameraAt(targetPos, safePos)
	if not S.AutoAimCamera then
		return
	end
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	if not H.SavedCamCFrame then
		H.SavedCamCFrame = cam.CFrame
	end
	local mid = safePos:Lerp(targetPos, 0.65)
	local outDir = Vector3.new(safePos.X - targetPos.X, 0, safePos.Z - targetPos.Z)
	outDir = outDir.Magnitude > 0.1 and outDir.Unit or Vector3.new(0, 0, -1)
	local camDist = math.clamp((cam.CFrame.Position - safePos).Magnitude, 16, 38)
	local camPos = mid + outDir * (camDist * 0.72) + Vector3.new(0, math.max(9, camDist * 0.60), 0)
	pcall(function()
		cam.CFrame = CFrame.new(camPos, mid)
	end)
end

local function WaitForPromptShown(prompt, timeoutSec)
	local deadline = os.clock() + (timeoutSec or 0.28)
	while H.Running and prompt and prompt.Parent and prompt.Enabled do
		if H.ShownPrompts[prompt] then
			return true
		end
		if os.clock() >= deadline then
			return false
		end
		RunService.RenderStepped:Wait()
	end
	return false
end

local function TierOf(cat)
	if S.Priority == "Shield First" then
		if cat == "Shield" then
			return 1
		elseif cat == "Base" then
			return 2
		end
		return 3
	elseif S.Priority == "Main Base First" then
		if cat == "Base" then
			return 1
		elseif cat == "Shield" then
			return 2
		end
		return 3
	end
	return 1
end

local function PickTarget(targets)
	local candidates = {}
	for _, t in ipairs(targets) do
		if t.enabled and CategoryEnabled(t.category) then
			candidates[#candidates + 1] = {
				target = t,
				mode = "Repair",
				tier = TierOf(t.category),
				score = t.effPct,
			}
		elseif t.needsRebuild and S.RebuildTurrets then
			candidates[#candidates + 1] = {
				target = t,
				mode = "Rebuild",
				tier = TierOf(t.category),
				score = (t.rebuildProg or 0) * 100,
			}
		end
	end
	if #candidates == 0 then
		return nil, nil
	end

	table.sort(candidates, function(a, b)
		if a.tier ~= b.tier then
			return a.tier < b.tier
		end
		if math.abs(a.score - b.score) > 0.05 then
			return a.score < b.score
		end
		if a.mode ~= b.mode then
			return a.mode == "Repair"
		end
		return a.target.key < b.target.key
	end)

	local best = candidates[1]
	-- 5% hysteresis to avoid flickering between two nearly equal targets in the same tier
	if H.ActiveKey and (best.target.key ~= H.ActiveKey or best.mode ~= H.ActiveMode) then
		for _, c in ipairs(candidates) do
			if c.target.key == H.ActiveKey and c.mode == H.ActiveMode and c.tier == best.tier then
				if (c.score - best.score) < 5 then
					return c.target, c.mode
				end
				break
			end
		end
	end
	return best.target, best.mode
end

function H.Step()
	if not H.Running then
		return
	end
	local targets = H.ScanTargets()
	H.LastTargets = targets

	if #targets == 0 then
		if H.ActiveKey or H.ActivePrompt then
			H.ReleaseHold()
		end
		H.Status = "Waiting for repairable map..."
		return
	end

	local anyEnabled = S.RepairShield or S.RepairBase or S.RepairTurrets or S.RebuildTurrets
	local pick, mode = nil, nil
	if anyEnabled then
		pick, mode = PickTarget(targets)
	end

	if not pick then
		if H.ActiveKey or H.ActivePrompt then
			H.ReleaseHold()
			ReturnToSavedSpot()
		end
		if not anyEnabled then
			H.Status = "Paused (all toggles OFF)"
		else
			local anyDown = false
			for _, t in ipairs(targets) do
				if CategoryEnabled(t.category) and t.isAlive == false then
					anyDown = true
					break
				end
			end
			H.Status = anyDown and "Idle — target(s) down" or "Idle — all enabled targets OK"
		end
		return
	end

	local root = GetRoot()
	if not root then
		if H.ActiveKey or H.ActivePrompt then
			H.ReleaseHold()
		end
		H.Status = "Waiting for character..."
		return
	end

	local now = os.clock()
	local switching = (H.ActiveKey ~= pick.key) or (H.ActiveMode ~= mode)
	local dist = (root.Position - pick.pos).Magnitude

	if mode == "Rebuild" then
		local outOfRange = dist > math.min(12, math.max(8, pick.maxDist - 2.5))
		if switching or outOfRange then
			if switching and H.ActivePrompt then
				H.ReleaseHold()
			end
			if not H.SavedCFrame then
				H.SavedCFrame = root.CFrame
			end
			local safePos = H.FindSafePosition(pick, "Rebuild")
			pcall(function()
				local lookAt = Vector3.new(pick.pos.X, safePos.Y, pick.pos.Z)
				root.CFrame = CFrame.new(safePos, lookAt)
				root.AssemblyLinearVelocity = Vector3.zero
			end)
			H.ActiveKey = pick.key
			H.ActiveId = pick.id
			H.ActiveMode = "Rebuild"
		end

		if not H.Running then
			return
		end

		-- If server enables a prompt for rebuild, hold it; otherwise just stay close
		if pick.prompt and pick.prompt.Parent and pick.prompt.Enabled then
			if H.ActivePrompt ~= pick.prompt then
				if H.ActivePrompt then
					pcall(function()
						H.ActivePrompt:InputHoldEnd()
					end)
				end
				pcall(function()
					pick.prompt:InputHoldBegin()
				end)
				H.ActivePrompt = pick.prompt
				H.HoldStartedAt = now
			end
		elseif H.ActivePrompt then
			pcall(function()
				H.ActivePrompt:InputHoldEnd()
			end)
			H.ActivePrompt = nil
		end

		local progPct = math.clamp((pick.rebuildProg or 0) * 100, 0, 100)
		if pick.rebuildTimeLeft and pick.rebuildTimeLeft > 0 then
			H.Status = string.format("Rebuilding %s (%.0f%% | %.0fs)", pick.label, progPct, pick.rebuildTimeLeft)
		else
			H.Status = string.format("Rebuilding %s (%.0f%%)", pick.label, progPct)
		end
		return
	end

	-- mode == "Repair"
	local outOfRange = dist > math.max(5, pick.maxDist - 2.2)

	-- Detect stalled repair (HP/Shield unchanged for 2.5s while prompt is still enabled)
	local stalled = false
	if not switching and not outOfRange then
		if H.LastEffectiveHp == nil or pick.effHp > H.LastEffectiveHp + 0.5 then
			H.LastEffectiveHp = pick.effHp
			H.LastProgressAt = now
		elseif (now - H.LastProgressAt) >= 2.5 then
			stalled = true
		end
	end

	local offScreen = S.AutoAimCamera and not IsTargetOnScreen(pick.pos)
	local promptHidden = S.AutoAimCamera and not H.ShownPrompts[pick.prompt]

	if switching or outOfRange or stalled or H.ActivePrompt ~= pick.prompt or offScreen then
		if switching and H.ActivePrompt then
			H.ReleaseHold()
		elseif stalled and H.ActivePrompt then
			pcall(function()
				H.ActivePrompt:InputHoldEnd()
			end)
			task.wait(0.08)
		end

		if not H.SavedCFrame then
			H.SavedCFrame = root.CFrame
		end

		local needTp = outOfRange or switching or stalled
		local standPos = root.Position
		if needTp then
			standPos = H.FindSafePosition(pick, "Repair")
			pcall(function()
				local lookAt = Vector3.new(pick.pos.X, standPos.Y, pick.pos.Z)
				root.CFrame = CFrame.new(standPos, lookAt)
				root.AssemblyLinearVelocity = Vector3.zero
			end)
			task.wait(0.12)
		end

		if not H.Running or not pick.prompt or not pick.prompt.Parent or not pick.prompt.Enabled then
			return
		end

		if S.AutoAimCamera and (not IsTargetOnScreen(pick.pos) or not H.ShownPrompts[pick.prompt] or stalled or promptHidden) then
			AimCameraAt(pick.pos, standPos)
			WaitForPromptShown(pick.prompt, 0.28)
		end

		if not H.Running or not pick.prompt or not pick.prompt.Parent or not pick.prompt.Enabled then
			return
		end

		pcall(function()
			pick.prompt:InputHoldBegin()
		end)
		H.ActivePrompt = pick.prompt
		H.ActiveKey = pick.key
		H.ActiveId = pick.id
		H.ActiveMode = "Repair"
		H.HoldStartedAt = os.clock()
		H.LastProgressAt = os.clock()
		H.LastEffectiveHp = pick.effHp
	end

	local pctTxt = string.format("%.0f%%", pick.effPct)
	if pick.category == "Base" and pick.maxShield and pick.maxShield > 0 then
		H.Status = string.format("Repairing %s (HP %.0f%% | SH %.0f%%)", pick.label, pick.hpPct, pick.shieldPct or 0)
	else
		H.Status = string.format("Repairing %s (%s)", pick.label, pctTxt)
	end
end

function H.StopNow()
	H.ReleaseHold()
	ReturnToSavedSpot()
	S.RepairShield = false
	S.RepairBase = false
	S.RepairTurrets = false
	S.RebuildTurrets = false
	SaveSettings()
	H.Status = "Stopped"
	if H.RefreshUI then
		pcall(H.RefreshUI)
	end
end

function H.BuildUI()
	local parent = nil
	if type(gethui) == "function" then
		local ok, res = pcall(gethui)
		if ok and res then
			parent = res
		end
	end
	if not parent then
		local ok = pcall(function()
			local _ = CoreGui.Name
		end)
		local lp = GetPlayer()
		parent = ok and CoreGui or (lp and lp:WaitForChild("PlayerGui", 5))
	end
	if not parent then
		return
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "KeroTDXAutoRepair"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 50
	gui.Parent = parent
	H.Gui = gui

	local cam = Workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	local startPos = UDim2.new(0, 24, 0.5, -math.floor(UI_HEIGHT / 2))
	if IsFiniteNumber(S.PosX) and IsFiniteNumber(S.PosY) then
		local cx = math.clamp(S.PosX, 0, math.max(0, vp.X - UI_WIDTH))
		local cy = math.clamp(S.PosY, 0, math.max(0, vp.Y - 40))
		startPos = UDim2.fromOffset(cx, cy)
	end

	local main = Instance.new("Frame")
	main.Name = "Main"
	main.Size = UDim2.fromOffset(UI_WIDTH, UI_HEIGHT)
	main.Position = startPos
	main.BackgroundColor3 = Color3.fromRGB(20, 18, 28)
	main.BorderSizePixel = 0
	main.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = main

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(130, 96, 220)
	stroke.Thickness = 1.2
	stroke.Transparency = 0.25
	stroke.Parent = main

	-- Header (draggable)
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, 34)
	header.BackgroundColor3 = Color3.fromRGB(30, 26, 44)
	header.BorderSizePixel = 0
	header.Parent = main

	local hCorner = Instance.new("UICorner")
	hCorner.CornerRadius = UDim.new(0, 10)
	hCorner.Parent = header

	local hMask = Instance.new("Frame")
	hMask.Size = UDim2.new(1, 0, 0, 10)
	hMask.Position = UDim2.new(0, 0, 1, -10)
	hMask.BackgroundColor3 = header.BackgroundColor3
	hMask.BorderSizePixel = 0
	hMask.Parent = header

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -68, 1, 0)
	title.Position = UDim2.fromOffset(12, 0)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Color3.fromRGB(240, 236, 255)
	title.Text = "Kero | TDX Auto Repair"
	title.Parent = header

	local minBtn = Instance.new("TextButton")
	minBtn.Size = UDim2.fromOffset(26, 26)
	minBtn.Position = UDim2.new(1, -56, 0.5, -13)
	minBtn.BackgroundColor3 = Color3.fromRGB(45, 40, 66)
	minBtn.BorderSizePixel = 0
	minBtn.Font = Enum.Font.GothamBold
	minBtn.TextSize = 14
	minBtn.TextColor3 = Color3.fromRGB(220, 214, 240)
	minBtn.Text = "-"
	minBtn.Parent = header
	Instance.new("UICorner", minBtn).CornerRadius = UDim.new(0, 6)

	local closeBtn = Instance.new("TextButton")
	closeBtn.Size = UDim2.fromOffset(26, 26)
	closeBtn.Position = UDim2.new(1, -28, 0.5, -13)
	closeBtn.BackgroundColor3 = Color3.fromRGB(95, 40, 58)
	closeBtn.BorderSizePixel = 0
	closeBtn.Font = Enum.Font.GothamBold
	closeBtn.TextSize = 13
	closeBtn.TextColor3 = Color3.fromRGB(255, 225, 232)
	closeBtn.Text = "×"
	closeBtn.Parent = header
	Instance.new("UICorner", closeBtn).CornerRadius = UDim.new(0, 6)

	-- Dragging (with position save on release)
	local dragging, dragStart, dragOrigin = false, nil, nil
	Connect(header.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			dragOrigin = main.Position
		end
	end)
	Connect(UserInputService.InputChanged, function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			main.Position = UDim2.new(dragOrigin.X.Scale, dragOrigin.X.Offset + delta.X, dragOrigin.Y.Scale, dragOrigin.Y.Offset + delta.Y)
		end
	end)
	Connect(UserInputService.InputEnded, function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			local abs = main.AbsolutePosition
			S.PosX = abs.X
			S.PosY = abs.Y
			SaveSettings()
		end
	end)

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.Size = UDim2.new(1, -20, 1, -44)
	body.Position = UDim2.fromOffset(10, 40)
	body.BackgroundTransparency = 1
	body.Parent = main

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = body

	-- Status card
	local statusBox = Instance.new("Frame")
	statusBox.LayoutOrder = 1
	statusBox.Size = UDim2.new(1, 0, 0, 90)
	statusBox.BackgroundColor3 = Color3.fromRGB(28, 25, 40)
	statusBox.BorderSizePixel = 0
	statusBox.Parent = body
	Instance.new("UICorner", statusBox).CornerRadius = UDim.new(0, 8)

	local statusLbl = Instance.new("TextLabel")
	statusLbl.Size = UDim2.new(1, -14, 0, 18)
	statusLbl.Position = UDim2.fromOffset(7, 5)
	statusLbl.BackgroundTransparency = 1
	statusLbl.Font = Enum.Font.GothamSemibold
	statusLbl.TextSize = 11
	statusLbl.TextXAlignment = Enum.TextXAlignment.Left
	statusLbl.TextTruncate = Enum.TextTruncate.AtEnd
	statusLbl.TextColor3 = Color3.fromRGB(190, 165, 255)
	statusLbl.Text = "Ready"
	statusLbl.Parent = statusBox

	local hqLbl = Instance.new("TextLabel")
	hqLbl.Size = UDim2.new(1, -14, 0, 15)
	hqLbl.Position = UDim2.fromOffset(7, 25)
	hqLbl.BackgroundTransparency = 1
	hqLbl.Font = Enum.Font.Gotham
	hqLbl.TextSize = 11
	hqLbl.TextXAlignment = Enum.TextXAlignment.Left
	hqLbl.TextColor3 = Color3.fromRGB(220, 220, 232)
	hqLbl.Text = "HQ: --"
	hqLbl.Parent = statusBox

	local s1Lbl = Instance.new("TextLabel")
	s1Lbl.Size = UDim2.new(1, -14, 0, 15)
	s1Lbl.Position = UDim2.fromOffset(7, 40)
	s1Lbl.BackgroundTransparency = 1
	s1Lbl.Font = Enum.Font.Gotham
	s1Lbl.TextSize = 11
	s1Lbl.TextXAlignment = Enum.TextXAlignment.Left
	s1Lbl.TextColor3 = Color3.fromRGB(220, 220, 232)
	s1Lbl.Text = "Shield 1: --"
	s1Lbl.Parent = statusBox

	local s2Lbl = Instance.new("TextLabel")
	s2Lbl.Size = UDim2.new(1, -14, 0, 15)
	s2Lbl.Position = UDim2.fromOffset(7, 55)
	s2Lbl.BackgroundTransparency = 1
	s2Lbl.Font = Enum.Font.Gotham
	s2Lbl.TextSize = 11
	s2Lbl.TextXAlignment = Enum.TextXAlignment.Left
	s2Lbl.TextColor3 = Color3.fromRGB(220, 220, 232)
	s2Lbl.Text = "Shield 2: --"
	s2Lbl.Parent = statusBox

	local turLbl = Instance.new("TextLabel")
	turLbl.Size = UDim2.new(1, -14, 0, 15)
	turLbl.Position = UDim2.fromOffset(7, 70)
	turLbl.BackgroundTransparency = 1
	turLbl.Font = Enum.Font.Gotham
	turLbl.TextSize = 11
	turLbl.TextXAlignment = Enum.TextXAlignment.Left
	turLbl.TextTruncate = Enum.TextTruncate.AtEnd
	turLbl.TextColor3 = Color3.fromRGB(220, 220, 232)
	turLbl.Text = "Turrets: --"
	turLbl.Parent = statusBox

	local toggleRefs = {}
	local function addToggle(order, labelText, key)
		local row = Instance.new("TextButton")
		row.LayoutOrder = order
		row.Size = UDim2.new(1, 0, 0, 28)
		row.BackgroundColor3 = Color3.fromRGB(30, 27, 42)
		row.BorderSizePixel = 0
		row.AutoButtonColor = false
		row.Text = ""
		row.Parent = body
		Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)

		local txt = Instance.new("TextLabel")
		txt.Size = UDim2.new(1, -54, 1, 0)
		txt.Position = UDim2.fromOffset(10, 0)
		txt.BackgroundTransparency = 1
		txt.Font = Enum.Font.GothamMedium
		txt.TextSize = 12
		txt.TextXAlignment = Enum.TextXAlignment.Left
		txt.TextColor3 = Color3.fromRGB(235, 232, 245)
		txt.Text = labelText
		txt.Parent = row

		local pill = Instance.new("Frame")
		pill.Size = UDim2.fromOffset(36, 18)
		pill.Position = UDim2.new(1, -44, 0.5, -9)
		pill.BorderSizePixel = 0
		pill.Parent = row
		Instance.new("UICorner", pill).CornerRadius = UDim.new(1, 0)

		local knob = Instance.new("Frame")
		knob.Size = UDim2.fromOffset(14, 14)
		knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		knob.BorderSizePixel = 0
		knob.Parent = pill
		Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

		local function paint()
			local on = S[key] == true
			pill.BackgroundColor3 = on and Color3.fromRGB(130, 92, 235) or Color3.fromRGB(64, 60, 82)
			knob.Position = on and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2)
		end
		paint()
		toggleRefs[key] = paint

		Connect(row.MouseButton1Click, function()
			S[key] = not (S[key] == true)
			paint()
			SaveSettings()
			if not S[key] and H.ActiveKey then
				if key == "RebuildTurrets" and H.ActiveMode == "Rebuild" then
					H.ReleaseHold()
				elseif H.ActiveMode == "Repair" then
					local cat = (key == "RepairShield" and "Shield")
						or (key == "RepairBase" and "Base")
						or (key == "RepairTurrets" and "Turret")
						or nil
					if cat then
						local activeTarget = nil
						for _, t in ipairs(H.LastTargets or {}) do
							if t.key == H.ActiveKey then
								activeTarget = t
								break
							end
						end
						if activeTarget and activeTarget.category == cat then
							H.ReleaseHold()
						end
					end
				end
			end
		end)
	end

	addToggle(2, "Auto Repair Shield Towers", "RepairShield")
	addToggle(3, "Auto Repair Main Base (HQ)", "RepairBase")
	addToggle(4, "Auto Repair Turrets", "RepairTurrets")
	addToggle(5, "Auto Rebuild Turrets", "RebuildTurrets")
	addToggle(6, "Return to Original Spot", "ReturnAfter")
	addToggle(7, "Auto Aim Camera", "AutoAimCamera")

	-- Priority cycle button
	local prioBtn = Instance.new("TextButton")
	prioBtn.LayoutOrder = 8
	prioBtn.Size = UDim2.new(1, 0, 0, 28)
	prioBtn.BackgroundColor3 = Color3.fromRGB(40, 34, 60)
	prioBtn.BorderSizePixel = 0
	prioBtn.Font = Enum.Font.GothamMedium
	prioBtn.TextSize = 12
	prioBtn.TextColor3 = Color3.fromRGB(220, 206, 255)
	prioBtn.Text = "Priority: " .. S.Priority
	prioBtn.Parent = body
	Instance.new("UICorner", prioBtn).CornerRadius = UDim.new(0, 7)

	Connect(prioBtn.MouseButton1Click, function()
		local idx = table.find(Priorities, S.Priority) or 1
		S.Priority = Priorities[(idx % #Priorities) + 1]
		prioBtn.Text = "Priority: " .. S.Priority
		SaveSettings()
	end)

	-- Stop / Release button
	local stopBtn = Instance.new("TextButton")
	stopBtn.LayoutOrder = 9
	stopBtn.Size = UDim2.new(1, 0, 0, 28)
	stopBtn.BackgroundColor3 = Color3.fromRGB(88, 36, 54)
	stopBtn.BorderSizePixel = 0
	stopBtn.Font = Enum.Font.GothamSemibold
	stopBtn.TextSize = 12
	stopBtn.TextColor3 = Color3.fromRGB(255, 224, 232)
	stopBtn.Text = "Release Hold / Stop"
	stopBtn.Parent = body
	Instance.new("UICorner", stopBtn).CornerRadius = UDim.new(0, 7)
	Connect(stopBtn.MouseButton1Click, H.StopNow)

	local minimized = false
	Connect(minBtn.MouseButton1Click, function()
		minimized = not minimized
		body.Visible = not minimized
		main.Size = minimized and UDim2.fromOffset(UI_WIDTH, 34) or UDim2.fromOffset(UI_WIDTH, UI_HEIGHT)
		minBtn.Text = minimized and "+" or "-"
	end)
	Connect(closeBtn.MouseButton1Click, function()
		H.Destroy()
	end)

	Connect(UserInputService.InputBegan, function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.RightShift and H.Gui then
			main.Visible = not main.Visible
		end
	end)

	local function fmtTarget(t)
		if not t then
			return "--"
		end
		local state = t.enabled and "[REPAIR]" or (t.isAlive == false and "[DOWN]" or "[OK]")
		if t.category == "Base" and t.maxShield and t.maxShield > 0 then
			return string.format("HP %s/%s | SH %s/%s %s", FormatNum(t.hp), FormatNum(t.maxHp), FormatNum(t.shield), FormatNum(t.maxShield), state)
		end
		if t.maxHp and t.maxHp > 0 then
			return string.format("%s/%s (%.0f%%) %s", FormatNum(t.hp), FormatNum(t.maxHp), t.hpPct, state)
		end
		return state
	end

	function H.RefreshUI()
		if not H.Running then
			return
		end
		for _, paint in pairs(toggleRefs) do
			paint()
		end
		prioBtn.Text = "Priority: " .. S.Priority
		statusLbl.Text = tostring(H.Status)
		local hq, s1, s2 = nil, nil, nil
		local turTotal, turAlive, turRepair, turRebuild = 0, 0, 0, 0
		local bestRebPct = nil
		for _, t in ipairs(H.LastTargets or {}) do
			if t.category == "Base" and not hq then
				hq = t
			elseif t.category == "Shield" then
				if not s1 then
					s1 = t
				elseif not s2 then
					s2 = t
				end
			elseif t.category == "Turret" then
				turTotal = turTotal + 1
				if t.needsRebuild then
					turRebuild = turRebuild + 1
					local p = math.clamp((t.rebuildProg or 0) * 100, 0, 100)
					if not bestRebPct or p > bestRebPct then
						bestRebPct = p
					end
				else
					if t.isAlive ~= false then
						turAlive = turAlive + 1
					end
					if t.enabled then
						turRepair = turRepair + 1
					end
				end
			end
		end
		hqLbl.Text = "HQ: " .. fmtTarget(hq)
		s1Lbl.Text = "Shield 1: " .. fmtTarget(s1)
		s2Lbl.Text = "Shield 2: " .. fmtTarget(s2)
		if turTotal == 0 then
			turLbl.Text = "Turrets: --"
		else
			local parts = { string.format("%d/%d OK", turAlive, turTotal) }
			if turRepair > 0 then
				parts[#parts + 1] = string.format("%d REPAIR", turRepair)
			end
			if turRebuild > 0 then
				parts[#parts + 1] = bestRebPct and string.format("%d REBUILD %.0f%%", turRebuild, bestRebPct) or string.format("%d REBUILD", turRebuild)
			end
			turLbl.Text = "Turrets: " .. table.concat(parts, " | ")
		end
	end
end

function H.Destroy()
	if not H.Running then
		return
	end
	H.Running = false
	H.ReleaseHold()
	for _, conn in ipairs(H.Connections) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	H.Connections = {}
	if H.Gui then
		pcall(function()
			H.Gui:Destroy()
		end)
		H.Gui = nil
	end
	if Env.KeroTDXRepair == H then
		Env.KeroTDXRepair = nil
	end
end

LoadSettings()
Connect(ProximityPromptService.PromptShown, function(prompt)
	H.ShownPrompts[prompt] = true
end)
Connect(ProximityPromptService.PromptHidden, function(prompt)
	H.ShownPrompts[prompt] = nil
	if H.ActivePrompt == prompt and H.ActiveMode == "Repair" then
		H.ActivePrompt = nil
	end
end)
H.BuildUI()
H.LastTargets = H.ScanTargets()
pcall(H.RefreshUI)

task.spawn(function()
	while H.Running do
		local ok, err = pcall(H.Step)
		if not ok then
			H.Status = "Err: " .. tostring(err)
		end
		pcall(H.RefreshUI)
		task.wait(0.2)
	end
end)

return H
