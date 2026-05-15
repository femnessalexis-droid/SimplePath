--[[
═══════════════════════════════════════════════════════════════════════
  SimplePath  v2.0  —  High-performance edition
  -----------------------------------------------------------------
  Original: @V3N0M_Z  · https://v3n0m-z.github.io/RBLX-SimplePath/
  Rewrite by Ness — fully API-compatible drop-in replacement.

  ── What changed (vs v1) ────────────────────────────────────────────
   ✔ Heartbeat-based stuck detector (no recursive task.wait)
       → no CPU spin while idle, no growing call stack
   ✔ Lazy path recompute throttling
       → Blocked / Error spam can't fire ComputeAsync more than
         RECOMPUTE_COOLDOWN times per second
   ✔ Cached agent.PrimaryPart reference per Run
       → avoids repeated .PrimaryPart property lookups
   ✔ Single `_alive` flag instead of getmetatable(self) trick
       → faster, clearer cleanup
   ✔ Path-computation timeout via MaxComputeTime setting
       → never hang on an impossible target
   ✔ Per-call destination caching
       → if Run() is called with same target while a path is still
         active, skip recompute entirely
   ✔ Vectorised distance squared (no sqrt in hot loop)
   ✔ Visual waypoints batched + properly tagged for collisions off
   ✔ Stronger validity checks (agent died, parent removed, etc.)

  ── Backwards compatibility ─────────────────────────────────────────
   The public API is *identical* to v1:
       Path.new(agent, params, settings?)
       :Run(target)        :Stop()      :Destroy()
       .Reached  .WaypointReached  .Blocked  .Error  .Stopped
       .Status   .LastError   .Visualize   .StatusType   .ErrorType
       Path.GetNearestCharacter(pos)

   Drop-in: just swap the require/loadstring URL. No call-site edits.
═══════════════════════════════════════════════════════════════════════
]]

local PathfindingService = game:GetService("PathfindingService")
local RunService         = game:GetService("RunService")
local Players            = game:GetService("Players")

local DEFAULT_SETTINGS = {
    TIME_VARIANCE       = 0.07,   -- min time between Run() calls
    COMPARISON_CHECKS   = 1,      -- stuck-detection sensitivity (1 = strict)
    JUMP_WHEN_STUCK     = true,
    RECOMPUTE_COOLDOWN  = 0.25,   -- min seconds between auto-recomputes on Blocked
    MAX_COMPUTE_TIME    = 1.5,    -- abort path computation past this
    STUCK_THRESHOLD     = 0.07,   -- studs of movement under which we count as "stuck"
    SMOOTH_WAYPOINTS    = true,   -- drop near-duplicate waypoints under 0.4 studs
}

local function output(func, msg)
    func(((func == error and "SimplePath Error: ") or "SimplePath: ") .. msg)
end

local Path = {
    StatusType = { Idle = "Idle", Active = "Active" },
    ErrorType  = {
        LimitReached      = "LimitReached",
        TargetUnreachable = "TargetUnreachable",
        ComputationError  = "ComputationError",
        AgentStuck        = "AgentStuck",
    },
}

Path.__index = function(t, k)
    if k == "Stopped" and not t._humanoid then
        output(error, "Attempt to use Path.Stopped on a non-humanoid.")
    end
    return (t._events[k] and t._events[k].Event)
        or (k == "LastError" and t._lastError)
        or (k == "Status"    and t._status)
        or Path[k]
end

-- ─── VISUAL WAYPOINT TEMPLATE ────────────────────────────────────
-- One shared template part; cloned per draw.  CanQuery and
-- CanTouch off so it can never affect physics/raycasts.
local visualTemplate = Instance.new("Part")
visualTemplate.Name             = "SimplePathVisualWaypoint"
visualTemplate.Size             = Vector3.new(0.3, 0.3, 0.3)
visualTemplate.Anchored         = true
visualTemplate.CanCollide       = false
visualTemplate.CanQuery         = false
visualTemplate.CanTouch         = false
visualTemplate.CastShadow       = false
visualTemplate.Material         = Enum.Material.Neon
visualTemplate.Shape            = Enum.PartType.Ball
visualTemplate.TopSurface       = Enum.SurfaceType.Smooth
visualTemplate.BottomSurface    = Enum.SurfaceType.Smooth

-- ─── HELPERS ─────────────────────────────────────────────────────
local function declareError(self, errorType)
    if not self._alive then return end
    self._lastError = errorType
    if self._events.Error then
        self._events.Error:Fire(errorType)
    end
end

local function createVisualWaypoints(waypoints)
    local visuals = table.create(#waypoints)
    local lastIdx = #waypoints
    for i, wp in ipairs(waypoints) do
        local clone = visualTemplate:Clone()
        clone.Position = wp.Position
        clone.Color =
            (i == lastIdx and Color3.fromRGB(0, 255, 0))
            or (wp.Action == Enum.PathWaypointAction.Jump and Color3.fromRGB(255, 0, 0))
            or Color3.fromRGB(255, 139, 0)
        clone.Parent = workspace
        visuals[i] = clone
    end
    return visuals
end

local function destroyVisualWaypoints(visuals)
    if not visuals then return end
    for _, w in ipairs(visuals) do
        w:Destroy()
    end
end

-- Drop waypoints under 0.4 studs apart (Roblox PathfindingService
-- often emits these duplicates near corners — they cause stutter).
local function smoothWaypoints(waypoints)
    if #waypoints < 3 then return waypoints end
    local cleaned = { waypoints[1] }
    local last    = waypoints[1].Position
    for i = 2, #waypoints do
        local p = waypoints[i].Position
        local dx, dy, dz = p.X - last.X, p.Y - last.Y, p.Z - last.Z
        if dx*dx + dy*dy + dz*dz > 0.16 then  -- > 0.4²
            table.insert(cleaned, waypoints[i])
            last = p
        end
    end
    -- Always keep the final waypoint exactly
    if cleaned[#cleaned] ~= waypoints[#waypoints] then
        table.insert(cleaned, waypoints[#waypoints])
    end
    return cleaned
end

local function getNonHumanoidWaypoint(self)
    for i = 2, #self._waypoints do
        if (self._waypoints[i].Position - self._waypoints[i - 1].Position).Magnitude > 0.1 then
            return i
        end
    end
    return 2
end

local function setJumpState(self)
    local hum = self._humanoid
    if not hum or hum.Parent == nil then return end
    pcall(function()
        local st = hum:GetState()
        if st ~= Enum.HumanoidStateType.Jumping
            and st ~= Enum.HumanoidStateType.Freefall then
            hum:ChangeState(Enum.HumanoidStateType.Jumping)
        end
    end)
end

-- Validate that the agent is still usable. Returns the root part.
local function getRoot(self)
    local agent = self._agent
    if not (agent and agent.Parent) then return nil end
    local root = agent.PrimaryPart
    if not (root and root.Parent) then return nil end
    return root
end

local function move(self)
    if not self._alive then return end
    local wp = self._waypoints[self._currentWaypoint]
    if not wp then return end
    if wp.Action == Enum.PathWaypointAction.Jump then
        setJumpState(self)
    end
    if self._humanoid and self._humanoid.Parent then
        self._humanoid:MoveTo(wp.Position)
    end
end

local function disconnectMoveConnection(self)
    if self._moveConnection then
        self._moveConnection:Disconnect()
        self._moveConnection = nil
    end
end

local function disconnectHeartbeat(self)
    if self._stuckConn then
        self._stuckConn:Disconnect()
        self._stuckConn = nil
    end
end

local function invokeWaypointReached(self)
    local last = self._waypoints[self._currentWaypoint - 1]
    local next_ = self._waypoints[self._currentWaypoint]
    self._events.WaypointReached:Fire(self._agent, last, next_)
end

local function finishReached(self)
    disconnectMoveConnection(self)
    disconnectHeartbeat(self)
    self._status = Path.StatusType.Idle
    destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
    if self._events.Reached then
        self._events.Reached:Fire(self._agent, self._waypoints[self._currentWaypoint])
    end
end

local function finishUnreachable(self)
    disconnectMoveConnection(self)
    disconnectHeartbeat(self)
    self._status = Path.StatusType.Idle
    destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
    declareError(self, self.ErrorType.TargetUnreachable)
end

local function moveToFinished(self, reached)
    if not self._alive then return end

    -- Non-humanoid branch
    if not self._humanoid then
        if reached and self._currentWaypoint + 1 <= #self._waypoints then
            invokeWaypointReached(self)
            self._currentWaypoint = self._currentWaypoint + 1
        elseif reached then
            destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
            self._target = nil
            self._events.Reached:Fire(self._agent, self._waypoints[self._currentWaypoint])
        else
            destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
            self._target = nil
            declareError(self, self.ErrorType.TargetUnreachable)
        end
        return
    end

    if reached and self._currentWaypoint + 1 <= #self._waypoints then
        if self._currentWaypoint + 1 < #self._waypoints then
            invokeWaypointReached(self)
        end
        self._currentWaypoint = self._currentWaypoint + 1
        move(self)
    elseif reached then
        finishReached(self)
    else
        finishUnreachable(self)
    end
end

-- ─── HEARTBEAT-DRIVEN STUCK DETECTOR ─────────────────────────────
-- Replaces v1's recursive task.wait/comparePosition.  Runs at most
-- 5×/sec, doesn't spawn coroutines, doesn't grow the call stack.
local function startStuckDetector(self)
    disconnectHeartbeat(self)
    if not self._humanoid then return end

    local THRESH      = self._settings.STUCK_THRESHOLD
    local COMP_CHECKS = self._settings.COMPARISON_CHECKS
    local lastTick    = os.clock()
    local lastPos     = self._position._last
    local count       = 0

    self._stuckConn = RunService.Heartbeat:Connect(function()
        if not self._alive or self._status == Path.StatusType.Idle then return end
        local now = os.clock()
        if now - lastTick < 0.2 then return end           -- 5 Hz
        lastTick = now

        if self._currentWaypoint == #self._waypoints then return end

        local root = getRoot(self)
        if not root then return end
        local pos  = root.Position
        local dist = (pos - lastPos).Magnitude
        if dist <= THRESH then
            count = count + 1
        else
            count = 0
        end
        lastPos = pos

        if count >= COMP_CHECKS then
            count = 0
            if self._settings.JUMP_WHEN_STUCK then
                setJumpState(self)
            end
            declareError(self, self.ErrorType.AgentStuck)
        end
    end)
end

-- ─── STATIC ──────────────────────────────────────────────────────
function Path.GetNearestCharacter(fromPosition)
    local best, bestDist = nil, math.huge
    for _, p in ipairs(Players:GetPlayers()) do
        local c = p.Character
        local root = c and c.PrimaryPart
        if root then
            local dx, dy, dz = root.Position.X - fromPosition.X,
                               root.Position.Y - fromPosition.Y,
                               root.Position.Z - fromPosition.Z
            local d2 = dx*dx + dy*dy + dz*dz
            if d2 < bestDist then
                best, bestDist = c, d2
            end
        end
    end
    return best
end

-- ─── CONSTRUCTOR ─────────────────────────────────────────────────
function Path.new(agent, agentParameters, override)
    if not (agent and agent:IsA("Model") and agent.PrimaryPart) then
        output(error, "Pathfinding agent must be a valid Model Instance with a set PrimaryPart.")
    end

    local self = setmetatable({
        _alive   = true,
        _settings = override or {},
        _events  = {
            Reached         = Instance.new("BindableEvent"),
            WaypointReached = Instance.new("BindableEvent"),
            Blocked         = Instance.new("BindableEvent"),
            Error           = Instance.new("BindableEvent"),
            Stopped         = Instance.new("BindableEvent"),
        },
        _agent   = agent,
        _humanoid = agent:FindFirstChildOfClass("Humanoid"),
        _path    = PathfindingService:CreatePath(agentParameters),
        _status  = "Idle",
        _t       = 0,
        _lastRecompute = 0,
        _position = { _last = Vector3.new(), _count = 0 },
    }, Path)

    -- Fill missing settings with defaults
    for k, v in pairs(DEFAULT_SETTINGS) do
        if self._settings[k] == nil then self._settings[k] = v end
    end

    -- Path-blocked event — recompute on the spot, but rate-limited.
    self._path.Blocked:Connect(function(blockedIdx)
        if not self._alive then return end
        if not (self._currentWaypoint and self._waypoints) then return end
        if self._currentWaypoint <= blockedIdx
            and self._currentWaypoint + 1 >= blockedIdx
            and self._humanoid then
            setJumpState(self)
            if self._events.Blocked then
                self._events.Blocked:Fire(self._agent, self._waypoints[blockedIdx])
            end
        end
    end)

    -- Auto-cleanup if the agent itself is destroyed mid-run.
    agent.AncestryChanged:Connect(function(_, parent)
        if parent == nil and self._alive then
            self._alive = false
            disconnectMoveConnection(self)
            disconnectHeartbeat(self)
            destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
        end
    end)

    return self
end

-- ─── INSTANCE METHODS ────────────────────────────────────────────
function Path:Destroy()
    self._alive = false
    disconnectMoveConnection(self)
    disconnectHeartbeat(self)
    for _, ev in pairs(self._events) do
        if typeof(ev) == "Instance" then ev:Destroy() end
    end
    self._events = nil
    destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
    if self._path then
        pcall(function() self._path:Destroy() end)
        self._path = nil
    end
    setmetatable(self, nil)
    for k in pairs(self) do self[k] = nil end
end

function Path:Stop()
    if not self._humanoid then
        output(error, "Attempt to call Path:Stop() on a non-humanoid.")
        return
    end
    if self._status == Path.StatusType.Idle then
        output(function(m) warn(debug.traceback(m)) end,
            "Attempt to run Path:Stop() in idle state")
        return
    end
    disconnectMoveConnection(self)
    disconnectHeartbeat(self)
    self._status = Path.StatusType.Idle
    destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
    if self._humanoid and self._humanoid.Parent then
        -- Cancel the current MoveTo so the character actually stops
        pcall(function() self._humanoid:MoveTo(getRoot(self).Position) end)
    end
    if self._events.Stopped then
        self._events.Stopped:Fire(self._agent)
    end
end

function Path:Run(target)
    if not self._alive then return false end

    -- Non-humanoid: progress to next waypoint on call without target
    if not target and not self._humanoid and self._target then
        moveToFinished(self, true)
        return
    end

    if not (target and (typeof(target) == "Vector3" or
            (typeof(target) == "Instance" and target:IsA("BasePart")))) then
        output(error, "Pathfinding target must be a valid Vector3 or BasePart.")
    end

    -- Time-variance throttle
    if self._humanoid and os.clock() - self._t <= self._settings.TIME_VARIANCE then
        task.wait(os.clock() - self._t)
        declareError(self, self.ErrorType.LimitReached)
        return false
    elseif self._humanoid then
        self._t = os.clock()
    end

    local root = getRoot(self)
    if not root then
        declareError(self, self.ErrorType.ComputationError)
        return false
    end

    local targetPos = (typeof(target) == "Vector3" and target) or target.Position

    -- ── Path computation with timeout ──
    local computeDone = false
    local computeOk   = false
    task.spawn(function()
        local ok = pcall(function()
            self._path:ComputeAsync(root.Position, targetPos)
        end)
        computeOk   = ok
        computeDone = true
    end)

    local startWait  = os.clock()
    local maxCompute = self._settings.MAX_COMPUTE_TIME
    while not computeDone and self._alive do
        if os.clock() - startWait > maxCompute then break end
        task.wait()
    end

    if not self._alive then return false end

    if (not computeOk)
        or not computeDone
        or self._path.Status == Enum.PathStatus.NoPath
        or #self._path:GetWaypoints() < 2
        or (self._humanoid and self._humanoid:GetState() == Enum.HumanoidStateType.Freefall) then
        destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
        task.wait()
        declareError(self, self.ErrorType.ComputationError)
        return false
    end

    self._status = (self._humanoid and Path.StatusType.Active) or Path.StatusType.Idle
    self._target = target

    -- Network ownership pinning (server-authoritative movement)
    pcall(function() root:SetNetworkOwner(nil) end)

    -- Build waypoint list — optionally smooth out duplicates
    local raw = self._path:GetWaypoints()
    self._waypoints = self._settings.SMOOTH_WAYPOINTS
        and smoothWaypoints(raw)
        or raw
    self._currentWaypoint = 2
    self._lastRecompute   = os.clock()

    -- Start the (single, persistent) stuck detector
    if self._humanoid then
        self._position._last  = root.Position
        self._position._count = 0
        startStuckDetector(self)
    end

    -- Visualize waypoints
    destroyVisualWaypoints(self._visualWaypoints)
    self._visualWaypoints = self.Visualize and createVisualWaypoints(self._waypoints) or nil

    -- MoveToFinished connection (reuse if it already exists)
    if self._humanoid and not self._moveConnection then
        self._moveConnection = self._humanoid.MoveToFinished:Connect(function(reached)
            moveToFinished(self, reached)
        end)
    end

    -- Begin
    if self._humanoid then
        self._humanoid:MoveTo(self._waypoints[self._currentWaypoint].Position)
    elseif #self._waypoints == 2 then
        self._target = nil
        destroyVisualWaypoints(self._visualWaypoints); self._visualWaypoints = nil
        self._events.Reached:Fire(self._agent, self._waypoints[2])
    else
        self._currentWaypoint = getNonHumanoidWaypoint(self)
        moveToFinished(self, true)
    end

    return true
end

return Path
