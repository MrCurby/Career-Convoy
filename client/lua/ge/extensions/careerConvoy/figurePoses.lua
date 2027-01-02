-- Career-Convoy :: figurePoses: how a person moves (figures.lua): walking, standing around, looking, faces
--
-- A person is made of parts that turn in joints (PARTS, tools/figures/). This file works out where each
-- part is, a little further every frame: nothing jumps, every change runs through a spring (follow).
--   walking    each foot stays where it is on the ground for half a step and swings ahead in the other
--              half, heel first and off the toes; the hips and the knees follow from where the feet are
--              (legTo). Slower means shorter steps. Turning on the spot they step, too
--   standing   they breathe, shift their weight, look around or at something, blink, smile now and then;
--              angry ones shake the head and tap a foot; some can wave
--   on a seat  only the head moves
--
-- Where something is from a person: a vec3 of m to the left (x), ahead (y) and up (z). A frame is a place
-- with its directions: {origin, left, ahead, up}.
--   newMotion(measures)     the state of one person; measures: see people.json (figures.lua)
--   step(motion, seconds, doing)  goes on by `seconds`. doing: {speed (m/s), turning (rad/s), look (the way
--                           from the head to what they look at; nil: nothing), mood (a face of FACES; nil:
--                           calm), waves, isSeated}
--   standing(motion)        part -> frame, from the ground between the feet
--   seated(motion, seat)    the same for somebody on a seat, from the middle of the seat's points
--   faceOf(motion)          the face to show
--   topSpeed(measures)      how fast somebody walks (m/s)
--   upright()               the frame of something that is not moved or turned
--   inside(frame, inner)    the frame `inner`, given from the frame `frame`, from where `frame` is given
--   follow(spring, target, rate, seconds)  moves spring.value to the target without a jolt and never past
--                           it; rate: how fast (1/s)

local figurePoses = {}

figurePoses.FACES = { "calm", "blink", "happy", "angry" }
figurePoses.PARTS = {
	"trunk",
	"head",
	"left_arm",
	"right_arm",
	"left_thigh",
	"right_thigh",
	"left_shin",
	"right_shin",
	"left_foot",
	"right_foot",
}

local STEPS_PER_SECOND = 1.3 -- how often both feet move at full speed: who takes long steps is faster
local TURN_STEPS = 1.5 -- the same, turning on the spot
local TURN_LIFT = 0.15 -- how much turning at 1 rad/s makes them step (1: as when walking)
local HEEL_FIRST, TOES_LAST = -0.26, 0.56 -- rad the toes point down as a foot comes down and lifts off
local FOOT_LIFT = 0.16 -- m a foot is lifted for every m of its reach
local STRAIGHT = 0.993 -- share of the leg's length a stretched leg has: the knee never snaps
local HIPS_SOFTNESS, SOLE_SOFTNESS = 0.02, 0.05 -- m: no edge in the way of the hips and of a lifted foot
local ARM_SWING, ARM_SWING_CARRYING = 0.42, 0.08 -- rad
local WAVE_UP, WAVE_SWING, WAVES_PER_SECOND = 2.45, 0.22, 1.5 -- rad, rad
local WEIGHT_SHIFT = 0.018 -- m the hips move to the side
local BREATHS_PER_SECOND = 0.27
local HEAD_TURN, HEAD_NOD = 1.1, 0.35 -- rad the head turns at most
local GLANCE_TURN, GLANCE_NOD = 0.75, 0.1 -- rad: looking around
local LOOK_CHANCE = 0.65 -- how often they look at what is going on instead of around
local SMILE_CHANCE = 0.12 -- how often they smile while they look around
local BLINK_FOR = 0.12 -- s
local SHAKE_FOR, SHAKE_TURN = 1.3, 0.16 -- s and rad: shaking the head
local TAP_LIFT, TAPS_PER_SECOND = 0.24, 2 -- rad the foot is lifted, tapping

--== Calculating =================================================================

function figurePoses.follow(spring, target, rate, seconds)
	local away, decay = spring.value - target, math.exp(-rate * seconds)
	local push = (spring.speed + rate * away) * seconds
	spring.speed = (spring.speed - rate * push) * decay
	spring.value = target + (away + push) * decay
	return spring.value
end

local follow = figurePoses.follow

local function newSpring(value)
	return { value = value or 0, speed = 0 }
end

local function between(lowest, highest)
	return lowest + (highest - lowest) * math.random()
end

-- 0..1 as `share` goes from 0 to 1, with a soft start and end.
local function soft(share)
	share = clamp(share, 0, 1)
	return share * share * (3 - 2 * share)
end

local function mix(from, to, share)
	return from + (to - from) * share
end

-- The larger one of both, without an edge where it changes (up to softness / 2 more).
local function softHighest(one, other, softness)
	return (one + other + math.sqrt((one - other) ^ 2 + softness ^ 2)) / 2
end

-- A frame at `origin`, turned (rad): tilt: what is below it swings ahead, lean: swings to the left, yaw: it
-- turns to the left.
local function turned(origin, tilt, yaw, lean)
	local function turn(left, ahead, up)
		left, up = left * math.cos(lean) - up * math.sin(lean), left * math.sin(lean) + up * math.cos(lean)
		ahead, up = ahead * math.cos(tilt) - up * math.sin(tilt), ahead * math.sin(tilt) + up * math.cos(tilt)
		return vec3(
			left * math.cos(yaw) + ahead * math.sin(yaw),
			ahead * math.cos(yaw) - left * math.sin(yaw),
			up
		)
	end
	return { origin = origin, left = turn(1, 0, 0), ahead = turn(0, 1, 0), up = turn(0, 0, 1) }
end

function figurePoses.upright()
	return { origin = vec3(0, 0, 0), left = vec3(1, 0, 0), ahead = vec3(0, 1, 0), up = vec3(0, 0, 1) }
end

-- The direction `way`, given from a frame.
local function direction(frame, way)
	return frame.left * way.x + frame.ahead * way.y + frame.up * way.z
end

function figurePoses.inside(frame, inner)
	return {
		origin = frame.origin + direction(frame, inner.origin),
		left = direction(frame, inner.left),
		ahead = direction(frame, inner.ahead),
		up = direction(frame, inner.up),
	}
end

local inside = figurePoses.inside

-- A point of people.json as a vec3.
local function pointOf(measure)
	return vec3(measure.left, measure.ahead, measure.up)
end

--== Going on ====================================================================

function figurePoses.topSpeed(measures)
	return 4 * measures.reach * STEPS_PER_SECOND
end

function figurePoses.newMotion(measures)
	return {
		measures = measures,
		clock = math.random() * 100, -- s; everyone breathes and shifts at another time
		cycle = math.random(), -- 0..1: where they are in a step (the left foot comes down at 0)
		steps = 0, -- 0..1: how long the steps are
		turnSteps = newSpring(), -- 0..1: stepping because of a turn
		headTurn = newSpring(),
		headNod = newSpring(),
		weight = newSpring(),
		wave = newSpring(),
		tap = newSpring(),
		glance = { turn = 0, nod = 0, looks = true, left = between(0.5, 3) }, -- left: s until the next one
		blinkLeft = between(1, 5), -- s until the next time; below 0: the eyes are closed
		smiles = false,
		shakeLeft = 0, -- s they still shake the head
	}
end

-- Every few seconds they look somewhere else and stand on the other leg.
local function glanceAround(motion, seconds)
	local glance = motion.glance
	glance.left = glance.left - seconds
	if glance.left <= 0 then
		glance.left = between(1.8, 6)
		glance.looks = math.random() < LOOK_CHANCE
		glance.turn, glance.nod = between(-GLANCE_TURN, GLANCE_TURN), between(-GLANCE_NOD, GLANCE_NOD)
		glance.weight = between(-1, 1)
		motion.smiles = math.random() < SMILE_CHANCE
	end
end

local function moveHead(motion, seconds, doing)
	local glance, turn, nod = motion.glance, 0, 0
	if doing.look and (glance.looks or doing.mood == "angry") then
		local flat = math.sqrt(doing.look.x ^ 2 + doing.look.y ^ 2)
		turn, nod = math.atan2(doing.look.x, doing.look.y), math.atan2(doing.look.z, flat)
		if math.abs(turn) > 2.4 then
			turn = 0 -- behind them: they don't twist the neck for it
		end
	else
		turn, nod = glance.turn, glance.nod
	end
	if motion.shakeLeft > 0 then
		motion.shakeLeft = motion.shakeLeft - seconds
		turn = turn + SHAKE_TURN * math.sin(motion.shakeLeft / SHAKE_FOR * math.pi * 6)
	end
	follow(motion.headTurn, clamp(turn, -HEAD_TURN, HEAD_TURN), motion.shakeLeft > 0 and 14 or 6, seconds)
	follow(motion.headNod, clamp(nod, -HEAD_NOD, HEAD_NOD), 6, seconds)
end

function figurePoses.step(motion, seconds, doing)
	local measures = motion.measures
	motion.clock = motion.clock + seconds
	local isAngry = doing.mood == "angry"
	if isAngry and motion.mood ~= "angry" then
		motion.shakeLeft = SHAKE_FOR
	end
	motion.mood = doing.mood
	motion.blinkLeft = motion.blinkLeft - seconds
	if motion.blinkLeft <= -BLINK_FOR then
		motion.blinkLeft = between(1.5, 6)
	end
	glanceAround(motion, seconds)
	moveHead(motion, seconds, doing)
	if doing.isSeated then
		return
	end
	local speedShare = clamp(doing.speed / figurePoses.topSpeed(measures), 0, 1)
	motion.steps = math.sqrt(speedShare)
	local turnSteps = follow(motion.turnSteps, math.min(0.5, math.abs(doing.turning) * TURN_LIFT), 9, seconds)
	local perSecond = math.max(STEPS_PER_SECOND * motion.steps, math.min(1, turnSteps * 4) * TURN_STEPS)
	motion.cycle = (motion.cycle + perSecond * seconds) % 1
	local isStanding = motion.steps < 0.05
	follow(motion.weight, isStanding and motion.glance.weight or 0, 2, seconds)
	follow(motion.wave, doing.waves and isStanding and 1 or 0, 5, seconds)
	follow(motion.tap, isAngry and isStanding and math.sin(motion.clock * 0.8) > 0 and 1 or 0, 5, seconds)
end

function figurePoses.faceOf(motion)
	if motion.blinkLeft < 0 then
		return "blink"
	elseif motion.mood then
		return motion.mood
	end
	return motion.smiles and "happy" or "calm"
end

--== The legs ====================================================================

-- Where a foot is at `cycle` (0..1, 0: it comes down) of a step: how far ahead (-1..1), how high it is
-- lifted (0..1) and how far its toes point down (rad).
local function footAt(cycle)
	if cycle < 0.5 then
		local share = cycle * 2
		local down = HEEL_FIRST * (1 - soft(share / 0.28)) + TOES_LAST * soft((share - 0.5) / 0.5)
		return 1 - 2 * share, 0, down
	end
	local share = cycle * 2 - 1
	-- as fast as the ground as it lifts off and comes down again
	local ahead = -1 - 2 * share + 12 * share ^ 2 - 8 * share ^ 3
	return ahead, math.sin(math.pi * share) ^ 2, mix(TOES_LAST, HEEL_FIRST, soft(share * 1.1))
end

-- The frame of a foot. The sole stays on the ground at the heel or the toes as it tilts.
local function footFrame(motion, name)
	local measures, side = motion.measures, name == "left" and 1 or -1
	local stand = measures.feet[name]
	local ahead, lift, down = footAt((motion.cycle + (name == "left" and 0 or 0.5)) % 1)
	local stepping = math.max(motion.steps, motion.turnSteps.value)
	local walking = soft(stepping * 1.6) -- how far they left the way they stand
	down = down * motion.steps
	if name == "right" then
		local tapping = math.max(0, math.sin(motion.clock * 2 * math.pi * TAPS_PER_SECOND)) ^ 2
		down = down - TAP_LIFT * motion.tap.value * tapping
	end
	local sine, cosine = math.sin(down), math.cos(down)
	local onto, ankle = down > 0 and measures.toes or -measures.heel, measures.ankle
	local origin = vec3(
		mix(stand.left, side * measures.thighs.left.left, walking),
		mix(stand.ahead, 0, walking) + ahead * measures.reach * motion.steps + onto * (1 - cosine) + ankle * sine,
		ankle * cosine
			+ softHighest(measures.toes * sine, -measures.heel * sine, lift * motion.steps * SOLE_SOFTNESS)
			+ lift * stepping * measures.reach * FOOT_LIFT
	)
	local outwards = mix(stand.turnedOut, stand.turnedOut * 0.25, walking)
	-- turned to the side first, then tilted
	local sideways, straight = math.sin(outwards), math.cos(outwards)
	return {
		origin = origin,
		left = vec3(straight, -sideways * cosine, sideways * sine),
		ahead = vec3(sideways, straight * cosine, -straight * sine),
		up = vec3(0, sine, cosine),
	}
end

-- A part that hangs down from `from` towards `to`.
local function hanging(from, to)
	local up = (from - to):normalized()
	local left = (vec3(1, 0, 0) - up * up.x):normalized()
	return { origin = from, left = left, ahead = up:cross(left), up = up }
end

-- The thigh and the shin from the hip to the ankle; the knee is ahead of the straight way.
local function legTo(hip, ankle, thigh)
	local way = ankle - hip
	local bent = math.sqrt(math.max(0, thigh ^ 2 - way:squaredLength() / 4))
	local knee = hip + way * 0.5 + vec3(0, -way.z, way.y):normalized() * bent
	return hanging(hip, knee), hanging(knee, ankle)
end

--== The whole body ==============================================================

-- How high the hips may be that the leg reaches this foot.
local function reachableHeight(measures, hipAhead, hipLeft, foot)
	local flat = (foot.origin.x - hipLeft) ^ 2 + (foot.origin.y - hipAhead) ^ 2
	return foot.origin.z + math.sqrt((2 * measures.thigh * STRAIGHT) ^ 2 - flat)
end

local function headFrame(motion, place)
	return turned(place, motion.headNod.value, motion.headTurn.value, 0)
end

local function armFrame(motion, name, shoulder)
	local measures, side = motion.measures, name == "left" and 1 or -1
	local swing = measures.carries[name] and ARM_SWING_CARRYING or ARM_SWING
	local tilt = -side * swing * motion.steps * math.cos(motion.cycle * 2 * math.pi)
	tilt = tilt + 0.012 * math.sin(motion.clock * 2 * math.pi * BREATHS_PER_SECOND)
	local lean = 0
	if measures.waves == name then
		local up = motion.wave.value
		lean = side * up * (WAVE_UP + WAVE_SWING * math.sin(motion.clock * 2 * math.pi * WAVES_PER_SECOND))
	end
	return turned(shoulder, tilt, 0, lean)
end

function figurePoses.standing(motion)
	local measures, cycle = motion.measures, motion.cycle * 2 * math.pi
	local breath = math.sin(motion.clock * 2 * math.pi * BREATHS_PER_SECOND)
	local feet = { left = footFrame(motion, "left"), right = footFrame(motion, "right") }
	local shift = motion.weight.value * WEIGHT_SHIFT
	local height = measures.hips - 0.006 * motion.steps
	for name, foot in pairs(feet) do
		local reachable = reachableHeight(measures, 0, shift + measures.thighs[name].left, foot)
		height = -softHighest(-height, -reachable, HIPS_SOFTNESS)
	end
	local trunk = turned(
		vec3(shift + 0.012 * motion.steps * math.sin(cycle), 0, height),
		-0.045 * motion.steps + 0.006 * breath,
		-0.07 * motion.steps * math.cos(cycle) + 0.12 * motion.headTurn.value,
		-shift * 1.2
	)
	local poses = { trunk = trunk, left_foot = feet.left, right_foot = feet.right }
	local neck = pointOf(measures.head) + vec3(0, 0, 0.002 * breath)
	poses.head = inside(trunk, headFrame(motion, neck))
	for name, foot in pairs(feet) do
		local shoulder = pointOf(measures.shoulders[name]) + vec3(0, 0, 0.003 * breath)
		poses[name .. "_arm"] = inside(trunk, armFrame(motion, name, shoulder))
		local hip = trunk.origin + direction(trunk, pointOf(measures.thighs[name]))
		poses[name .. "_thigh"], poses[name .. "_shin"] = legTo(hip, foot.origin, measures.thigh)
	end
	return poses
end

function figurePoses.seated(motion, seat)
	return {
		["sit_" .. seat] = figurePoses.upright(),
		head = headFrame(motion, pointOf(motion.measures.seatHead[seat])),
	}
end

--== Hooks =====================================================================

figurePoses.onInit = function()
	setExtensionUnloadMode(figurePoses, "manual")
end

return figurePoses
