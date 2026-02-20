-- TrafficService.luau
-- Server-side traffic simulation with:
--   • Right-hand traffic laws
--   • Proper wide left turns
--   • Token-locked intersections (one-at-a-time with FIFO queue)
--   • Realistic acceleration / deceleration (IDM-inspired)
--   • HARD braking at intersections when conflicting vehicles are nearby
--   • Graduated emergency braking (early detection, smooth slowdown)
--   • No false slowdowns from adjacent-lane vehicles
--   • Safe overtaking via lateral offset (never mutates waypoints)
--   • Smooth Catmull-Rom spline movement

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

---------------------------------------------------------------------------
-- CONFIG
---------------------------------------------------------------------------
local CONFIG = {
	AgentCount = 50,
	SpeedMin = 38,
	SpeedMax = 60,
	MarkerSize = Vector3.new(10, 2, 10),
	MarkerY = 2,

	LaneOffset = 0.45,
	OncomingOffset = 0.30,

	ConnectMaxGap = 10,
	ConnectSearchRad = 45,
	ConnectAngleCos = -0.3,

	CurveResolution = 8,
	LaneSamples = 6,

	PositionSmooth = 10,
	OrientSmooth = 8,

	WeightStraight = 5,
	WeightSlightTurn = 3,
	WeightTurn = 2,
	WeightSharpTurn = 1,
	WeightUturn = 0.2,

	LeftTurnSwingOut = 0.6,
	LeftTurnArcRes = 10,

	VehicleLength = 12,

	MaxAcceleration = 18,
	ComfortBraking = 22,
	EmergencyBraking = 60,
	MaxBraking = 90,

	TimeHeadway = 1.5,
	MinGap = 16,
	MinJamGap = 8,
	DesiredGapFactor = 1.0,

	ReactionTime = 0.15,
	JamResumeDelay = 0.6,
	JamResumeJitter = 0.3,

	DetectionRangeBase = 80,
	DetectionRangePerSpeed = 0.8,
	DetectionAheadDot = 0.75,
	DetectionLateral = 8,

	CollisionHardStop = 14,
	CollisionBrakeRadius = 40,

	OvertakeCheckDist = 80,
	OvertakeSpeedRatio = 0.7,
	OvertakeCooldown = 5,
	OvertakeMinSpeed = 8,

	JunctionDetectRadius = 50,
	JunctionStopRadius = 25,
	JunctionClearRadius = 45,
	JunctionMaxOccupants = 1,
	JunctionMinWait = 0.6,
	JunctionMaxWait = 8.0,
	JunctionExitCooldown = 2.0,
	JunctionCreepSpeed = 2,

	JunctionConflictRadius = 55,
	JunctionHardBrakeRadius = 35,
	JunctionApproachCreep = 3,
	JunctionFreeApproachMult = 0.5,
	JunctionCrossingSpeed = 20,
	JunctionConflictDot = 0.5,
}

---------------------------------------------------------------------------
-- UTILITY
---------------------------------------------------------------------------

local function safeUnit(v: Vector3, fallback: Vector3?): Vector3
	local m = v.Magnitude
	if m > 0.001 then
		return v / m
	end
	return fallback or Vector3.new(0, 0, 1)
end

local function catmullRom(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: number): Vector3
	local t2 = t * t
	local t3 = t2 * t
	return 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
end

local function catmullRomDeriv(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: number): Vector3
	local t2 = t * t
	return 0.5 * ((-p0 + p2) + (4 * p0 - 10 * p1 + 8 * p2 - 2 * p3) * t + (-3 * p0 + 9 * p1 - 9 * p2 + 3 * p3) * t2)
end

local function signedAngleXZ(from: Vector3, to: Vector3): number
	local f = safeUnit(Vector3.new(from.X, 0, from.Z))
	local t = safeUnit(Vector3.new(to.X, 0, to.Z))
	local dot = math.clamp(f:Dot(t), -1, 1)
	local angle = math.deg(math.acos(dot))
	local cross = f.X * t.Z - f.Z * t.X
	if cross < 0 then
		angle = -angle
	end
	return angle
end

local function classifyTurn(angleDeg: number): (string, number)
	local abs = math.abs(angleDeg)
	local side = if angleDeg >= 0 then "right" else "left"
	if abs < 15 then
		return "straight", CONFIG.WeightStraight
	elseif abs < 40 then
		return "slight_" .. side, CONFIG.WeightSlightTurn
	elseif abs < 100 then
		return side, CONFIG.WeightTurn
	elseif abs < 150 then
		return "sharp_" .. side, CONFIG.WeightSharpTurn
	else
		return "uturn", CONFIG.WeightUturn
	end
end

local function isLeftTurnClass(turnClass: string): boolean
	return turnClass == "left" or turnClass == "slight_left" or turnClass == "sharp_left"
end

---------------------------------------------------------------------------
-- TYPES
---------------------------------------------------------------------------

export type RoadSegment = {
	id: number,
	part: BasePart,
	center: Vector3,
	look: Vector3,
	right: Vector3,
	up: Vector3,
	halfLen: number,
	halfWid: number,
	height: number,
	frontCenter: Vector3,
	backCenter: Vector3,
}

export type AdjEntry = {
	toSeg: number,
	toEnd: string,
	gap: number,
	turnAngle: number,
	turnClass: string,
	turnWeight: number,
	isLeft: boolean,
	curvePoints: { Vector3 },
	junctionId: number,
}

export type Waypoint = {
	position: Vector3,
	direction: Vector3,
	isOnRoad: boolean,
	segIdx: number,
	segDir: string,
	segT: number,
}

export type Junction = {
	id: number,
	center: Vector3,
	approaches: { string },
	queue: { number },
	occupants: { [number]: boolean },
	occupantCount: number,
}

export type Agent = {
	id: number,
	segIdx: number,
	direction: string,
	currentSpeed: number,
	targetSpeed: number,
	baseSpeed: number,
	marker: BasePart,

	waypoints: { Waypoint },
	wpIndex: number,
	wpT: number,

	smoothPos: Vector3,
	smoothLook: Vector3,

	chosenNext: AdjEntry?,
	hasChosen: boolean,

	overtaking: boolean,
	overtakeCooldownTimer: number,
	laneOffset: number,
	laneOffsetTarget: number,
	laneOffsetSpeed: number,

	leaderId: number,
	leaderDist: number,
	closingRate: number,
	followTargetSpeed: number,
	reactionTimer: number,
	pendingLeaderId: number,
	pendingLeaderDist: number,

	stoppedTimer: number,
	resumeDelay: number,
	resuming: boolean,

	emergencyBrakeMult: number,

	junctionSpeedCap: number,

	junctionState: string,
	junctionId: number,
	junctionWaitTime: number,
	junctionExitCooldown: number,
	inQueue: boolean,
}

---------------------------------------------------------------------------
-- STATE
---------------------------------------------------------------------------
local Segments: { RoadSegment } = {}
local Adjacency: { [string]: { AdjEntry } } = {}
local Junctions: { [number]: Junction } = {}
local JunctionsByApproach: { [string]: number } = {}
local Agents: { Agent } = {}
local AgentById: { [number]: Agent } = {}
local Container: Folder = nil :: any
local NextJunctionId = 0

local function getAgent(id: number): Agent?
	if id < 1 then
		return nil
	end
	return AgentById[id]
end

---------------------------------------------------------------------------
-- SEGMENT EXTRACTION
---------------------------------------------------------------------------

local function extractSegments(parts: { BasePart }): { RoadSegment }
	local segs: { RoadSegment } = {}
	for i, p in ipairs(parts) do
		local cf = p.CFrame
		segs[i] = {
			id = i,
			part = p,
			center = cf.Position,
			look = cf.LookVector,
			right = cf.RightVector,
			up = cf.UpVector,
			halfLen = p.Size.Z / 2,
			halfWid = p.Size.X / 2,
			height = p.Size.Y,
			frontCenter = cf.Position + cf.LookVector * (p.Size.Z / 2),
			backCenter = cf.Position - cf.LookVector * (p.Size.Z / 2),
		}
	end
	return segs
end

---------------------------------------------------------------------------
-- LANE HELPERS
---------------------------------------------------------------------------

local function getEndpoint(seg: RoadSegment, endName: string): Vector3
	return if endName == "front" then seg.frontCenter else seg.backCenter
end

local function getEndOutward(seg: RoadSegment, endName: string): Vector3
	return if endName == "front" then seg.look else -seg.look
end

local function dirFromEntry(entryEnd: string): string
	return if entryEnd == "back" then "forward" else "backward"
end

local function exitEndFor(direction: string): string
	return if direction == "forward" then "front" else "back"
end

local function travelDir(seg: RoadSegment, direction: string): Vector3
	return if direction == "forward" then seg.look else -seg.look
end

local function rightOfTravel(seg: RoadSegment, direction: string): Vector3
	return if direction == "forward" then seg.right else -seg.right
end

local function lanePos(seg: RoadSegment, direction: string, t: number): Vector3
	local entry = if direction == "forward" then seg.backCenter else seg.frontCenter
	local ex = if direction == "forward" then seg.frontCenter else seg.backCenter
	local rgt = rightOfTravel(seg, direction)
	return entry:Lerp(ex, t)
		+ rgt * (seg.halfWid * CONFIG.LaneOffset)
		+ Vector3.new(0, seg.height / 2 + CONFIG.MarkerY, 0)
end

---------------------------------------------------------------------------
-- CURVE GENERATION
---------------------------------------------------------------------------

local function generateStandardCurve(
	fromSeg: RoadSegment,
	fromDir: string,
	toSeg: RoadSegment,
	toDir: string,
	gap: number
): { Vector3 }
	local exitP = lanePos(fromSeg, fromDir, 1)
	local entryP = lanePos(toSeg, toDir, 0)
	local exitD = travelDir(fromSeg, fromDir)
	local entryD = travelDir(toSeg, toDir)
	local h = math.max(gap * 0.5, 3)
	local pts: { Vector3 } = {}
	for i = 0, CONFIG.CurveResolution do
		table.insert(pts, catmullRom(exitP - exitD * h, exitP, entryP, entryP + entryD * h, i / CONFIG.CurveResolution))
	end
	return pts
end

local function generateLeftTurnCurve(
	fromSeg: RoadSegment,
	fromDir: string,
	toSeg: RoadSegment,
	toDir: string,
	gap: number
): { Vector3 }
	local exitP = lanePos(fromSeg, fromDir, 1)
	local entryP = lanePos(toSeg, toDir, 0)
	local exitD = travelDir(fromSeg, fromDir)
	local entryD = travelDir(toSeg, toDir)
	local swing = math.max(gap * CONFIG.LeftTurnSwingOut, 4)
	local pullOut = exitP + exitD * swing
	local pts: { Vector3 } = {}
	local res = CONFIG.LeftTurnArcRes
	local straight = math.floor(res * 0.3)
	for i = 0, straight do
		table.insert(pts, exitP:Lerp(pullOut, i / straight))
	end
	for i = 1, res - straight do
		local t = i / (res - straight)
		table.insert(pts, catmullRom(exitP, pullOut, entryP, entryP + entryD * swing, t))
	end
	return pts
end

---------------------------------------------------------------------------
-- JUNCTION DETECTION
---------------------------------------------------------------------------

local function clusterJunctions(adj: { [string]: { AdjEntry } })
	type CenterInfo = { center: Vector3, key: string, adjIdx: number }
	local allCenters: { CenterInfo } = {}

	for key, entries in pairs(adj) do
		for idx, entry in ipairs(entries) do
			local segIdStr = string.match(key, "^(%d+)_")
			local endStr = string.match(key, "_(.+)$")
			if not segIdStr or not endStr then
				continue
			end
			local segId = tonumber(segIdStr)
			if not segId or not Segments[segId] then
				continue
			end
			local exitP = getEndpoint(Segments[segId], endStr)
			local entryP = getEndpoint(Segments[entry.toSeg], entry.toEnd)
			local center = exitP:Lerp(entryP, 0.5)
			table.insert(allCenters, { center = center, key = key, adjIdx = idx })
		end
	end

	local assigned: { [number]: number } = {}
	for i, ci in ipairs(allCenters) do
		if assigned[i] then
			continue
		end
		NextJunctionId += 1
		local jId = NextJunctionId
		local sumPos = ci.center
		local count = 1
		assigned[i] = jId
		local members = { i }
		for j, cj in ipairs(allCenters) do
			if i == j or assigned[j] then
				continue
			end
			if (ci.center - cj.center).Magnitude < CONFIG.JunctionDetectRadius then
				assigned[j] = jId
				sumPos = sumPos + cj.center
				count += 1
				table.insert(members, j)
			end
		end
		local avgCenter = sumPos / count
		local junction: Junction = {
			id = jId,
			center = avgCenter,
			approaches = {},
			queue = {},
			occupants = {},
			occupantCount = 0,
		}
		local approachSet: { [string]: boolean } = {}
		for _, mIdx in ipairs(members) do
			local info = allCenters[mIdx]
			adj[info.key][info.adjIdx].junctionId = jId
			if not approachSet[info.key] then
				approachSet[info.key] = true
				table.insert(junction.approaches, info.key)
			end
			JunctionsByApproach[info.key] = jId
		end
		Junctions[jId] = junction
	end

	local multiCount = 0
	for _, j in pairs(Junctions) do
		if #j.approaches > 2 then
			multiCount += 1
		end
	end
	print(string.format("[Traffic] Junctions: %d total, %d multi-approach.", NextJunctionId, multiCount))
end

---------------------------------------------------------------------------
-- GRAPH CONSTRUCTION
---------------------------------------------------------------------------

local function buildGraph(segs: { RoadSegment })
	local adj: { [string]: { AdjEntry } } = {}
	local ends = { "front", "back" }

	for i = 1, #segs do
		for _, endA in ipairs(ends) do
			local posA = getEndpoint(segs[i], endA)
			local outA = getEndOutward(segs[i], endA)
			local key = i .. "_" .. endA
			if not adj[key] then
				adj[key] = {}
			end
			for j = 1, #segs do
				if i == j then
					continue
				end
				for _, endB in ipairs(ends) do
					local posB = getEndpoint(segs[j], endB)
					local dist = (posA - posB).Magnitude
					if dist > CONFIG.ConnectSearchRad then
						continue
					end
					if dist > CONFIG.ConnectMaxGap then
						local toB = safeUnit(posB - posA, outA)
						if outA:Dot(toB) < CONFIG.ConnectAngleCos then
							continue
						end
					end
					local arriveDir = if endA == "front" then segs[i].look else -segs[i].look
					local departDir = if endB == "back" then segs[j].look else -segs[j].look
					local angle = signedAngleXZ(arriveDir, departDir)
					local turnClass, turnWeight = classifyTurn(angle)
					local leftTurn = isLeftTurnClass(turnClass)
					local fromDir = if endA == "front" then "forward" else "backward"
					local toDir = dirFromEntry(endB)
					local curve = if leftTurn
						then generateLeftTurnCurve(segs[i], fromDir, segs[j], toDir, dist)
						else generateStandardCurve(segs[i], fromDir, segs[j], toDir, dist)
					table.insert(adj[key], {
						toSeg = j,
						toEnd = endB,
						gap = dist,
						turnAngle = angle,
						turnClass = turnClass,
						turnWeight = turnWeight,
						isLeft = leftTurn,
						curvePoints = curve,
						junctionId = 0,
					})
				end
			end
			table.sort(adj[key], function(a, b)
				return a.gap < b.gap
			end)
		end
	end

	for i = 1, #segs do
		for _, endA in ipairs(ends) do
			local key = i .. "_" .. endA
			if not adj[key] then
				adj[key] = {}
			end
			if #adj[key] == 0 then
				local posA = getEndpoint(segs[i], endA)
				local bestD, bestJ, bestE = math.huge, -1, ""
				for j = 1, #segs do
					if i == j then
						continue
					end
					for _, endB in ipairs(ends) do
						local d = (posA - getEndpoint(segs[j], endB)).Magnitude
						if d < bestD then
							bestD, bestJ, bestE = d, j, endB
						end
					end
				end
				if bestJ > 0 then
					local arriveDir = if endA == "front" then segs[i].look else -segs[i].look
					local departDir = if bestE == "back" then segs[bestJ].look else -segs[bestJ].look
					local angle = signedAngleXZ(arriveDir, departDir)
					local tc, tw = classifyTurn(angle)
					local lt = isLeftTurnClass(tc)
					local fromDir = if endA == "front" then "forward" else "backward"
					local toDir = dirFromEntry(bestE)
					local curve = if lt
						then generateLeftTurnCurve(segs[i], fromDir, segs[bestJ], toDir, bestD)
						else generateStandardCurve(segs[i], fromDir, segs[bestJ], toDir, bestD)
					table.insert(adj[key], {
						toSeg = bestJ,
						toEnd = bestE,
						gap = bestD,
						turnAngle = angle,
						turnClass = tc,
						turnWeight = tw,
						isLeft = lt,
						curvePoints = curve,
						junctionId = 0,
					})
				end
			end
		end
	end

	Adjacency = adj
	clusterJunctions(adj)

	local totalC = 0
	for _, e in pairs(adj) do
		totalC += #e
	end
	print(string.format("[Traffic] Graph: %d segments, %d connections.", #segs, totalC))
end

---------------------------------------------------------------------------
-- JUNCTION QUEUE
---------------------------------------------------------------------------

local function junctionAddToQueue(jId: number, agentId: number)
	local j = Junctions[jId]
	if not j then
		return
	end
	for _, id in ipairs(j.queue) do
		if id == agentId then
			return
		end
	end
	table.insert(j.queue, agentId)
end

local function junctionRemoveFromQueue(jId: number, agentId: number)
	local j = Junctions[jId]
	if not j then
		return
	end
	for i, id in ipairs(j.queue) do
		if id == agentId then
			table.remove(j.queue, i)
			break
		end
	end
end

local function junctionGetQueuePos(jId: number, agentId: number): number
	local j = Junctions[jId]
	if not j then
		return 999
	end
	for i, id in ipairs(j.queue) do
		if id == agentId then
			return i
		end
	end
	return 999
end

local function junctionEnter(jId: number, agentId: number)
	local j = Junctions[jId]
	if not j then
		return
	end
	if not j.occupants[agentId] then
		j.occupants[agentId] = true
		j.occupantCount += 1
	end
	junctionRemoveFromQueue(jId, agentId)
end

local function junctionExit(jId: number, agentId: number)
	local j = Junctions[jId]
	if not j then
		return
	end
	if j.occupants[agentId] then
		j.occupants[agentId] = nil
		j.occupantCount -= 1
	end
	junctionRemoveFromQueue(jId, agentId)
end

local function junctionCanEnter(jId: number, agentId: number): boolean
	local j = Junctions[jId]
	if not j then
		return true
	end
	if j.occupants[agentId] then
		return true
	end
	if j.occupantCount >= CONFIG.JunctionMaxOccupants then
		return false
	end
	return junctionGetQueuePos(jId, agentId) <= 1
end

---------------------------------------------------------------------------
-- COUNT CONFLICTING AGENTS NEAR JUNCTION
---------------------------------------------------------------------------

local function countConflictingAgentsAtJunction(jId: number, self: Agent): number
	local j = Junctions[jId]
	if not j then
		return 0
	end
	local center = j.center
	local radius = CONFIG.JunctionConflictRadius
	local myLook = self.smoothLook
	local count = 0

	for _, other in ipairs(Agents) do
		if other.id == self.id then
			continue
		end
		local dist = (other.smoothPos - center).Magnitude
		if dist > radius then
			continue
		end
		local dirDot = myLook:Dot(other.smoothLook)
		if dirDot > CONFIG.JunctionConflictDot then
			continue
		end
		count += 1
	end

	return count
end

---------------------------------------------------------------------------
-- TURN DECISION
---------------------------------------------------------------------------

local function getExitOptions(segIdx: number, direction: string): { AdjEntry }
	return Adjacency[segIdx .. "_" .. exitEndFor(direction)] or {}
end

local function chooseTurn(options: { AdjEntry }): AdjEntry
	if #options == 1 then
		return options[1]
	end
	local totalW = 0
	for _, o in ipairs(options) do
		totalW += o.turnWeight
	end
	local roll = math.random() * totalW
	local accum = 0
	for _, o in ipairs(options) do
		accum += o.turnWeight
		if roll <= accum then
			return o
		end
	end
	return options[1]
end

local function preDecide(agent: Agent)
	if agent.hasChosen then
		return
	end
	local options = getExitOptions(agent.segIdx, agent.direction)
	if #options == 0 then
		agent.chosenNext = nil
	else
		agent.chosenNext = chooseTurn(options)
	end
	agent.hasChosen = true
end

---------------------------------------------------------------------------
-- WAYPOINTS
---------------------------------------------------------------------------

local function wpFromSegment(segIdx: number, direction: string): { Waypoint }
	local seg = Segments[segIdx]
	local dir = travelDir(seg, direction)
	local flat = safeUnit(Vector3.new(dir.X, 0, dir.Z), dir)
	local wps: { Waypoint } = {}
	for i = 0, CONFIG.LaneSamples do
		local t = i / CONFIG.LaneSamples
		table.insert(wps, {
			position = lanePos(seg, direction, t),
			direction = flat,
			isOnRoad = true,
			segIdx = segIdx,
			segDir = direction,
			segT = t,
		})
	end
	return wps
end

local function wpFromCurve(pts: { Vector3 }): { Waypoint }
	local wps: { Waypoint } = {}
	for i, pos in ipairs(pts) do
		local dir: Vector3
		if i < #pts then
			dir = safeUnit(pts[i + 1] - pos)
		elseif i > 1 then
			dir = safeUnit(pos - pts[i - 1])
		else
			dir = Vector3.new(0, 0, 1)
		end
		table.insert(wps, {
			position = pos,
			direction = safeUnit(Vector3.new(dir.X, 0, dir.Z), dir),
			isOnRoad = false,
			segIdx = 0,
			segDir = "",
			segT = 0,
		})
	end
	return wps
end

local function appendWps(agent: Agent, wps: { Waypoint })
	for _, wp in ipairs(wps) do
		table.insert(agent.waypoints, wp)
	end
end

---------------------------------------------------------------------------
-- SPLINE
---------------------------------------------------------------------------

local function evalSpline(wps: { Waypoint }, idx: number, t: number): (Vector3, Vector3)
	local n = #wps
	if n < 2 then
		if n == 1 then
			return wps[1].position, wps[1].direction
		end
		return Vector3.zero, Vector3.new(0, 0, 1)
	end
	local i0 = math.clamp(idx - 1, 1, n)
	local i1 = math.clamp(idx, 1, n)
	local i2 = math.clamp(idx + 1, 1, n)
	local i3 = math.clamp(idx + 2, 1, n)
	local pos = catmullRom(wps[i0].position, wps[i1].position, wps[i2].position, wps[i3].position, t)
	local tang = catmullRomDeriv(wps[i0].position, wps[i1].position, wps[i2].position, wps[i3].position, t)
	local look = safeUnit(tang, wps[i1].direction)
	return pos, safeUnit(Vector3.new(look.X, 0, look.Z), look)
end

---------------------------------------------------------------------------
-- SAME-LANE LEADER DETECTION
---------------------------------------------------------------------------

local function findLeaderAhead(self: Agent): (number, number)
	local myPos = self.smoothPos
	local myLook = self.smoothLook
	local myRight = Vector3.new(myLook.Z, 0, -myLook.X)
	local detRange = CONFIG.DetectionRangeBase + self.currentSpeed * CONFIG.DetectionRangePerSpeed

	local bestDist = detRange
	local foundId = 0

	for _, other in ipairs(Agents) do
		if other.id == self.id then
			continue
		end

		local delta = other.smoothPos - myPos
		local dist = delta.Magnitude
		if dist > detRange or dist < 0.3 then
			continue
		end

		local deltaUnit = safeUnit(delta)

		local forwardDot = myLook:Dot(deltaUnit)
		if forwardDot < CONFIG.DetectionAheadDot then
			continue
		end

		local lateralDist = math.abs(myRight:Dot(delta))
		if lateralDist > CONFIG.DetectionLateral then
			continue
		end

		local dirDot = myLook:Dot(other.smoothLook)
		if dirDot < 0.5 then
			continue
		end

		if dist < bestDist then
			bestDist = dist
			foundId = other.id
		end
	end

	return foundId, bestDist
end

---------------------------------------------------------------------------
-- EMERGENCY BRAKE CHECK (graduated, not binary)
-- Returns a speed multiplier from 0 to 1.
-- 1 = no emergency, 0 = full stop.
-- Checks a wider area than following detection to catch edge cases
-- where the IDM model hasn't locked onto a leader yet.
---------------------------------------------------------------------------

local function computeEmergencyBrakeMult(self: Agent): number
	local myPos = self.smoothPos
	local myLook = self.smoothLook
	local myRight = Vector3.new(myLook.Z, 0, -myLook.X)

	local worstMult = 1.0

	for _, other in ipairs(Agents) do
		if other.id == self.id then
			continue
		end

		local delta = other.smoothPos - myPos
		local dist = delta.Magnitude

		if dist > CONFIG.CollisionBrakeRadius then
			continue
		end

		local deltaUnit = safeUnit(delta)

		-- Must be ahead of us
		local forwardDot = myLook:Dot(deltaUnit)
		if forwardDot < 0.6 then
			continue
		end

		-- Must be in or near our lane
		local lateralDist = math.abs(myRight:Dot(delta))
		if lateralDist > CONFIG.DetectionLateral * 1.5 then
			continue
		end

		-- Must be going roughly same direction (not oncoming or crossing)
		local dirDot = myLook:Dot(other.smoothLook)
		if dirDot < 0.3 then
			continue
		end

		-- Graduated response based on distance
		local mult: number
		if dist < CONFIG.CollisionHardStop then
			mult = 0
		elseif dist < CONFIG.CollisionHardStop * 2 then
			local t = (dist - CONFIG.CollisionHardStop) / CONFIG.CollisionHardStop
			mult = t * 0.15
		elseif dist < CONFIG.CollisionBrakeRadius * 0.6 then
			local rangeStart = CONFIG.CollisionHardStop * 2
			local rangeEnd = CONFIG.CollisionBrakeRadius * 0.6
			local t = (dist - rangeStart) / math.max(rangeEnd - rangeStart, 1)
			mult = 0.15 + t * 0.45
		elseif dist < CONFIG.CollisionBrakeRadius then
			local rangeStart = CONFIG.CollisionBrakeRadius * 0.6
			local rangeEnd = CONFIG.CollisionBrakeRadius
			local t = (dist - rangeStart) / math.max(rangeEnd - rangeStart, 1)
			mult = 0.6 + t * 0.4
		else
			mult = 1
		end

		-- Scale by how directly ahead they are
		local importance = math.clamp((forwardDot - 0.6) / 0.4, 0, 1)
		mult = 1 - (1 - mult) * importance

		if mult < worstMult then
			worstMult = mult
		end
	end

	return worstMult
end

---------------------------------------------------------------------------
-- ONCOMING CHECK FOR OVERTAKE
---------------------------------------------------------------------------

local function isOncomingClear(self: Agent): boolean
	local myPos = self.smoothPos
	local myLook = self.smoothLook
	for _, other in ipairs(Agents) do
		if other.id == self.id then
			continue
		end
		local delta = other.smoothPos - myPos
		local dist = delta.Magnitude
		if dist > CONFIG.OvertakeCheckDist then
			continue
		end
		if myLook:Dot(safeUnit(delta)) < 0.1 then
			continue
		end
		if myLook:Dot(other.smoothLook) > -0.3 then
			continue
		end
		local rightVec = Vector3.new(myLook.Z, 0, -myLook.X)
		if math.abs(rightVec:Dot(delta)) > 14 then
			continue
		end
		return false
	end
	return true
end

---------------------------------------------------------------------------
-- JUNCTION STATE MACHINE
---------------------------------------------------------------------------

local function updateJunction(agent: Agent, dt: number)
	if agent.junctionExitCooldown > 0 then
		agent.junctionExitCooldown -= dt
	end

	local state = agent.junctionState
	agent.junctionSpeedCap = math.huge

	if state == "none" then
		if agent.junctionExitCooldown > 0 then
			return
		end
		if not agent.chosenNext then
			return
		end
		local jId = agent.chosenNext.junctionId
		if jId == 0 then
			return
		end
		local j = Junctions[jId]
		if not j then
			return
		end
		local distToJunction = (agent.smoothPos - j.center).Magnitude
		if distToJunction < CONFIG.JunctionDetectRadius then
			agent.junctionState = "approaching"
			agent.junctionId = jId
			agent.junctionWaitTime = 0
			agent.inQueue = false
		end
	elseif state == "approaching" then
		local j = Junctions[agent.junctionId]
		if not j then
			agent.junctionState = "none"
			return
		end

		local distToJunction = (agent.smoothPos - j.center).Magnitude
		local conflicts = countConflictingAgentsAtJunction(agent.junctionId, agent)

		if not agent.inQueue and distToJunction < CONFIG.JunctionStopRadius * 2.5 then
			junctionAddToQueue(agent.junctionId, agent.id)
			agent.inQueue = true
		end

		if conflicts > 0 then
			if distToJunction < CONFIG.JunctionHardBrakeRadius then
				agent.junctionSpeedCap = 0
				agent.currentSpeed = 0
			elseif distToJunction < CONFIG.JunctionDetectRadius then
				agent.junctionSpeedCap = CONFIG.JunctionApproachCreep
				if agent.currentSpeed > CONFIG.JunctionApproachCreep * 2 then
					agent.currentSpeed = CONFIG.JunctionApproachCreep * 2
				end
			end
		else
			if distToJunction < CONFIG.JunctionDetectRadius then
				agent.junctionSpeedCap = agent.baseSpeed * CONFIG.JunctionFreeApproachMult
			end
		end

		if distToJunction < CONFIG.JunctionStopRadius then
			agent.junctionState = "waiting"
			agent.junctionWaitTime = 0
			if not agent.inQueue then
				junctionAddToQueue(agent.junctionId, agent.id)
				agent.inQueue = true
			end
		end
	elseif state == "waiting" then
		local j = Junctions[agent.junctionId]
		if not j then
			agent.junctionState = "none"
			return
		end

		agent.junctionWaitTime += dt
		local conflicts = countConflictingAgentsAtJunction(agent.junctionId, agent)

		if conflicts > 0 then
			agent.junctionSpeedCap = 0
			agent.currentSpeed = 0
		else
			agent.junctionSpeedCap = CONFIG.JunctionCreepSpeed
		end

		local canGo = junctionCanEnter(agent.junctionId, agent.id)
		if agent.junctionWaitTime < CONFIG.JunctionMinWait then
			canGo = false
		end
		if agent.junctionWaitTime > CONFIG.JunctionMaxWait then
			canGo = true
		end

		if canGo then
			local blockingInside = false
			for _, other in ipairs(Agents) do
				if other.id == agent.id then
					continue
				end
				if other.junctionState == "crossing" and other.junctionId == agent.junctionId then
					local dirDot = agent.smoothLook:Dot(other.smoothLook)
					if dirDot < CONFIG.JunctionConflictDot then
						blockingInside = true
						break
					end
				end
			end
			if blockingInside then
				canGo = false
				agent.junctionSpeedCap = 0
				agent.currentSpeed = 0
			end
		end

		if canGo then
			junctionEnter(agent.junctionId, agent.id)
			agent.junctionState = "crossing"
		end
	elseif state == "crossing" then
		local j = Junctions[agent.junctionId]
		if not j then
			agent.junctionState = "none"
			return
		end

		agent.junctionSpeedCap = CONFIG.JunctionCrossingSpeed

		local distToJunction = (agent.smoothPos - j.center).Magnitude
		if distToJunction > CONFIG.JunctionClearRadius then
			junctionExit(agent.junctionId, agent.id)
			agent.junctionState = "none"
			agent.junctionExitCooldown = CONFIG.JunctionExitCooldown
			agent.inQueue = false
		end
	end
end

---------------------------------------------------------------------------
-- FOLLOWING
---------------------------------------------------------------------------

local function computeDesiredGap(selfSpeed: number, closingRate: number): number
	local s0 = CONFIG.MinGap
	local vT = selfSpeed * CONFIG.TimeHeadway
	local interaction = selfSpeed
		* closingRate
		/ (2 * math.sqrt(math.max(CONFIG.MaxAcceleration * CONFIG.ComfortBraking, 1)))
	return (s0 + math.max(0, vT + interaction)) * CONFIG.DesiredGapFactor
end

local function updateFollowing(agent: Agent, dt: number)
	local foundId, foundDist = findLeaderAhead(agent)

	if foundId > 0 then
		if agent.pendingLeaderId ~= foundId then
			agent.pendingLeaderId = foundId
			agent.pendingLeaderDist = foundDist
			agent.reactionTimer = if agent.leaderId < 1 then CONFIG.ReactionTime else CONFIG.ReactionTime * 0.5
		else
			agent.pendingLeaderDist = foundDist
			agent.reactionTimer -= dt
		end
		if agent.reactionTimer <= 0 then
			agent.leaderId = agent.pendingLeaderId
			agent.leaderDist = agent.pendingLeaderDist
		end
	else
		agent.pendingLeaderId = 0
		agent.pendingLeaderDist = math.huge
		if agent.leaderId > 0 then
			agent.reactionTimer -= dt
			if agent.reactionTimer <= -CONFIG.ReactionTime then
				agent.leaderId = 0
				agent.leaderDist = math.huge
			end
		end
	end

	local leader = getAgent(agent.leaderId)
	if leader then
		agent.leaderDist = (leader.smoothPos - agent.smoothPos).Magnitude
	else
		agent.leaderId = 0
		agent.leaderDist = math.huge
	end

	local detRange = CONFIG.DetectionRangeBase + agent.currentSpeed * CONFIG.DetectionRangePerSpeed

	if leader and agent.leaderDist < detRange then
		local leaderSpeed = leader.currentSpeed
		local closingRate = agent.currentSpeed - leaderSpeed
		agent.closingRate = closingRate

		local gap = math.max(agent.leaderDist - CONFIG.VehicleLength, 0.1)
		local desiredGap = computeDesiredGap(agent.currentSpeed, closingRate)
		local gapDeficit = desiredGap - gap

		if gapDeficit <= 0 then
			agent.followTargetSpeed = agent.baseSpeed
		else
			local urgency = math.clamp(gapDeficit / math.max(desiredGap, 1), 0, 1)
			if gap < CONFIG.MinJamGap then
				agent.followTargetSpeed = 0
				agent.currentSpeed = 0
			elseif gap < CONFIG.MinGap then
				agent.followTargetSpeed = math.max(0, leaderSpeed * 0.3 * (1 - urgency))
				if agent.currentSpeed > agent.followTargetSpeed * 1.5 + 2 then
					agent.currentSpeed = agent.followTargetSpeed * 1.5 + 2
				end
			else
				local targetFraction = 1 - urgency * 0.6
				agent.followTargetSpeed = math.max(0, leaderSpeed * targetFraction)
			end
		end

		if
			not agent.overtaking
			and agent.junctionState == "none"
			and agent.overtakeCooldownTimer <= 0
			and agent.currentSpeed > CONFIG.OvertakeMinSpeed
			and gap < desiredGap * 0.8
			and leaderSpeed < agent.baseSpeed * CONFIG.OvertakeSpeedRatio
			and agent.stoppedTimer < 0.5
		then
			if isOncomingClear(agent) then
				agent.overtaking = true
				agent.laneOffsetTarget = -1
				agent.laneOffsetSpeed = 3.0
				agent.overtakeCooldownTimer = CONFIG.OvertakeCooldown
				agent.followTargetSpeed = agent.baseSpeed
			end
		end
	else
		agent.followTargetSpeed = agent.baseSpeed
		agent.closingRate = 0
	end

	if agent.currentSpeed < 0.5 and agent.followTargetSpeed < 0.5 then
		agent.stoppedTimer += dt
		agent.resuming = false
	elseif agent.currentSpeed < 0.5 and agent.followTargetSpeed > 0.5 then
		if not agent.resuming then
			agent.resuming = true
			agent.resumeDelay = CONFIG.JamResumeDelay + math.random() * CONFIG.JamResumeJitter
		end
		if agent.resumeDelay > 0 then
			agent.resumeDelay -= dt
			agent.followTargetSpeed = 0
		else
			agent.stoppedTimer = 0
		end
	else
		agent.stoppedTimer = 0
		agent.resuming = false
		agent.resumeDelay = 0
	end

	agent.emergencyBrakeMult = computeEmergencyBrakeMult(agent)
end

---------------------------------------------------------------------------
-- OVERTAKE
---------------------------------------------------------------------------

local function updateOvertake(agent: Agent, dt: number)
	if agent.overtakeCooldownTimer > 0 then
		agent.overtakeCooldownTimer -= dt
	end

	if agent.junctionState ~= "none" and agent.overtaking then
		agent.overtaking = false
		agent.laneOffsetTarget = 0
		agent.laneOffsetSpeed = 6.0
	end

	if not agent.overtaking then
		if math.abs(agent.laneOffset) > 0.01 then
			agent.laneOffsetTarget = 0
		end
	else
		local leader = getAgent(agent.leaderId)
		local passed = true
		if leader then
			local delta = leader.smoothPos - agent.smoothPos
			if agent.smoothLook:Dot(safeUnit(delta)) > 0.15 then
				passed = false
			end
		end

		if not isOncomingClear(agent) then
			agent.overtaking = false
			agent.laneOffsetTarget = 0
			agent.laneOffsetSpeed = 6.0
		elseif passed then
			agent.overtaking = false
			agent.laneOffsetTarget = 0
			agent.laneOffsetSpeed = 2.5
		else
			agent.followTargetSpeed = agent.baseSpeed * 1.1
		end
	end

	local diff = agent.laneOffsetTarget - agent.laneOffset
	if math.abs(diff) > 0.001 then
		local step = agent.laneOffsetSpeed * dt
		if math.abs(diff) < step then
			agent.laneOffset = agent.laneOffsetTarget
		else
			agent.laneOffset += (if diff > 0 then step else -step)
		end
	end
end

local function applyLateralOffset(pos: Vector3, look: Vector3, offset: number, seg: RoadSegment?): Vector3
	if math.abs(offset) < 0.001 then
		return pos
	end
	local rightVec = Vector3.new(look.Z, 0, -look.X)
	local maxShift = if seg then seg.halfWid * (CONFIG.LaneOffset + CONFIG.OncomingOffset) else 12
	return pos + rightVec * (offset * maxShift)
end

---------------------------------------------------------------------------
-- SEGMENT ADVANCE
---------------------------------------------------------------------------

local function advanceSegment(agent: Agent)
	if agent.chosenNext then
		appendWps(agent, wpFromCurve(agent.chosenNext.curvePoints))
		local nextDir = dirFromEntry(agent.chosenNext.toEnd)
		agent.segIdx = agent.chosenNext.toSeg
		agent.direction = nextDir
		appendWps(agent, wpFromSegment(agent.segIdx, agent.direction))
	else
		agent.direction = if agent.direction == "forward" then "backward" else "forward"
		appendWps(agent, wpFromSegment(agent.segIdx, agent.direction))
	end
	agent.hasChosen = false
	agent.chosenNext = nil
end

---------------------------------------------------------------------------
-- ACCELERATION
---------------------------------------------------------------------------

local function applyAcceleration(agent: Agent, dt: number)
	local cur = agent.currentSpeed
	local target = agent.targetSpeed

	if target > cur then
		local accel = CONFIG.MaxAcceleration
		local speedRatio = cur / math.max(target, 0.1)
		accel = accel * math.max(1 - speedRatio * 0.5, 0.3)
		agent.currentSpeed = math.min(cur + accel * dt, target)
	elseif target < cur then
		local deficit = cur - target
		local decel: number
		if deficit < 5 then
			decel = CONFIG.ComfortBraking * 0.4
		elseif deficit < 15 then
			decel = CONFIG.ComfortBraking
		elseif deficit < 35 then
			local blend = (deficit - 15) / 20
			decel = CONFIG.ComfortBraking + (CONFIG.EmergencyBraking - CONFIG.ComfortBraking) * blend
		else
			decel = CONFIG.EmergencyBraking
		end
		decel = math.min(decel, CONFIG.MaxBraking)
		agent.currentSpeed = math.max(cur - decel * dt, target, 0)
	end

	if agent.currentSpeed < 0.01 then
		agent.currentSpeed = 0
	end
end

---------------------------------------------------------------------------
-- SPAWN
---------------------------------------------------------------------------

local function spawnAgent(index: number): Agent
	local marker = Instance.new("Part")
	marker.Name = "TrafficMarker_" .. index
	marker.Size = CONFIG.MarkerSize
	marker.Transparency = 0
	marker.Anchored = true
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
	marker.CastShadow = false
	marker.Parent = Container

	local startSeg = math.random(1, #Segments)
	local seg = Segments[startSeg]
	local fwd = getExitOptions(startSeg, "forward")
	local bwd = getExitOptions(startSeg, "backward")
	local direction: string
	if #fwd > 0 and #bwd > 0 then
		direction = if math.random() > 0.5 then "forward" else "backward"
	elseif #fwd > 0 then
		direction = "forward"
	elseif #bwd > 0 then
		direction = "backward"
	else
		direction = "forward"
	end

	local startT = math.random() * 0.5 + 0.1
	local startPos = lanePos(seg, direction, startT)

	for _ = 1, 10 do
		local tooClose = false
		for _, other in ipairs(Agents) do
			if (other.smoothPos - startPos).Magnitude < CONFIG.CollisionBrakeRadius * 1.5 then
				tooClose = true
				break
			end
		end
		if not tooClose then
			break
		end
		startSeg = math.random(1, #Segments)
		seg = Segments[startSeg]
		fwd = getExitOptions(startSeg, "forward")
		bwd = getExitOptions(startSeg, "backward")
		if #fwd > 0 and #bwd > 0 then
			direction = if math.random() > 0.5 then "forward" else "backward"
		elseif #fwd > 0 then
			direction = "forward"
		elseif #bwd > 0 then
			direction = "backward"
		else
			direction = "forward"
		end
		startT = math.random() * 0.5 + 0.1
		startPos = lanePos(seg, direction, startT)
	end

	local look = travelDir(seg, direction)
	local flat = safeUnit(Vector3.new(look.X, 0, look.Z), look)
	local baseSpeed = CONFIG.SpeedMin + math.random() * (CONFIG.SpeedMax - CONFIG.SpeedMin)

	marker.CFrame = CFrame.lookAt(startPos, startPos + flat)

	local agent: Agent = {
		id = index,
		segIdx = startSeg,
		direction = direction,
		currentSpeed = 0,
		targetSpeed = baseSpeed,
		baseSpeed = baseSpeed,
		marker = marker,
		waypoints = {},
		wpIndex = 1,
		wpT = 0,
		smoothPos = startPos,
		smoothLook = flat,
		chosenNext = nil,
		hasChosen = false,
		overtaking = false,
		overtakeCooldownTimer = 0,
		laneOffset = 0,
		laneOffsetTarget = 0,
		laneOffsetSpeed = 3.0,
		leaderId = 0,
		leaderDist = math.huge,
		closingRate = 0,
		followTargetSpeed = baseSpeed,
		reactionTimer = 0,
		pendingLeaderId = 0,
		pendingLeaderDist = math.huge,
		stoppedTimer = 0,
		resumeDelay = 0,
		resuming = false,
		emergencyBrakeMult = 1,
		junctionSpeedCap = math.huge,
		junctionState = "none",
		junctionId = 0,
		junctionWaitTime = 0,
		junctionExitCooldown = 0,
		inQueue = false,
	}

	local steps = math.max(math.floor((1 - startT) * CONFIG.LaneSamples), 2)
	for i = 0, steps do
		local t = startT + (1 - startT) * (i / steps)
		table.insert(agent.waypoints, {
			position = lanePos(seg, direction, t),
			direction = flat,
			isOnRoad = true,
			segIdx = startSeg,
			segDir = direction,
			segT = t,
		})
	end

	preDecide(agent)
	AgentById[index] = agent
	return agent
end

local function spawnAll(count: number)
	if #Segments == 0 then
		warn("[Traffic] No segments.")
		return
	end
	for i = 1, count do
		table.insert(Agents, spawnAgent(i))
	end
	print(string.format("[Traffic] Spawned %d agents.", count))
end

---------------------------------------------------------------------------
-- UPDATE
---------------------------------------------------------------------------

local function update(dt: number)
	dt = math.min(dt, 0.1)

	local posAlpha = 1 - math.exp(-CONFIG.PositionSmooth * dt)
	local oriAlpha = 1 - math.exp(-CONFIG.OrientSmooth * dt)

	-- Phase 1: behavior
	for _, agent in ipairs(Agents) do
		updateJunction(agent, dt)
		updateFollowing(agent, dt)
		updateOvertake(agent, dt)
	end

	-- Phase 2: compute target speed, apply acceleration, move
	for _, agent in ipairs(Agents) do
		local followTarget = agent.followTargetSpeed
		local junctionCap = agent.junctionSpeedCap
		local emergencyMult = agent.emergencyBrakeMult

		local emergencyCap = agent.baseSpeed * emergencyMult

		agent.targetSpeed = math.max(math.min(agent.baseSpeed, followTarget, junctionCap, emergencyCap), 0)

		-- Instant stop for junction hard brake or zero emergency mult
		if junctionCap <= 0 or emergencyMult <= 0 then
			agent.currentSpeed = 0
			agent.targetSpeed = 0
		elseif emergencyMult < 0.15 then
			-- Very low emergency mult: force speed down hard
			agent.currentSpeed = math.min(agent.currentSpeed, agent.baseSpeed * emergencyMult * 2)
			applyAcceleration(agent, dt)
		else
			applyAcceleration(agent, dt)
		end

		-- Move along spline
		local wps = agent.waypoints
		local n = #wps

		if n - agent.wpIndex < 10 then
			preDecide(agent)
			advanceSegment(agent)
			n = #agent.waypoints
		end
		if n < 2 then
			continue
		end

		local moveDist = agent.currentSpeed * dt

		while moveDist > 0 and agent.wpIndex < n do
			local wpA = wps[agent.wpIndex]
			local wpB = wps[math.min(agent.wpIndex + 1, n)]
			if not wpA or not wpB then
				break
			end
			local segD = (wpB.position - wpA.position).Magnitude
			if segD < 0.001 then
				agent.wpIndex += 1
				continue
			end
			local remain = (1 - agent.wpT) * segD
			if moveDist >= remain then
				moveDist -= remain
				agent.wpIndex += 1
				agent.wpT = 0
			else
				agent.wpT += moveDist / segD
				moveDist = 0
			end
		end

		-- Trim consumed waypoints
		if agent.wpIndex > 30 then
			local trim = agent.wpIndex - 5
			for _ = 1, trim do
				table.remove(agent.waypoints, 1)
			end
			agent.wpIndex -= trim
		end

		-- Evaluate spline
		local splinePos, splineLook = evalSpline(agent.waypoints, agent.wpIndex, math.clamp(agent.wpT, 0, 1))

		-- Lateral offset for overtaking
		local currentSeg = Segments[agent.segIdx]
		local finalPos = applyLateralOffset(splinePos, splineLook, agent.laneOffset, currentSeg)

		-- Smooth position
		local jumpDist = (agent.smoothPos - finalPos).Magnitude
		if jumpDist > 50 then
			agent.smoothPos = finalPos
			agent.smoothLook = splineLook
		else
			agent.smoothPos = agent.smoothPos:Lerp(finalPos, posAlpha)
			agent.smoothLook = safeUnit(agent.smoothLook:Lerp(splineLook, oriAlpha), splineLook)
		end

		agent.marker.CFrame = CFrame.lookAt(agent.smoothPos, agent.smoothPos + agent.smoothLook)
	end
end

---------------------------------------------------------------------------
-- API
---------------------------------------------------------------------------

local TrafficService = {}

function TrafficService.GetSegents()
	return Segments
end
function TrafficService.GetAgents()
	return Agents
end
function TrafficService.GetJunctions()
	return Junctions
end

function TrafficService.Handler()
	local folder = Instance.new("Folder")
	folder.Name = "TrafficMarkers"
	folder.Parent = Workspace
	Container = folder

	local roadsFolder = Workspace:FindFirstChild("Roads")
	if not roadsFolder then
		warn("[Traffic] No 'Roads' folder in Workspace!")
		return
	end

	local parts: { BasePart } = {}
	for _, d in ipairs(roadsFolder:GetDescendants()) do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end

	if #parts == 0 then
		warn("[Traffic] No BaseParts in Roads!")
		return
	end

	print(string.format("[Traffic] Found %d road parts.", #parts))
	Segments = extractSegments(parts)
	buildGraph(Segments)

	if #Segments > 0 then
		task.delay(0.5, function()
			spawnAll(CONFIG.AgentCount)
		end)
		RunService.Heartbeat:Connect(update)
	end
end

---------------------------------------------------------------------------
-- DEBUG
---------------------------------------------------------------------------

function TrafficService.DebugDraw()
	local folder = Instance.new("Folder")
	folder.Name = "TrafficDebug"
	folder.Parent = Workspace

	for _, seg in ipairs(Segments) do
		for _, dir in ipairs({ "forward", "backward" }) do
			local col = if dir == "forward" then Color3.new(0, 0.8, 0.3) else Color3.new(0.8, 0.3, 0)
			for s = 0, 4 do
				local d = Instance.new("Part")
				d.Size = Vector3.new(0.5, 0.5, 0.5)
				d.Shape = Enum.PartType.Ball
				d.Color = col
				d.Material = Enum.Material.Neon
				d.Anchored = true
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				d.CFrame = CFrame.new(lanePos(seg, dir, s / 4))
				d.Parent = folder
			end
		end
	end

	for _, j in pairs(Junctions) do
		local zone = Instance.new("Part")
		zone.Size = Vector3.new(CONFIG.JunctionStopRadius * 2, 0.3, CONFIG.JunctionStopRadius * 2)
		zone.Shape = Enum.PartType.Cylinder
		zone.Color = Color3.new(1, 0, 0)
		zone.Material = Enum.Material.Neon
		zone.Transparency = 0.85
		zone.Anchored = true
		zone.CanCollide = false
		zone.CanQuery = false
		zone.CanTouch = false
		zone.CFrame = CFrame.new(j.center) * CFrame.Angles(0, 0, math.rad(90))
		zone.Parent = folder

		local ring = Instance.new("Part")
		ring.Size = Vector3.new(CONFIG.JunctionDetectRadius * 2, 0.2, CONFIG.JunctionDetectRadius * 2)
		ring.Shape = Enum.PartType.Cylinder
		ring.Color = Color3.new(1, 1, 0)
		ring.Material = Enum.Material.Neon
		ring.Transparency = 0.92
		ring.Anchored = true
		ring.CanCollide = false
		ring.CanQuery = false
		ring.CanTouch = false
		ring.CFrame = CFrame.new(j.center) * CFrame.Angles(0, 0, math.rad(90))
		ring.Parent = folder
	end

	for _, entries in pairs(Adjacency) do
		for _, adj in ipairs(entries) do
			local col = if adj.isLeft then Color3.new(1, 1, 0) else Color3.new(0, 1, 1)
			for _, pos in ipairs(adj.curvePoints) do
				local d = Instance.new("Part")
				d.Size = Vector3.new(0.35, 0.35, 0.35)
				d.Shape = Enum.PartType.Ball
				d.Color = col
				d.Material = Enum.Material.Neon
				d.Transparency = 0.3
				d.Anchored = true
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				d.CFrame = CFrame.new(pos)
				d.Parent = folder
			end
		end
	end

	print("[Traffic] Debug drawn.")
end

function TrafficService.DebugPrintJunctions()
	for id, j in pairs(Junctions) do
		print(
			string.format(
				"[Junction %d] center=(%.1f,%.1f,%.1f) approaches=%d",
				id,
				j.center.X,
				j.center.Y,
				j.center.Z,
				#j.approaches
			)
		)
		for _, key in ipairs(j.approaches) do
			local entries = Adjacency[key]
			if entries then
				for _, adj in ipairs(entries) do
					if adj.junctionId == id then
						print(
							string.format(
								"  %s → seg%d %s (%.0f° %s%s)",
								key,
								adj.toSeg,
								adj.toEnd,
								adj.turnAngle,
								adj.turnClass,
								if adj.isLeft then " YIELD-LEFT" else ""
							)
						)
					end
				end
			end
		end
	end
end

return TrafficService
