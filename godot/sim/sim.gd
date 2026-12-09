class_name Sim
extends RefCounted
## Retro Free Kick simulation, ported line for line from www/game.js (the SIMULATION section).
## Pure logic, no nodes: worlds are Dictionaries so the code reads like the JS original and replays match it.
## Floats only (GDScript float is 64-bit); no Vector3, which is 32-bit and would drift from the JS sim.
## World metres: x = right, y = up, z = toward the goal. Goal line is z = 0, goal centre x = 0.

const DEG := PI / 180.0
const G := 9.81
const R := 0.11
const ND := 2.0
const PR := 0.06
const DRAG := 0.012
const MAGNUS := 0.36
const WALL_D := 9.15
const TARGET_R := 0.5
const MEGA_V := 1000.0 / 3.6
const KN := {"crisis": 3.0, "from": 31.0, "span": 9.0, "lat": 4.0, "up": 2.5}

static var HW := 3.66 # goal half-width and height; chaos can scale them for one shot (set_goal)
static var GH := 2.44
static var TARGETS := [[-3.66 + 0.6, 2.44 - 0.55], [3.66 - 0.6, 2.44 - 0.55]]

static func set_goal(k: float) -> void:
	HW = 3.66 * k; GH = 2.44 * k
	TARGETS[0] = [-HW + 0.6 * k, GH - 0.55 * k]; TARGETS[1] = [HW - 0.6 * k, GH - 0.55 * k]

static func goal() -> Array: return [HW, GH]

static func smooth(x: float) -> float:
	return 0.0 if x <= 0.0 else 1.0 if x >= 1.0 else x * x * (3.0 - 2.0 * x)

static func hyp3(a: float, b: float, c: float) -> float: return sqrt(a * a + b * b + c * c)

static func _hyp2(a: float, b: float) -> float: return sqrt(a * a + b * b)

static func sgn(x: float) -> float: return 1.0 if x > 0.0 else -1.0 if x < 0.0 else 0.0


## mulberry32, bit for bit the same as the JS one so a seed gives the same shot on every platform
class Rng:
	const M := 0xFFFFFFFF
	var a: int
	func _init(seed: int) -> void: a = seed & M
	static func imul(x: int, y: int) -> int: # 32-bit multiply without overflowing int64
		return ((x * (y & 0xFFFF)) + (((x * (y >> 16)) & 0xFFFF) << 16)) & M
	func next() -> float:
		a = (a + 0x6d2b79f5) & M
		var t := imul(a ^ (a >> 15), 1 | a)
		t = ((t + imul(t ^ (t >> 7), 61 | t)) & M) ^ t
		return float((t ^ (t >> 14)) & M) / 4294967296.0


# spin > 0: striking right of centre bends the ball left. Trivela flips it and swerves late.
const STYLES := [
	{"name": "POWER", "desc": "DRIVEN, FAST, DIPS LATE", "vMin": 20.0, "vMax": 34.0, "elev": 9.0, "loft": 11.0, "spin": 0.25, "top0": 0.75, "top": 0.3, "u": 0.0, "v": -0.3},
	{"name": "CURVE", "desc": "WHIP IT AROUND THE WALL", "vMin": 15.0, "vMax": 28.0, "elev": 14.0, "loft": 11.0, "spin": 1.0, "top0": 0.6, "top": 0.3, "u": 0.65, "v": -0.2},
	{"name": "TRIVELA", "desc": "OUTSIDE BOOT, LATE SWERVE", "vMin": 17.0, "vMax": 30.0, "elev": 12.0, "loft": 11.0, "spin": -1.15, "top0": 0.5, "top": 0.3, "u": 0.55, "v": -0.1, "late": true},
	{"name": "KNUCKLE", "desc": "NO SPIN: WOBBLES, DIPS LATE", "vMin": 22.0, "vMax": 33.0, "elev": 10.0, "loft": 11.0, "spin": 0.0, "top0": 0.0, "top": 0.0, "u": 0.0, "v": 0.0, "knuckle": true},
]

# [distance m, angle deg (+ = ball right of goal), wall men, wind m/s, top-corner targets]
const LEVELS := [
	[18.0, 0.0, 3, 0.0, 0], [20.0, -14.0, 3, 0.0, 0], [21.0, 16.0, 4, 1.0, 1], [23.0, 0.0, 4, 1.5, 0],
	[24.0, -20.0, 4, 2.0, 1], [25.0, 12.0, 5, 2.0, 1], [26.0, 0.0, 5, 3.0, 1], [27.0, 22.0, 4, 3.0, 1],
	[28.0, -10.0, 5, 3.5, 1], [30.0, 8.0, 5, 4.0, 1], [31.0, -18.0, 5, 4.5, 1], [32.0, 0.0, 5, 5.0, 1],
]

static func make_level(n: int) -> Dictionary:
	var d: float; var a: float; var wn: int; var ws: float; var tg: int
	if n < LEVELS.size():
		d = LEVELS[n][0]; a = LEVELS[n][1]; wn = LEVELS[n][2]; ws = LEVELS[n][3]; tg = LEVELS[n][4]
	else:
		var r := Rng.new(n * 7919)
		d = 26.0 + r.next() * 6.0; a = (r.next() - 0.5) * 44.0; wn = 5; ws = 3.0 + r.next() * 3.0; tg = 1
	var wa := n * 2.39996 + 1.0 # golden-angle steps: wind direction varies per level but repeats on retry
	return {
		"n": n, "dist": d, "ang": a, "wallN": wn, "windSpeed": ws, "targets": tg != 0, "wind": {"x": cos(wa) * ws, "z": sin(wa) * ws},
		"react": maxf(0.34, 0.48 - n * 0.012), "kspeed": minf(4.2, 3.2 + n * 0.08), "read": minf(0.65, 0.3 + n * 0.03),
		"reach": minf(2.6, 2.1 + n * 0.04), "habit": 0.0,
	}

## spot: optional overrides, e.g. {dist, ang} chosen by the player, {habit} learned by the keeper
static func new_world(n: int, seed: int, spot: Dictionary = {}) -> Dictionary:
	set_goal(1.0) # a goal grown or shrunk by the last shot's chaos goes back to normal
	var L := make_level(n)
	L.merge(spot, true)
	if L.habit == null: L.habit = 0.0
	var rng := Rng.new(seed)
	var a: float = L.ang * DEG
	var ball := {"x": L.dist * sin(a), "y": R, "z": -L.dist * cos(a), "vx": 0.0, "vy": 0.0, "vz": 0.0, "sx": 0.0, "sy": 0.0, "sz": 0.0, "rot": 0.0, "held": false}
	var yaw0 := atan2(-ball.x, -ball.z)
	var side := sgn(L.ang) if absf(L.ang) > 5.0 else 0.0
	# outer man lines up just outside the near post, the rest step in toward the middle
	var wall_yaw := atan2(side * (HW + 0.3) - ball.x, -ball.z) if side != 0.0 else yaw0
	var fx := sin(wall_yaw); var fz := cos(wall_yaw)
	var wall := []
	var wn: int = L.wallN
	for i in wn:
		var off: float = -side * i * 0.62 if side != 0.0 else (i - (wn - 1) / 2.0) * 0.62
		wall.append({"x": ball.x + fx * WALL_D + fz * off, "z": ball.z + fz * WALL_D - fx * off, "y": 0.0,
			"jt": 0.12 + i * 0.03 + rng.next() * 0.08, "jh": 0.32 + minf(0.18, n * 0.015)})
	# keeper: on the line splitting the angle between the posts, cheating toward the side the wall leaves open,
	# and leaning toward the side this player keeps scoring on (habit -1 left .. 1 right)
	var bis := (atan2(-HW - ball.x, -ball.z) + atan2(HW - ball.x, -ball.z)) / 2.0
	var kx := clampf(ball.x + tan(bis) * (-0.4 - ball.z) - side * 0.7 + L.habit * 0.35, -HW + 0.5, HW - 0.5)
	return {
		"L": L, "rng": rng, "ball": ball, "yaw0": yaw0, "wall": wall, "wallYaw": wall_yaw, "start": {"x": ball.x, "z": ball.z},
		"keeper": {"x": kx, "z": -0.4, "ax": kx, "ay": 0.1, "bx": kx, "by": 1.95, "px": kx, "tx": 0.0, "ty": 0.0, "tArr": 9.0, "cool": 0.0, "state": "idle", "scale": 1.0},
		"phase": "aim", "ft": 0.0, "ev": {}, "result": null, "st": null, "wob": null, "chaos": null, "seen": null, "tOff": 0.0,
	}

# shot: {style: 0-3, aim: -1..1, power: 0..1, u: -1..1 (strike point, right +), v: -1..1 (up +),
#        mega: top power 1000 km/h, insane: 4x sidespin, chaos: one random event per shot,
#        pw / cv / tp / kn: perk bonuses to top speed / sidespin / topspin dip / knuckle wobble}
static func speed(shot: Dictionary) -> float:
	var st: Dictionary = STYLES[shot.style]
	var top: float = MEGA_V if shot.get("mega", false) else st.vMax * (1.0 + shot.get("pw", 0.0))
	return st.vMin + (top - st.vMin) * shot.power

static func launch(w: Dictionary, shot: Dictionary, b: Dictionary) -> Dictionary:
	var st: Dictionary = STYLES[shot.style]
	var sp := speed(shot)
	var insane: bool = shot.get("insane", false)
	var cm: float = (4.0 if insane else 1.0) * (1.0 + shot.get("cv", 0.0))
	var yaw: float = w.yaw0 + shot.aim * (0.8 if insane else 0.35) + st.spin * shot.u * 0.05 * cm # off-centre contact starts it on the outside of the bend
	# harder strikes launch flatter: no change up to 34 m/s, keeps 1000 km/h shots inside the stadium
	var el: float = clampf(st.elev - shot.v * st.loft, 1.0, 30.0) * DEG * minf(1.0, 34.0 / sp)
	var side: float = -shot.u * st.spin * cm
	var top: float = (st.top0 + shot.v * st.top) * (1.0 + shot.get("tp", 0.0))
	b.vx = sin(yaw) * cos(el) * sp; b.vy = sin(el) * sp; b.vz = cos(yaw) * cos(el) * sp
	b.sx = top * cos(yaw); b.sy = side; b.sz = -top * sin(yaw)
	return st

# random events for CHAOS. push = force [x, y, z, dur, osc], hit = one knock, speed = launch multiplier,
# react = seconds the keeper loses, and anything without an effect is pure show.
const CHAOS := [
	{"name": "GUST", "msg": "GUST!", "sub": "WIND HITS THE BALL", "push": [4, 0, 0, 1]},
	{"name": "TAILWIND", "msg": "TAILWIND!", "sub": "FREE RIDE", "push": [0, 0, 6, 1.5]},
	{"name": "HEADWIND", "msg": "HEADWIND!", "sub": "IT PUSHES BACK", "push": [0, 0, -6, 1.5]},
	{"name": "BEE", "msg": "BEE!", "sub": "A BEE TAKES A SHINE TO IT", "push": [3, 0, 0, 1.2, 12]},
	{"name": "SUPER BOUNCY", "msg": "BOUNCY!", "sub": "THE BALL IS SUPER BOUNCY", "push": [0, 6, 0, 0.5]},
	{"name": "ANVIL", "msg": "ANVIL!", "sub": "SOMEONE DROPPED AN ANVIL ON IT", "push": [0, -8, 0, 0.6]},
	{"name": "MOON MODE", "msg": "MOON MODE!", "sub": "GRAVITY TAKES A HOLIDAY", "push": [0, 4, 0, 2]},
	{"name": "BIRD", "msg": "BIRD!", "sub": "A BIRD CLIPS THE BALL", "hit": [0, 1.5, -1.5]},
	{"name": "DOG", "msg": "DOG!", "sub": "A DOG RUNS ON AND HEADS IT", "hit": [3, 1, 0]},
	{"name": "PIGEON", "msg": "PIGEON!", "sub": "IT LANDS ON THE BALL AND STARES", "hit": [0, -1, 0]},
	{"name": "BEACH BALL", "msg": "BEACH BALL!", "sub": "A FAN TOSSES ONE ON", "hit": [1, 2, 0]},
	{"name": "DIVOT", "msg": "DIVOT!", "sub": "THE BALL HOPS OVER IT", "hit": [0, 3, 0]},
	{"name": "MASCOT TRIP", "msg": "MASCOT TRIP!", "sub": "THE MASCOT FALLS OVER", "hit": [2.5, 0, -2]},
	{"name": "STREAKER", "msg": "STREAKER!", "sub": "HE RUNS STRAIGHT THROUGH IT", "hit": [2, 0, -1.5]},
	{"name": "SLIPPERY", "msg": "SLIPPERY!", "sub": "THE GRASS IS LIKE ICE", "speed": 0.85},
	{"name": "DEFLATED", "msg": "DEFLATED!", "sub": "THE BALL IS A BIT SOFT", "speed": 0.7},
	{"name": "SUN GLARE", "msg": "SUN GLARE!", "sub": "THE KEEPER IS DAZZLED", "react": 0.35},
	{"name": "WHISTLE", "msg": "WHISTLE!", "sub": "THE REF BLEW IT EARLY", "react": 0.25},
	{"name": "CONFETTI", "msg": "CONFETTI!", "sub": "PURELY COSMETIC"},
	{"name": "DRIP", "msg": "DRIP!", "sub": "A DRIP FROM THE ROOF - NO EFFECT"},
	{"name": "SHIN PAD", "msg": "SHIN PAD!", "sub": "ONE FLEW OFF THE BENCH - NO EFFECT"},
	{"name": "THE WAVE", "msg": "THE WAVE!", "sub": "THE CROWD DOES THE WAVE - NO EFFECT"},
	{"name": "CORNER FLAG", "msg": "FLAG!", "sub": "THE CORNER FLAG FALLS OVER - NO EFFECT"},
	{"name": "SHOELACES", "msg": "SHOELACES!", "sub": "EVERYONE TRIPS - EXCEPT YOU", "wall": "trip", "keeper": "trip"},
	{"name": "CAT", "msg": "CAT!", "sub": "IT SCARES THE KEEPER THE WRONG WAY", "keeper": "scared"},
	{"name": "NAP", "msg": "NAP TIME!", "sub": "THE KEEPER DOZED OFF", "keeper": "nap"},
	{"name": "TYING LACES", "msg": "LACES!", "sub": "THE KEEPER IS TYING HIS LACES", "react": 0.4},
	{"name": "GIANT KEEPER", "msg": "GIANT KEEPER!", "sub": "HE ATE ALL HIS GREENS", "size": 1.5},
	{"name": "TINY KEEPER", "msg": "TINY KEEPER!", "sub": "HE SHRANK IN THE WASH", "size": 0.6},
	{"name": "SELFIE", "msg": "SELFIE!", "sub": "THE WALL STOPS TO POSE", "wall": "selfie"},
	{"name": "DANCE", "msg": "DANCE BREAK!", "sub": "THE WALL BUSTS A MOVE", "wall": "dance"},
	{"name": "ON STRIKE", "msg": "ON STRIKE!", "sub": "THE WALL WALKS OFF", "wall": "strike"},
	{"name": "BIG GOAL", "msg": "BIG GOAL!", "sub": "THE GOAL GREW", "goal": 1.5},
	{"name": "TINY GOAL", "msg": "TINY GOAL!", "sub": "THE GOAL SHRANK", "goal": 0.6},
	{"name": "JUGGLE", "msg": "KEEPY-UPPY!", "sub": "HE SHOWS OFF BEFORE HE SHOOTS", "act": "juggle"},
	{"name": "DRIBBLE", "msg": "DRIBBLE!", "sub": "HE TAKES ON EVERYONE", "act": "dribble"},
	{"name": "CHEEKY CHIP", "msg": "CHEEKY CHIP!", "sub": "A SOFT ONE DOWN THE MIDDLE", "act": "chip", "keeper": "scared"},
]

static func chaos_named(name: String) -> Variant:
	for e in CHAOS:
		if e.name == name: return e
	return null

static func _p(arr: Array, i: int) -> float: return float(arr[i]) if i < arr.size() else 0.0

## at the strike: sets up the event's push/knock, or changes the wall and keeper
static func apply_chaos(w: Dictionary, ev: Dictionary) -> void:
	var rng: Rng = w.rng
	var side := -1.0 if rng.next() < 0.5 else 1.0
	var m := 0.7 + rng.next() * 0.6
	var k: Dictionary = w.keeper
	var c := {"name": ev.name, "msg": ev.msg, "sub": ev.sub, "t0": 0.3 + rng.next() * 0.8, "done": false, "side": side, "wall": ev.get("wall"), "keeper": ev.get("keeper"), "kind": null}
	if ev.has("push"):
		var p: Array = ev.push
		c.merge({"kind": "push", "ax": _p(p, 0) * side * m, "ay": _p(p, 1), "az": _p(p, 2), "dur": _p(p, 3), "osc": _p(p, 4)}, true)
	if ev.has("hit"):
		var h: Array = ev.hit
		c.merge({"kind": "hit", "vx": _p(h, 0) * side * m, "vy": _p(h, 1), "vz": _p(h, 2)}, true)
	var b: Dictionary = w.ball
	if ev.has("speed"): b.vx *= ev.speed; b.vy *= ev.speed; b.vz *= ev.speed
	if ev.has("react"): w.L.react += ev.react # keeper flinches, is dazzled, or is tying his laces
	var wl = ev.get("wall")
	if wl == "trip" or wl == "selfie":
		for d in w.wall: d.jh = 0.0 # nobody jumps
	if wl == "dance": # they shuffle apart: gaps open in the wall
		var fx := sin(w.wallYaw); var fz := cos(w.wallYaw); var n: int = w.wall.size()
		for i in n:
			var o := (i - (n - 1) / 2.0) * 0.6
			w.wall[i].x += fz * o; w.wall[i].z -= fx * o
	if ev.get("keeper") == "trip": k.state = "down"
	if ev.get("keeper") == "nap": w.L.react = 99.0
	if ev.has("size"): k.scale = ev.size; w.L.reach *= ev.size
	if ev.has("goal"): set_goal(ev.goal)
	var act = ev.get("act")
	if act == "juggle":
		c.jug = {"dur": 1.6, "n": 0, "x": b.x, "z": b.z, "v": [b.vx, b.vy, b.vz], "done": false}
		b.vx = 0.0; b.vy = 0.0; b.vz = 0.0
	if act == "dribble": # ball at his feet: round the wall on one side, past the keeper, into the net
		var fx := sin(w.wallYaw); var fz := cos(w.wallYaw); var n: int = w.wall.size()
		var cx := 0.0; var cz := 0.0
		for d in w.wall: cx += d.x; cz += d.z
		cx /= n; cz /= n
		var out := (n * 0.62) / 2.0 + 1.3
		var gx := clampf(k.x + side * 1.8, -HW + 0.6, HW - 0.6)
		c.drib = {"pts": [[b.x, b.z], [cx + fz * side * out, cz - fx * side * out], [gx, -2.5], [gx, ND - 0.4]], "seg": 0, "s": 0.0, "kx": b.x, "kz": b.z, "done": false, "tap": 0.0}
		b.vx = 0.0; b.vy = 0.0; b.vz = 0.0; b.sx = 0.0; b.sy = 0.0; b.sz = 0.0
		w.wob = null; w.L.react = 99.0 # keeper is frozen by the skills
	if act == "chip": # a soft lob at the middle of the goal: find the loft that drops it in at 1.2 m
		var yaw := atan2(-b.x, -b.z); var hs := 14.0
		var best_e := INF; var best_vy := 8.0
		var vy := 4.0
		while vy <= 16.0:
			var q := {"x": b.x, "y": b.y, "z": b.z, "vx": sin(yaw) * hs, "vy": vy, "vz": cos(yaw) * hs, "sx": 0.0, "sy": 0.0, "sz": 0.0}
			var i := 0
			while i < 2400 and q.z < 0.0:
				move(q, w.L.wind, 1.0 / 240.0, i / 240.0, null, null, null); i += 1
			var e := absf(q.y - 1.2)
			if q.z >= 0.0 and e < best_e: best_e = e; best_vy = vy
			vy += 0.25
		b.merge({"vx": sin(yaw) * hs, "vy": best_vy, "vz": cos(yaw) * hs, "sx": 0.0, "sy": 0.0, "sz": 0.0}, true)
		w.wob = null
		var st: Dictionary = w.st.duplicate(); st.late = false; st.knuckle = false; w.st = st
	w.chaos = c

## the taker's own tricks; returns true while he still has the ball
static func scripted(w: Dictionary, dt: float, t: float, ev: Array) -> bool:
	var c: Dictionary = w.chaos; var b: Dictionary = w.ball
	if c.has("jug") and not c.jug.done: # keepy-uppies on the spot, then a volley with the shot he lined up
		var j: Dictionary = c.jug
		var u: float = t / j.dur
		if u < 1.0:
			b.x = j.x; b.z = j.z; b.y = R + 0.75 * absf(sin(PI * 5.0 * u)); b.rot += dt * 6.0
			if int(floorf(u * 5.0)) != j.n: j.n = int(floorf(u * 5.0)); ev.append("touch")
			return true
		j.done = true; w.tOff = t; b.y = 0.5; b.vx = j.v[0]; b.vy = j.v[1]; b.vz = j.v[2]; ev.append("volley")
		return false
	if c.has("drib") and not c.drib.done: # runs the ball round everyone at 7 m/s, little touches, walks it in
		var d: Dictionary = c.drib; var k: Dictionary = w.keeper
		var a: Array = d.pts[d.seg]; var q: Array = d.pts[d.seg + 1]
		var len := _hyp2(q[0] - a[0], q[1] - a[1])
		d.s += 7.0 * dt
		while d.s > len and d.seg < d.pts.size() - 2:
			d.s -= len; d.seg += 1; a = d.pts[d.seg]; q = d.pts[d.seg + 1]; len = _hyp2(q[0] - a[0], q[1] - a[1])
		var f := minf(1.0, d.s / len); var ux: float = (q[0] - a[0]) / len; var uz: float = (q[1] - a[1]) / len; var pz: float = b.z
		b.x = a[0] + (q[0] - a[0]) * f; b.z = a[1] + (q[1] - a[1]) * f; b.y = R + 0.05 * absf(sin(t * 14.0))
		b.vx = ux * 7.0; b.vy = 0.0; b.vz = uz * 7.0; b.rot += dt * 20.0
		d.kx = b.x - ux * 0.55; d.kz = b.z - uz * 0.55 # he runs right behind it
		if t - d.tap > 0.3: d.tap = t; ev.append("touch")
		if b.z > -4.0 and k.state != "down": k.state = "down"; ev.append("dummy") # sold a dummy
		if pz < 0.0 and b.z >= 0.0 and not w.ev.has("goal"): w.ev.goal = {"x": b.x, "y": b.y}
		if f >= 1.0 and d.seg == d.pts.size() - 2: d.done = true; b.vx = 0.0; b.vy = 0.0; b.vz = 0.0; ev.append("net")
		return true
	return false

static func kick(w: Dictionary, shot: Dictionary) -> void:
	w.st = launch(w, shot, w.ball)
	var rng: Rng = w.rng
	w.wob = [3.5 + rng.next() * 2.0, rng.next() * 6.283, 4.0 + rng.next() * 2.0, rng.next() * 6.283, 1.0 + shot.get("kn", 0.0)] if w.st.get("knuckle", false) else null
	# chaos: one random event per shot, drawn from the seeded rng so replays repeat it
	w.chaos = null
	if shot.get("chaos", false):
		var r := rng.next()
		var ev = chaos_named(shot.get("chaosName", ""))
		apply_chaos(w, ev if ev != null else CHAOS[int(floorf(r * CHAOS.size()))])
	w.phase = "flight"; w.ft = 0.0

## st: the kick style (null = plain flight, as the keeper imagines it)
static func accel(b: Dictionary, wind: Dictionary, t: float, st, wob) -> Array:
	var rx: float = b.vx - wind.x; var ry: float = b.vy; var rz: float = b.vz - wind.z
	var sp := hyp3(rx, ry, rz)
	# drag crisis: a spinless ball's drag jumps once it slows below ~31 m/s, so a knuckleball dies and drops late
	var d := DRAG * sp * (1.0 + KN.crisis * smooth((KN.from - sp) / KN.span) if st != null and st.get("knuckle", false) else 1.0)
	var m := MAGNUS * (0.25 + 1.3 * smooth((t - 0.1) / 0.6)) if st != null and st.get("late", false) else MAGNUS
	var ax: float = -d * rx + m * (b.sy * b.vz - b.sz * b.vy)
	var ay: float = -G - d * ry + m * (b.sz * b.vx - b.sx * b.vz)
	var az: float = -d * rz + m * (b.sx * b.vy - b.sy * b.vx)
	if wob != null: # no spin: the wake sheds unevenly, so the ball gets shoved sideways and down at random
		var h: float = sqrt(b.vx * b.vx + b.vz * b.vz)
		if h == 0.0: h = 1.0
		var k := clampf((hyp3(b.vx, b.vy, b.vz) - 14.0) / 14.0, 0.0, 1.0)
		var lat: float = KN.lat * k * wob[4] * sin(wob[0] * t + wob[1])
		ax += (lat * b.vz) / h; az -= (lat * b.vx) / h; ay += KN.up * k * wob[4] * sin(wob[2] * t + wob[3])
	return [ax, ay, az]

static func move(b: Dictionary, wind: Dictionary, dt: float, t: float, st, wob, ev) -> void:
	var a := accel(b, wind, t, st, wob)
	b.vx += a[0] * dt; b.vy += a[1] * dt; b.vz += a[2] * dt
	b.x += b.vx * dt; b.y += b.vy * dt; b.z += b.vz * dt
	var sd := 1.0 - 0.12 * dt
	b.sx *= sd; b.sy *= sd; b.sz *= sd
	if b.y < R:
		b.y = R
		if b.vy < 0.0:
			if ev != null and b.vy < -2.0: ev.append("bounce")
			b.vy = -b.vy * 0.45 if b.vy < -1.0 else 0.0
		var f := 1.0 - 1.5 * dt
		b.vx *= f; b.vz *= f; b.sx *= 0.9; b.sy *= 0.9; b.sz *= 0.9

## ball path with no wobble and no collisions: the aiming arc, and the tests. Returns [[x, y, z], ...]
static func preview(w: Dictionary, shot: Dictionary, max_d: float) -> Array:
	var b: Dictionary = w.ball.duplicate()
	var st := launch(w, shot, b)
	var pts := []
	var t := 0.0; var gap := 0.0 # dot every 0.3 m and step <= 10 cm, so 1000 km/h shots get a proper arc too
	for i in 6000:
		var sp := hyp3(b.vx, b.vy, b.vz)
		if sp == 0.0: sp = 1.0
		var dt := minf(1.0 / 240.0, 0.1 / sp)
		t += dt; gap += sp * dt
		move(b, w.L.wind, dt, t, st, null, null)
		if gap >= 0.3: gap = 0.0; pts.append([b.x, b.y, b.z])
		if _hyp2(b.x - w.start.x, b.z - w.start.z) > max_d: break
	return pts

## keeper's read of where the ball crosses his line: he sees the spin only partly, never the wobble or late swerve
static func predict(w: Dictionary, zp: float) -> Variant:
	var b: Dictionary = w.ball.duplicate(); var r: float = w.L.read
	b.sx *= r; b.sy *= r; b.sz *= r
	for i in range(1, 720):
		move(b, w.L.wind, 1.0 / 240.0, w.ft + i / 240.0, null, null, null)
		if b.z >= zp: return {"x": b.x, "y": b.y, "t": w.ft + i / 240.0}
		if b.vz <= 0.0: return null
	return null

static func seg(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> Dictionary:
	var dx := bx - ax; var dy := by - ay; var l2 := dx * dx + dy * dy
	if l2 == 0.0: l2 = 1e-9
	var t := clampf(((px - ax) * dx + (py - ay) * dy) / l2, 0.0, 1.0)
	var cx := ax + dx * t; var cy := ay + dy * t
	return {"d": sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy)), "t": t}

static func update_keeper(w: Dictionary, dt: float) -> void:
	var k: Dictionary = w.keeper; var L: Dictionary = w.L; var b: Dictionary = w.ball; var t: float = w.ft
	var scared: bool = w.chaos != null and w.chaos.keeper == "scared"
	k.cool -= dt
	if k.state == "idle": k.state = "ready"
	var ks: float = k.scale
	if k.state == "down": k.ax = k.x - 0.9 * ks; k.bx = k.x + 0.9 * ks; k.ay = 0.15; k.by = 0.15; return # tripped: flat on the grass
	# the wall hides the strike: he only reads the ball once it's past the wall line
	if w.seen == null and (b.x - w.start.x) * sin(w.yaw0) + (b.z - w.start.z) * cos(w.yaw0) > WALL_D + 0.3: w.seen = t
	if k.state == "ready" and t >= L.react and w.seen != null and t >= w.seen + 0.12:
		var p = predict(w, k.z)
		if p == null or absf(p.x) > HW + 0.7 or p.y > GH + 0.6: k.state = "watch"
		else:
			var expected: bool = absf(L.habit) >= 0.5 and sgn(p.x - k.x) == sgn(L.habit) # he expected that side
			var err: float = (1.0 - L.read) * (0.5 if expected else 1.0)
			var rng: Rng = w.rng
			k.tx = clampf(p.x + (rng.next() - 0.5) * err * 1.6, k.x - L.reach, k.x + L.reach)
			k.ty = clampf(p.y + (rng.next() - 0.5) * err * 0.6, 0.15, 2.45 * ks)
			k.tArr = p.t
			if scared: # the cat: he throws himself the other way
				var d0: float = k.tx - k.x
				var s := sgn(d0)
				if s == 0.0: s = 1.0
				k.tx = clampf(k.x - s * maxf(1.5, absf(d0)), k.x - L.reach, k.x + L.reach)
			var dx: float = k.tx - k.x
			k.state = "block" if absf(dx) < 0.5 and k.ty < 2.0 else "low" if k.ty < 0.7 else "high" if k.ty > 1.7 else "mid"
			k.px = k.x; k.t0 = t
			if k.state == "block": k.ty = maxf(k.ty, 1.2) # stay on his feet: body covers the low ball, hands the high one
			else: k.bx = k.x + sgn(dx) * 0.3; k.by = 1.4
	if k.state == "watch": k.x += clampf(clampf(b.x, -HW, HW) - k.x, -1.5 * dt, 1.5 * dt)
	if k.state == "ready" or k.state == "watch":
		k.ax = k.x; k.bx = k.x; k.ay = 0.1; k.by = (1.7 if k.state == "ready" else 1.95) * ks
		return
	if not k.get("reread", false) and t >= k.t0 + 0.15 and not b.held and not scared: # second look: correct part of the way
		k.reread = true
		var p = predict(w, k.z)
		if p != null and absf(p.x - k.tx) > 0.4:
			k.tx = clampf(k.tx + (p.x - k.tx) * 0.6, k.px - L.reach, k.px + L.reach)
			k.ty = clampf(k.ty + (p.y - k.ty) * 0.6, 1.2 if k.state == "block" else 0.15, 2.45 * ks)
	if k.state != "block" and not b.held and t > k.tArr + 0.25: k.ty = 0.3 # ball has gone by: land on the turf
	# hands chase the read; the body trails back toward the take-off foot (max 1.9 m)
	var sp: float = 3.5 if k.state == "block" else L.kspeed
	var ddx: float = k.tx - k.bx; var ddy: float = k.ty - k.by
	var dd := sqrt(ddx * ddx + ddy * ddy); var mv := minf(dd, sp * dt)
	if dd > 1e-6: k.bx += (ddx / dd) * mv; k.by += (ddy / dd) * mv
	var ex: float = k.bx - k.px; var ey: float = k.by
	var el := sqrt(ex * ex + ey * ey)
	if el == 0.0: el = 1.0
	var len := minf(el, 1.9 * ks)
	k.ax = k.bx - (ex / el) * len; k.ay = maxf(0.1, k.by - (ey / el) * len)

## substeps keep the ball moving <= 10 cm per tick, so even 1000 km/h shots can't skip through the wall or posts
static func step(w: Dictionary, dt: float) -> Array:
	var ev := []
	if w.phase != "flight": return ev
	var b: Dictionary = w.ball
	var n := mini(40, maxi(1, ceili((hyp3(b.vx, b.vy, b.vz) * dt) / 0.1)))
	for i in n: tick(w, dt / n, ev)
	return ev

static func tick(w: Dictionary, dt: float, ev: Array) -> void:
	var b: Dictionary = w.ball; var k: Dictionary = w.keeper; var e: Dictionary = w.ev
	w.ft += dt
	var t: float = w.ft
	for d in w.wall:
		var p: float = (t - d.jt) / 0.55
		d.y = 4.0 * d.jh * p * (1.0 - p) if p > 0.0 and p < 1.0 else 0.0
	update_keeper(w, dt)
	var tk: float = t - w.tOff # time since the ball actually left his foot (a juggle delays it)
	var c = w.chaos
	if c != null and scripted(w, dt, t, ev): pass # he still has the ball
	elif c != null and c.has("drib"): pass # walked in: nothing more to simulate
	elif b.held: b.x = k.bx; b.y = maxf(R, k.by); b.z = k.z + 0.15; b.vx = 0.0; b.vy = 0.0; b.vz = 0.0
	else:
		var px: float = b.x; var py: float = b.y; var pz: float = b.z
		move(b, w.L.wind, dt, tk, w.st, w.wob, ev)
		if c != null and c.kind == "push" and t >= c.t0 and t < c.t0 + c.dur: # wind, lift, weight, bees
			var o := sin(c.osc * t) if c.osc != 0.0 else 1.0
			b.vx += c.ax * o * dt; b.vy += c.ay * dt; b.vz += c.az * dt
		if c != null and c.kind == "hit" and not c.done and t >= c.t0 and (b.y > 0.4 or t > c.t0 + 0.6): # one knock
			c.done = true; b.vx += c.vx; b.vy += c.vy; b.vz += c.vz; ev.append("chaos")
		b.rot += dt * (hyp3(b.sx, b.sy, b.sz) * 35.0 + (0.4 if w.wob != null else 0.0) + sqrt(b.vx * b.vx + b.vz * b.vz) * 0.05)

		# wall: boxes per defender in the wall's own frame
		var fx := sin(w.wallYaw); var fz := cos(w.wallYaw)
		var wc = c.wall if c != null else null
		var tall := 0.35 if wc == "trip" else 1.86 # tripped: lying on the grass
		for d in ([] if wc == "strike" else w.wall): # on strike: nobody there
			var rx: float = b.x - d.x; var rz: float = b.z - d.z
			var al := rx * fx + rz * fz; var la := rx * fz - rz * fx; var hy: float = b.y - d.y
			var half := 0.13 if hy > 1.6 else 0.27
			if absf(al) < 0.15 + R and absf(la) < half + R and hy > -R and hy < tall + R:
				var vn: float = b.vx * fx + b.vz * fz
				if vn > 0.0:
					b.vx -= 1.35 * vn * fx; b.vz -= 1.35 * vn * fz; b.vx += (w.rng.next() - 0.5) * 3.0; b.vy = absf(b.vy) * 0.3 + 1.5
					b.sx *= 0.3; b.sy *= 0.3; b.sz *= 0.3; w.wob = null
					if not e.has("wall"): e.wall = t
					ev.append("wall")

		# posts and crossbar (cylinders)
		for sx in [-HW, HW]:
			var dx: float = b.x - sx; var dd := sqrt(dx * dx + b.z * b.z)
			if dd < R + PR and dd > 1e-6 and b.y < GH + PR: _post(w, dx / dd, 0.0, b.z / dd, dd, t, ev)
		if absf(b.x) < HW:
			var dy: float = b.y - GH; var dd := sqrt(dy * dy + b.z * b.z)
			if dd < R + PR and dd > 1e-6: _post(w, 0.0, dy / dd, b.z / dd, dd, t, ev)

		# keeper: capsule from feet/hips (a) to hands (b) in his plane
		if k.cool <= 0.0 and absf(b.z - k.z) < 0.25 + R:
			var cs := seg(b.x, b.y, k.ax, k.ay, k.bx, k.by)
			if cs.d < 0.22 * k.scale + R:
				var sp := hyp3(b.vx, b.vy, b.vz)
				k.cool = 0.5
				if not e.has("save"): e.save = t
				ev.append("save")
				if sp < 18.0 and cs.t > 0.55 and k.state != "high": b.held = true
				else: # parry: always back out of the goal; high ones popped up, the rest palmed sideways
					var out := sgn(b.x - k.ax)
					if out == 0.0: out = 1.0
					var rng: Rng = w.rng
					b.vz = -absf(b.vz) * (0.15 + rng.next() * 0.15)
					b.vx = out * sp * (0.15 + rng.next() * 0.2)
					b.vy = 6.0 + rng.next() * 2.0 if k.state == "high" else 1.5 + rng.next() * 3.0
					b.sx = 0.0; b.sy = 0.0; b.sz = 0.0; w.wob = null

		# goal line
		if pz < 0.0 and b.z >= 0.0:
			var f: float = -pz / (b.z - pz); var cx: float = px + (b.x - px) * f; var cy: float = py + (b.y - py) * f
			if absf(cx) < HW and cy < GH:
				e.goal = {"x": cx, "y": cy}
				e.target = false
				if w.L.targets:
					for q in TARGETS:
						if _hyp2(cx - q[0], cy - q[1]) < TARGET_R: e.target = true
			elif not e.has("out"): e.out = {"x": cx, "y": cy}

		# nets: back, sides, roof
		var in_x := absf(b.x) < HW; var in_y: bool = b.y < GH; var in_z: bool = b.z > 0.0 and b.z < ND
		if pz < ND and b.z >= ND and in_x and in_y: b.z = ND - 0.01; b.vz *= -0.1; b.vx *= 0.4; b.vy *= 0.4; ev.append("net")
		if in_z and in_y and (absf(px) < HW) != in_x: b.x = px; b.vx *= -0.2; b.vz *= 0.6; ev.append("sidenet")
		if in_z and in_x and (py < GH) != in_y: b.y = py; b.vy *= -0.2; b.vz *= 0.6; ev.append("sidenet")

	if w.result == null:
		var sp := hyp3(b.vx, b.vy, b.vz)
		var why := "save" if e.has("save") else "wall" if e.has("wall") else "post" if e.has("post") else "wide"
		var busy: bool = c != null and (c.has("drib") or (c.has("jug") and not c.jug.done))
		if e.has("goal"): w.result = "goal"
		elif b.held: w.result = "save"
		elif e.has("out"): w.result = why if (e.has("save") or e.has("post") or e.has("wall")) else "over" if e.out.y >= GH else "wide"
		elif e.has("save") and t - e.save > 0.8 and b.vz < 3.0: w.result = "save"
		elif e.has("wall") and t - e.wall > 0.9 and b.vz < 2.0: w.result = "wall"
		elif e.has("post") and t - e.post > 1.0 and b.vz < 1.0: w.result = "post"
		elif not busy and (tk > 4.0 or (sp < 0.5 and b.y < R + 0.01)): w.result = why
		if w.result != null: ev.append("result")

static func _post(w: Dictionary, nx: float, ny: float, nz: float, d: float, t: float, ev: Array) -> void:
	var b: Dictionary = w.ball
	var push := R + PR - d; var vn: float = b.vx * nx + b.vy * ny + b.vz * nz
	b.x += nx * push; b.y += ny * push; b.z += nz * push
	if vn < 0.0:
		b.vx -= 1.7 * vn * nx; b.vy -= 1.7 * vn * ny; b.vz -= 1.7 * vn * nz
		b.sx *= 0.5; b.sy *= 0.5; b.sz *= 0.5; w.wob = null
		if not w.ev.has("post"): w.ev.post = t
		ev.append("post")

# ---------------------------------------------------------------- progression rules
## stars: 1 = goal, 2 = with the first ball of the level, 3 = first ball + top bins / in off the post / trivela / knuckle
static func stars(w: Dictionary, first_ball: bool) -> int:
	if w.result != "goal": return 0
	var st: Dictionary = w.get("st") if w.get("st") != null else {}
	var trick: bool = w.ev.get("target", false) or w.ev.has("post") or st.get("late", false) or st.get("knuckle", false)
	return 1 + (1 if first_ball else 0) + (1 if first_ball and trick else 0)

static func multiplier(streak: int) -> int: return mini(5, 1 + streak) # points multiplier for the next goal

## gap between ball and frame in m, or null when it did not go out
static func miss_by(w: Dictionary) -> Variant:
	if not w.ev.has("out"): return null
	return maxf(0.0, maxf(absf(w.ev.out.x) - HW, w.ev.out.y - GH) - R - PR)

const RANKS := [
	{"name": "BEGINNER", "xp": 0, "perk": "SCORE GOALS TO EARN XP"},
	{"name": "AMATEUR", "xp": 80, "perk": "LONG GUIDE: LONGER AIM ARC"},
	{"name": "SEMI-PRO", "xp": 220, "perk": "EXTRA BALL: 4 PER LEVEL"},
	{"name": "PRO", "xp": 450, "perk": "WHIP MASTER: +20% CURVE"},
	{"name": "WORLD CLASS", "xp": 800, "perk": "CANNON: +10% SHOT POWER"},
	{"name": "ELITE", "xp": 1300, "perk": "MIND GAMES: KEEPER READS YOU LATE"},
	{"name": "LEGEND", "xp": 2000, "perk": "FULL GUIDE: SEE THE WHOLE FLIGHT"},
]

static func rank_of(xp: int) -> int:
	var r := 0
	while r + 1 < RANKS.size() and xp >= RANKS[r + 1].xp: r += 1
	return r

static func xp_for(n_stars: int, streak: int, dist: float, chaos := false) -> int: # CHAOS mode pays 10x
	return (10 + 10 * n_stars + 5 * mini(streak, 5) + maxi(0, int(floorf(dist - 18.0 + 0.5)))) * (10 if chaos else 1)

static func _days(y: int, m: int, d: int) -> int: # days since 1970-01-01 for a civil date (Howard Hinnant's algorithm)
	if m <= 2: y -= 1
	var era := int(floorf(y / 400.0)); var yoe := y - era * 400
	var mp := (m + 9) % 12; var doy := (153 * mp + 2) / 5 + d - 1
	var doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
	return era * 146097 + doe - 719468

## daily challenge: one free kick per calendar day, built from the date so every player gets the same one
static func daily(y: int, m: int, d: int) -> Dictionary:
	var key := y * 10000 + m * 100 + d
	var r := Rng.new(int(fmod(float(key) * 2654435761.0, 4294967296.0))) # float maths on purpose: matches the JS
	var no := _days(y, m, d) - _days(2026, 11, 24) + 1 # daily #1 is launch day
	var dist := 20.0 + floorf(r.next() * 120.0 + 0.5) / 10.0
	var ang := floorf((r.next() - 0.5) * 60.0 + 0.5) # floorf(x + .5) is JS Math.round
	var wall_n := 3 + int(floorf(r.next() * 3.0))
	var n := 6 + int(floorf(r.next() * 7.0))
	return {"key": key, "no": no, "n": n, "seed": int(r.next() * 2147483647.0), "spot": {"dist": dist, "ang": ang, "wallN": wall_n}}
