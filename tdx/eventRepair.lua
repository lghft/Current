getgenv().AutoRepair = false
task.wait(4) -- lets an older copy stop

local PathfindingService = game:GetService("PathfindingService")
local player = game:GetService("Players").LocalPlayer

getgenv().AutoRepair = true
getgenv().RepairID = (getgenv().RepairID or 0) + 1
local myID = getgenv().RepairID

local function running()
    return getgenv().AutoRepair and getgenv().RepairID == myID
end

local THRESHOLD = 0.76
local WALK_SPEED = 27.002
local REPAIR_SPEED = 16.738
local folder = workspace.Game.Map.ProximityPrompts
local targets = { "Prompt_ShieldTower1", "Prompt_ShieldTower2", "Prompt_HQ" }

local function getPos(obj)
    if not obj then return nil end
    if obj:IsA("Attachment") then return obj.WorldPosition end
    if obj:IsA("BasePart") then return obj.Position end
    if obj:IsA("Model") then return obj:GetPivot().Position end
    return getPos(obj.Parent)
end

local function findBillboard(pos)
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

local function getHP(target)
    local bb = findBillboard(getPos(target.prompt))
    if not bb then return nil end
    local text = bb.FriendlyBar.HPFrame.HPText.Text:gsub(",", "")
    local cur, max = text:match("([%d%.]+)%s*/%s*([%d%.]+)")
    cur, max = tonumber(cur), tonumber(max)
    if cur and max and max > 0 then return cur, max end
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
    return root and (root.Position - getPos(prompt)).Magnitude <= prompt.MaxActivationDistance - 1
end

local function flatDistance(a, b)
    return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

local function walkTo(prompt)
    local hum, root = getChar()
    if not hum then return false end

    local path = PathfindingService:CreatePath({ AgentCanJump = true })
    local ok = pcall(function() path:ComputeAsync(root.Position, getPos(prompt)) end)

    local points = {}
    if ok and path.Status == Enum.PathStatus.Success then
        points = path:GetWaypoints()
    end
    table.insert(points, { Position = getPos(prompt) }) -- final approach

    local oldSpeed = hum.WalkSpeed
    local stuck = false

    for _, point in ipairs(points) do
        if inRange(prompt) or not running() then break end
        if point.Action == Enum.PathWaypointAction.Jump then hum.Jump = true end
        hum:MoveTo(point.Position)

        local start = os.clock()
        while flatDistance(root.Position, point.Position) > 3 do
            if not running() then stuck = true break end
            if os.clock() - start > 3 then stuck = true break end
            hum.WalkSpeed = WALK_SPEED -- reapply in case the game resets it
            task.wait()
        end
        if stuck then break end
    end

    hum.WalkSpeed = oldSpeed
    return not stuck and inRange(prompt)
end

local function repair(target)
    local prompt = target.prompt
    local holding, lastHP, lastGain = false, 0, os.clock()

    while running() and getChar() and inRange(prompt) do
        getChar().WalkSpeed = REPAIR_SPEED
        local cur, max = getHP(target)
        if not cur or cur <= 0 or cur >= max then break end

        if cur > lastHP then lastHP, lastGain = cur, os.clock() end

        -- press again if HP hasn't risen for a while
        if holding and os.clock() - lastGain > prompt.HoldDuration + 2 then
            prompt:InputHoldEnd()
            holding = false
            task.wait(0.2)
        end
        if not holding then
            prompt:InputHoldBegin()
            holding, lastGain = true, os.clock()
        end
        task.wait(0.2)
    end

    if holding then prompt:InputHoldEnd() end
end

local function findDamaged()
    local worst, worstRatio = nil, THRESHOLD
    for _, name in ipairs(targets) do
        local part = folder:FindFirstChild(name)
        local prompt = part and part:FindFirstChildWhichIsA("ProximityPrompt", true)
        if prompt then
            local target = { name = name, prompt = prompt }
            local cur, max = getHP(target)
            if cur and cur > 0 and cur / max <= THRESHOLD then
                print(string.format("[AutoRepair] %s detected: %d/%d HP (%.1f%%)", name, cur, max, cur / max * 100))
                if cur / max <= worstRatio then
                    worst, worstRatio = target, cur / max
                end
            end
        end
    end
    if worst then print("[AutoRepair] Repairing " .. worst.name) end
    return worst
end

setMove(true)

task.spawn(function()
    local repairing = nil
    while running() do
        if repairing then
            local cur, max = getHP(repairing)
            if not cur or cur <= 0 or cur >= max then
                repairing = findDamaged() -- check for another one first
                if not repairing then setMove(true) end
            end
        else
            repairing = findDamaged()
        end

        if repairing and getChar() then
            setMove(false)
            if walkTo(repairing.prompt) then repair(repairing) end
        end
        task.wait(0.5)
    end
end)
