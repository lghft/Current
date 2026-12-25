getgenv().AutoRepair = false
task.wait(4) -- lets an older copy stop

local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")
local player = game:GetService("Players").LocalPlayer

getgenv().AutoRepair = true
getgenv().RepairID = (getgenv().RepairID or 0) + 1
local myID = getgenv().RepairID

local function running()
    return getgenv().AutoRepair and getgenv().RepairID == myID
end

local function extractWaveNumber(waveString)
    return tonumber(waveString:match("%d+"))
end

-- returns nil until the game bar has loaded
local function getWave()
    local obj = player
    for _, name in ipairs({ "PlayerGui", "Interface", "GameInfoBar", "Default", "Wave", "WaveText" }) do
        obj = obj:FindFirstChild(name)
        if not obj then return nil end
    end
    local value = obj:GetAttribute("LangStrings")
    if value == nil then return nil end
    return extractWaveNumber(tostring(value)), value
end

print("[AutoRepair] Waiting for wave 1 or later...")
local lastValue = nil
while true do
    if not running() then return end
    local wave, value = getWave()
    if value ~= lastValue then
        print("[AutoRepair] LangStrings = " .. tostring(value))
        lastValue = value
    end
    if wave and wave >= 1 then break end
    task.wait(0.5)
end
print("[AutoRepair] Wave 1 or later detected")

local PRIORITY = "Prompt_ShieldTower1" -- change to Prompt_ShieldTower2 if wanted
local WALK_SPEED = 27.002
local REPAIR_SPEED = 16.738
local STUCK_TIME = 3
local STALL_TIME = 2 -- seconds without HP going up before pressing again
local HQ_URGENT = 0.80 -- HQ at or below this interrupts a tower repair
local BACKOFF_AT = 0.80 -- back away and retry if HP falls to this
local BACKOFF_STUDS = 20
local targets = { "Prompt_ShieldTower1", "Prompt_ShieldTower2", "Prompt_HQ" }
local titles = { Prompt_ShieldTower1 = "Tower 1", Prompt_ShieldTower2 = "Tower 2", Prompt_HQ = "HQ" }
local folder = workspace:WaitForChild("Game"):WaitForChild("Map"):WaitForChild("ProximityPrompts")
local reported = {}
local disabledByUs = {}

local function getPos(obj)
    if not obj then return nil end
    if obj:IsA("Attachment") then return obj.WorldPosition end
    if obj:IsA("BasePart") then return obj.Position end
    if obj:IsA("Model") then return obj:GetPivot().Position end
    return getPos(obj.Parent)
end

local function getPrompt(name)
    local part = folder:FindFirstChild(name)
    return part and part:FindFirstChildWhichIsA("ProximityPrompt", true)
end

local function allLoaded()
    for _, name in ipairs(targets) do
        if not getPrompt(name) then return false end
    end
    local bars = 0
    for _, child in ipairs(workspace.Terrain:GetChildren()) do
        if child:FindFirstChild("HealthBillboard") then bars += 1 end
    end
    return bars >= 3
end

print("[AutoRepair] Waiting for prompts and health bars...")
while not allLoaded() do
    if not running() then return end
    task.wait(1)
end
print("[AutoRepair] Loaded, starting")

local function findBillboard(pos)
    if not pos then return nil end
    local best, bestDist = nil, math.huge
    for _, child in ipairs(workspace.Terrain:GetChildren()) do
        local bb = child:FindFirstChild("HealthBillboard")
        if bb then
            local bbPos = getPos(bb.Adornee or child)
            if bbPos then
                local d = Vector2.new(bbPos.X - pos.X, bbPos.Z - pos.Z).Magnitude
                if d < bestDist then best, bestDist = bb, d end
            end
        end
    end
    return best
end

local function isDestroyed(prompt)
    local bb = findBillboard(getPos(prompt))
    return bb ~= nil and not bb.Enabled
end

local function getHP(target)
    local bb = findBillboard(getPos(target.prompt))
    if not bb or not bb.Enabled then return nil end
    local text = bb.FriendlyBar.HPFrame.HPText.Text:gsub(",", "")
    local cur, max = text:match("([%d%.]+)%s*/%s*([%d%.]+)")
    cur, max = tonumber(cur), tonumber(max)
    if cur and max and max > 0 then return cur, max end
end

-- hide the prompt at full HP, bring it back when damaged
local function updatePrompt(prompt, cur, max)
    if cur >= max and prompt.Enabled then
        prompt.Enabled = false
        disabledByUs[prompt] = true
    elseif cur < max and disabledByUs[prompt] then
        prompt.Enabled = true
        disabledByUs[prompt] = nil
    end
end

local function setMove(on)
    local row = game:GetService("CoreGui")[""].WindUI.Window.Frame.Main:GetChildren()[3].Frame.ScrollingFrame.ImageLabel.Outline.Content:GetChildren()[11]
    local toggle = row:GetChildren()[4].ToggleFrame
    local isOn = toggle.Frame.Position.X.Offset > 10 -- 18 = on, 2 = off
    if isOn ~= on then
        firesignal(toggle.Hitbox.MouseButton1Click)
        task.wait(0.5)
    end
end

local function getChar()
    local char = player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if hum and root and hum.Health > 0 then return hum, root end
end

local function inRange(prompt)
    local _, root = getChar()
    local pos = getPos(prompt)
    return root and pos and (root.Position - pos).Magnitude <= prompt.MaxActivationDistance - 1
end

local function flatDistance(a, b)
    return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

local function teleportAlongPath(points, startIndex)
    local hum, root = getChar()
    if not hum then return end

    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { player.Character }
    params.RespectCanCollide = true

    local height = Vector3.new(0, math.max(hum.HipHeight + root.Size.Y / 2, 3), 0)
    local origin = root.Position

    -- the last point is the prompt itself, so it isn't teleported to
    for i = startIndex, #points - 1 do
        if not running() or not root.Parent then return end

        local pos = points[i].Position + height
        root.CFrame = root.CFrame - root.Position + pos
        task.wait(0.15)

        local nextPos = points[i + 1].Position + height
        if flatDistance(origin, pos) >= 8 and not workspace:Raycast(pos, nextPos - pos, params) then
            return
        end
    end
end

-- true when we're on a tower and the HQ needs help more
local function hqUrgent(target)
    if target.name == "Prompt_HQ" then return false end
    local prompt = getPrompt("Prompt_HQ")
    if not prompt then return false end
    local cur, max = getHP({ prompt = prompt })
    return cur ~= nil and cur > 0 and cur / max <= HQ_URGENT
end

local function walkTo(target)
    local prompt = target.prompt
    local hum, root = getChar()
    if not hum then return false end

    local oldSpeed = hum.WalkSpeed
    local stuckAt = nil

    local function cancelled()
        return not running() or not getHP(target) or getChar() ~= hum or hqUrgent(target)
    end

    while not cancelled() and not inRange(prompt) do
        local path = PathfindingService:CreatePath({ AgentCanJump = true })
        local ok = pcall(function() path:ComputeAsync(root.Position, getPos(prompt)) end)

        local points = {}
        if ok and path.Status == Enum.PathStatus.Success then
            points = path:GetWaypoints()
        end
        table.insert(points, { Position = getPos(prompt) })

        local stuckIndex = nil
        for i, point in ipairs(points) do
            if cancelled() or inRange(prompt) then break end
            if point.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end

            local lastPos, lastMove = root.Position, os.clock()
            while flatDistance(root.Position, point.Position) > 3 do
                if cancelled() or inRange(prompt) then break end
                if flatDistance(root.Position, lastPos) > 2 then
                    lastPos, lastMove = root.Position, os.clock()
                elseif os.clock() - lastMove > STUCK_TIME then
                    stuckIndex = i
                    break
                end
                hum.WalkSpeed = WALK_SPEED
                hum:MoveTo(point.Position)
                task.wait()
            end
            if stuckIndex then break end
        end

        if not stuckIndex then break end

        if stuckAt and flatDistance(root.Position, stuckAt) < 6 then
            print("[AutoRepair] Still stuck, teleporting along the path")
            teleportAlongPath(points, stuckIndex)
            stuckAt = nil
        else
            print("[AutoRepair] Stuck, finding a new path")
            stuckAt = root.Position
            hum.Jump = true
        end
    end

    hum:MoveTo(root.Position)
    hum.WalkSpeed = oldSpeed
    return not cancelled() and inRange(prompt)
end

local function walkAway(prompt)
    local hum, root = getChar()
    local pos = getPos(prompt)
    if not hum or not pos then return end

    local away = (root.Position - pos) * Vector3.new(1, 0, 1)
    if away.Magnitude < 1 then away = -root.CFrame.LookVector * Vector3.new(1, 0, 1) end
    local goal = pos + away.Unit * BACKOFF_STUDS

    local oldSpeed, start = hum.WalkSpeed, os.clock()
    while running() and getChar() == hum and os.clock() - start < 3
        and flatDistance(root.Position, pos) < BACKOFF_STUDS - 1 do
        hum.WalkSpeed = WALK_SPEED
        hum:MoveTo(goal)
        task.wait()
    end
    hum:MoveTo(root.Position)
    hum.WalkSpeed = oldSpeed
end

local function repair(target)
    local prompt = target.prompt
    local held, lastHP, lastGain = false, nil, os.clock()
    local fell, retries = false, 0
    local backOff = false

    local connections = {
        prompt.PromptButtonHoldBegan:Connect(function() held = true end),
        prompt.PromptButtonHoldEnded:Connect(function() held = false end),
        prompt.PromptHidden:Connect(function() held = false end),
    }

    -- keep the camera on the prompt so it stays on screen
    RunService:BindToRenderStep("AutoRepairLook", Enum.RenderPriority.Camera.Value + 1, function()
        local camera, pos = workspace.CurrentCamera, getPos(prompt)
        if camera and pos then
            camera.CFrame = CFrame.lookAt(camera.CFrame.Position, pos)
        end
    end)

    while running() and getChar() and inRange(prompt) do
        getChar().WalkSpeed = REPAIR_SPEED
        local cur, max = getHP(target)
        if not cur or cur <= 0 or hqUrgent(target) then break end
        updatePrompt(prompt, cur, max)
        if cur >= max then break end

        -- back off if HP just fell to the threshold, or is under it and won't go up
        local crossed = lastHP and lastHP / max > BACKOFF_AT and cur / max <= BACKOFF_AT
        if crossed or (cur / max <= BACKOFF_AT and retries >= 2) then
            backOff = true
            break
        end

        -- compare with the previous reading
        if lastHP then
            if cur > lastHP then
                lastGain, fell, retries = os.clock(), false, 0
            elseif cur < lastHP then
                fell = true
            end
        end
        lastHP = cur

        -- restart sooner if HP is dropping, later if it's just sitting still
        local limit = math.max(STALL_TIME, prompt.HoldDuration + 1)
        if fell then limit = math.max(1.5, prompt.HoldDuration + 0.5) end

        if not held or os.clock() - lastGain > limit then
            local hum, root = getChar()
            print(string.format("[AutoRepair] %s: %s, pressing again (hold %.1fs, distance %.1f/%.1f)",
                target.name, held and "HP not rising" or "not holding", prompt.HoldDuration,
                (root.Position - getPos(prompt)).Magnitude, prompt.MaxActivationDistance))

            prompt:InputHoldEnd()
            retries += 1
            if retries >= 3 then -- restarting isn't working, so move closer first
                hum.WalkSpeed = REPAIR_SPEED
                hum:MoveTo(getPos(prompt))
                task.wait(0.4)
                hum:MoveTo(root.Position)
                retries = 0
            end
            task.wait(0.3)
            prompt:InputHoldBegin()
            lastGain, fell = os.clock(), false
        end
        task.wait(0.2)
    end

    prompt:InputHoldEnd()
    for _, connection in ipairs(connections) do connection:Disconnect() end
    RunService:UnbindFromRenderStep("AutoRepairLook")

    if backOff then
        print("[AutoRepair] " .. target.name .. " not repairing, backing off to retry")
        walkAway(prompt) -- the main loop walks back and holds again
    end
end

local function findDamaged()
    local worst, worstRatio, priority = nil, math.huge, nil
    for _, name in ipairs(targets) do
        -- skip whichever tower isn't the priority one; HQ is never skipped
        local ignored = name ~= PRIORITY and name ~= "Prompt_HQ"
        local prompt = not ignored and getPrompt(name)
        if prompt then
            local target = { name = name, prompt = prompt }
            local cur, max = getHP(target)
            if cur and cur > 0 and cur < max then
                updatePrompt(prompt, cur, max)
                if not reported[name] then
                    print(string.format("[AutoRepair] %s detected: %d/%d HP (%.1f%%)", name, cur, max, cur / max * 100))
                    reported[name] = true
                end
                if name == PRIORITY then priority = target end
                if cur / max < worstRatio then
                    worst, worstRatio = target, cur / max
                end
            elseif cur and cur >= max then
                reported[name] = nil
            end
        end
    end
    return priority or worst
end

-- HP labels
local guiParent = gethui and gethui() or game:GetService("CoreGui")
local old = guiParent:FindFirstChild("AutoRepairHP")
if old then old:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "AutoRepairHP"
gui.ResetOnSpawn = false
gui.Parent = guiParent

local labels = {}
for i, name in ipairs(targets) do
    local label = Instance.new("TextLabel")
    label.Size = UDim2.fromOffset(280, 26)
    label.Position = UDim2.new(0, 10, 0.4, (i - 1) * 30)
    label.BackgroundColor3 = Color3.fromRGB(25, 25, 25)
    label.BackgroundTransparency = 0.2
    label.Font = Enum.Font.GothamBold
    label.TextSize = 14
    label.Parent = gui
    labels[name] = label
end

task.spawn(function()
    while running() do
        for _, name in ipairs(targets) do
            local prompt = getPrompt(name)
            local ok, cur, max = false, nil, nil
            if prompt then
                ok, cur, max = pcall(getHP, { prompt = prompt })
            end

            local label = labels[name]
            label.Visible = not (prompt and isDestroyed(prompt))
            if ok and cur then
                updatePrompt(prompt, cur, max)
                label.Text = string.format("%s: %d/%d (%.0f%%)", titles[name], cur, max, cur / max * 100)
                label.TextColor3 = cur < max and Color3.fromRGB(255, 90, 90) or Color3.fromRGB(100, 255, 130)
            else
                label.Text = titles[name] .. ": not found"
                label.TextColor3 = Color3.fromRGB(170, 170, 170)
            end
        end
        task.wait(0.5)
    end

    for prompt in pairs(disabledByUs) do prompt.Enabled = true end
    gui:Destroy()
end)

setMove(true)

task.spawn(function()
    local repairing = nil
    while running() do
        if repairing then
            local cur, max = getHP(repairing)
            if not cur or cur <= 0 or cur >= max then
                reported[repairing.name] = nil
                repairing = findDamaged()
                if not repairing then setMove(true) end
            end
        else
            repairing = findDamaged()
        end

        if repairing and hqUrgent(repairing) then
            print("[AutoRepair] HQ is low, switching to HQ")
            repairing = { name = "Prompt_HQ", prompt = getPrompt("Prompt_HQ") }
        end

        if repairing and getChar() then
            setMove(false)
            if walkTo(repairing) then repair(repairing) end
        end
        task.wait(0.5)
    end
end)
