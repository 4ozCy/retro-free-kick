extends Node2D
## Phase 2 core loop: aim, kick, keeper, score. Camera maths are the same as www/game.js so the view matches.
## Swipe up on the pitch to shoot (direction = aim, length = power, bow = whip); tap a style button to switch.
## Keyboard: Left/Right aim, Up/Down power, 1-4 style, Space/Enter kick.

const W := 270.0
const H := 480.0
const UI_Y := 390.0
const STEP := 1.0 / 240.0
const CAM_BACK := 4.6
const CAM_H := 3.8
const BALL_SY := 362.0
const BAR_SY := 104.0
const BTN_Y := 393.0

var cam := {"x": 0.0, "y": 0.0, "z": 0.0, "f": [0.0, 0.0, 1.0], "r": [1.0, 0.0, 0.0], "u": [0.0, 1.0, 0.0], "F": 400.0, "cy": 200.0}
var cam_home: Dictionary; var cam_pos: Dictionary; var cam_look: Dictionary
var cam_zoom := 1.0; var base_f := 400.0; var base_cy := 200.0

var world: Dictionary
var shot := {"style": 1, "aim": 0.0, "power": 0.6, "u": 0.65, "v": -0.2}
var state := "aim" # aim | flight | result | over
var state_t := 0.0
var acc := 0.0
var level := 0; var lives := 3; var score := 0; var streak := 0
var best := 0
var msg := ""; var msg_col := Color.WHITE
var ptr = null # active swipe
var font: Font

func _ready() -> void:
	font = ThemeDB.fallback_font
	best = _load_best()
	setup_level()

# ------------------------------------------------------------------ camera (same as the JS)
func basis(p: Dictionary, l: Dictionary) -> void:
	var fx: float = l.x - p.x; var fy: float = l.y - p.y; var fz: float = l.z - p.z
	var fl := sqrt(fx * fx + fy * fy + fz * fz); fx /= fl; fy /= fl; fz /= fl
	var rl := sqrt(fz * fz + fx * fx); var rx := fz / rl; var rz := -fx / rl # right = up x forward (no roll)
	cam.x = p.x; cam.y = p.y; cam.z = p.z
	cam.f = [fx, fy, fz]; cam.r = [rx, 0.0, rz]
	cam.u = [fy * rz, fz * rx - fx * rz, -fy * rx]

func proj(x: float, y: float, z: float) -> Variant: # -> Vector3(screen x, screen y, pixels per metre) or null behind the camera
	var dx: float = x - cam.x; var dy: float = y - cam.y; var dz: float = z - cam.z
	var f: Array = cam.f; var u: Array = cam.u
	var Z: float = dx * f[0] + dy * f[1] + dz * f[2]
	if Z < 0.05: return null
	var s: float = cam.F / Z
	return Vector3(W / 2.0 + (dx * cam.r[0] + dz * cam.r[2]) * s, cam.cy - (dx * u[0] + dy * u[1] + dz * u[2]) * s, s)

func depth(x: float, y: float, z: float) -> float:
	return (x - cam.x) * cam.f[0] + (y - cam.y) * cam.f[1] + (z - cam.z) * cam.f[2]

func frame_cam() -> void: # ball and crossbar at fixed screen heights so every distance reads the same
	var b: Dictionary = world.ball; var fx := sin(world.yaw0); var fz := cos(world.yaw0)
	cam_home = {"x": b.x - fx * CAM_BACK, "y": CAM_H, "z": b.z - fz * CAM_BACK}
	cam_pos = cam_home.duplicate(); cam_look = {"x": 0.0, "y": 1.0, "z": 0.0}; cam_zoom = 1.0
	basis(cam_pos, cam_look)
	var yb := _yz(b.x, Sim.R, b.z); var yc := _yz(0.0, Sim.GH, 0.0)
	base_f = (BALL_SY - BAR_SY) / (yc - yb); base_cy = BALL_SY + base_f * yb
	cam.F = base_f; cam.cy = base_cy

func _yz(x: float, y: float, z: float) -> float:
	var dx: float = x - cam.x; var dy: float = y - cam.y; var dz: float = z - cam.z
	return (dx * cam.u[0] + dy * cam.u[1] + dz * cam.u[2]) / (dx * cam.f[0] + dy * cam.f[1] + dz * cam.f[2])

func update_cam(dt: float) -> void:
	var b: Dictionary = world.ball; var fx := sin(world.yaw0); var fz := cos(world.yaw0)
	var tx: float = cam_home.x; var tz: float = cam_home.z; var lx := 0.0; var ly := 1.0; var lz := 0.0; var zoom := 1.0
	if state == "flight" or state == "result": # dolly up behind the ball, keep goal and ball in frame
		var travel := clampf((b.x - world.start.x) * fx + (b.z - world.start.z) * fz, 0.0, minf(world.L.dist - 13.0, 6.0)) * 0.85
		tx += fx * travel; tz += fz * travel
		lx = b.x * 0.35; ly = 1.0 + (b.y - 1.0) * 0.35; lz = b.z * 0.35; zoom = 1.12
	var k := 1.0 - exp(-3.5 * dt)
	cam_pos.x += (tx - cam_pos.x) * k; cam_pos.z += (tz - cam_pos.z) * k
	cam_look.x += (lx - cam_look.x) * k; cam_look.y += (ly - cam_look.y) * k; cam_look.z += (lz - cam_look.z) * k
	cam_zoom += (zoom - cam_zoom) * k
	basis(cam_pos, cam_look)
	cam.F = base_f * cam_zoom; cam.cy = base_cy

# ------------------------------------------------------------------ game flow
func setup_level() -> void:
	world = Sim.new_world(level, randi())
	state = "aim"; state_t = 0.0; acc = 0.0
	frame_cam()

func pick_style(i: int) -> void:
	shot.style = i; shot.u = Sim.STYLES[i].u; shot.v = Sim.STYLES[i].v

func do_kick() -> void:
	if state != "aim": return
	Sim.kick(world, shot.duplicate())
	state = "flight"; state_t = 0.0

func on_result() -> void:
	state = "result"; state_t = 0.0
	var r: String = world.result
	if r == "goal":
		score += Sim.multiplier(streak); streak += 1
		msg = "GOAL!"; msg_col = Color("ffe040")
		best = maxi(best, score); _save_best()
	else:
		streak = 0; lives -= 1
		msg = {"save": "SAVED!", "wall": "BLOCKED!", "post": "OFF THE POST!", "over": "OVER!", "wide": "WIDE!"}.get(r, "MISS!")
		msg_col = Color("ff6040")

func advance() -> void:
	if world.result == "goal": level += 1
	if lives <= 0: state = "over"; state_t = 0.0; return
	setup_level()

func restart() -> void:
	level = 0; lives = 3; score = 0; streak = 0
	setup_level()

func _process(delta: float) -> void:
	delta = minf(delta, 0.1)
	state_t += delta
	if state == "flight" or state == "result":
		acc += delta
		while acc >= STEP:
			acc -= STEP
			Sim.step(world, STEP)
			if state == "flight" and world.result != null: on_result()
	update_cam(delta)
	queue_redraw()

# ------------------------------------------------------------------ input
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE, KEY_ENTER:
				if state == "aim": do_kick()
				else: _tap()
			KEY_LEFT: shot.aim = clampf(shot.aim - 0.05, -1.0, 1.0)
			KEY_RIGHT: shot.aim = clampf(shot.aim + 0.05, -1.0, 1.0)
			KEY_UP: shot.power = clampf(shot.power + 0.05, 0.05, 1.0)
			KEY_DOWN: shot.power = clampf(shot.power - 0.05, 0.05, 1.0)
			KEY_1, KEY_2, KEY_3, KEY_4: pick_style(event.keycode - KEY_1)
		return
	var e := make_input_local(event)
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed: _down(e.position)
		else: _up()
	elif e is InputEventMouseMotion and ptr != null:
		_drag(e.position)

func _tap() -> void:
	if state == "result" and state_t > 0.9: advance()
	elif state == "over" and state_t > 0.8: restart()

func _down(p: Vector2) -> void:
	if state != "aim": _tap(); return
	if p.y >= BTN_Y and p.y < BTN_Y + 20.0:
		var i := int((p.x - 3.0) / 66.0)
		if i >= 0 and i < 4: pick_style(i)
		return
	if p.y >= UI_Y + 26.0: do_kick(); return # big KICK bar
	if p.y < UI_Y: ptr = {"s": p, "pts": [p], "u0": shot.u, "live": false}

func _drag(p: Vector2) -> void: # swipe: direction = aim, length = power, sideways bow of the path = extra whip
	ptr.pts.append(p)
	var d: Vector2 = p - ptr.s; var L := d.length()
	if -d.y < 12.0: ptr.live = false; return # dragged back down: cancel, keep the settings
	ptr.live = true
	shot.power = clampf(L / 170.0, 0.05, 1.0)
	shot.aim = clampf(atan2(d.x, -d.y) / 0.6, -1.0, 1.0)
	var dev := 0.0
	for q in ptr.pts:
		var s: float = ((q.x - ptr.s.x) * -d.y + (q.y - ptr.s.y) * d.x) / L
		if absf(s) > absf(dev): dev = s
	var spin: float = Sim.STYLES[shot.style].spin
	shot.u = clampf(ptr.u0 + clampf(dev / (L * 0.3), -1.0, 1.0) * 0.8 * (sign(spin) if spin != 0.0 else 1.0), -0.95, 0.95)

func _up() -> void:
	if ptr == null: return
	var live: bool = ptr.live
	ptr = null
	if live and shot.power > 0.12: do_kick()

# ------------------------------------------------------------------ drawing
func _draw() -> void:
	_draw_world()
	_draw_hud()

func _quad(pts: Array, col: Color) -> void: # ground polygon from world points; skipped if any corner is behind the camera
	var ps := PackedVector2Array()
	for q in pts:
		var p = proj(q[0], 0.0, q[1])
		if p == null: return
		ps.append(Vector2(p.x, p.y))
	draw_colored_polygon(ps, col)

func _line3(a: Array, b: Array, col: Color, w := 1.0) -> void:
	var p = proj(a[0], a[1], a[2]); var q = proj(b[0], b[1], b[2])
	if p != null and q != null: draw_line(Vector2(p.x, p.y), Vector2(q.x, q.y), col, w)

func _draw_world() -> void:
	# sky, then the stand, then grass in stripes along the pitch
	for i in 24: draw_rect(Rect2(0, i * 20, W, 20), Color8(18 + 3 * i, 20 + i, 58 + 2 * i))
	var hz = proj(cam.x + cam.f[0] * 2000.0, 0.0, cam.z + cam.f[2] * 2000.0)
	var hy: float = hz.y if hz != null else 150.0
	draw_rect(Rect2(0, hy - 40, W, 40), Color("2e2e48"))
	draw_rect(Rect2(0, hy, W, H - hy), Color("3d9b3d"))
	for k in range(-24, 10):
		if k % 2 == 0: _quad([[-60.0, k * 3.0], [60.0, k * 3.0], [60.0, k * 3.0 + 3.0], [-60.0, k * 3.0 + 3.0]], Color("2f852f"))
	var white := Color("e6eee6")
	_line3([-40.0, 0.0, 0.0], [40.0, 0.0, 0.0], white) # goal line
	for x in [-20.16, 20.16]: _line3([x, 0.0, 0.0], [x, 0.0, -16.5], white)
	_line3([-20.16, 0.0, -16.5], [20.16, 0.0, -16.5], white)

	var b: Dictionary = world.ball; var k: Dictionary = world.keeper
	var HW := Sim.HW; var GH := Sim.GH
	# net: back frame and a few threads
	var net := Color(1, 1, 1, 0.35)
	for i in 9:
		var x := -HW + 2.0 * HW * i / 8.0
		_line3([x, GH, 0.0], [x, 0.0, Sim.ND], net)
	for j in 5:
		var y := GH * j / 4.0
		_line3([-HW, y, Sim.ND], [HW, y, Sim.ND], net)

	var items := []
	items.append([depth(0.0, 1.2, 0.0), _draw_goal])
	items.append([depth((k.ax + k.bx) / 2.0, 1.0, k.z), _draw_keeper])
	for d in world.wall: items.append([depth(d.x, 1.0, d.z), _draw_defender.bind(d)])
	items.append([depth(b.x, b.y, b.z), _draw_ball])
	items.sort_custom(func(p, q): return p[0] > q[0])
	for it in items: it[1].call()
	if state == "aim": _draw_arc()

func _draw_goal() -> void:
	var w := Color("f4f4f4")
	var p = proj(0.0, 0.0, 0.0)
	var pw := maxf(1.0, Sim.PR * 2.0 * (p.z if p != null else 10.0))
	for x in [-Sim.HW, Sim.HW]: _line3([x, 0.0, 0.0], [x, Sim.GH + Sim.PR, 0.0], w, pw)
	_line3([-Sim.HW - Sim.PR, Sim.GH, 0.0], [Sim.HW + Sim.PR, Sim.GH, 0.0], w, pw)
	if world.L.targets:
		for t in Sim.TARGETS:
			var c = proj(t[0], t[1], 0.03)
			if c != null: draw_arc(Vector2(c.x, c.y), Sim.TARGET_R * c.z, 0, TAU, 20, Color("ffd020"), 1.0)

func _figure(x: float, y: float, z: float, h: float, shirt: Color) -> void: # a blocky player standing at (x, y, z), h metres tall
	var f = proj(x, y, z); var t = proj(x, y + h, z)
	if f == null or t == null: return
	var w := maxf(2.0, 0.5 * f.z)
	var top: float = t.y; var hh: float = f.y - t.y
	_shadow(x, z, 0.32)
	draw_rect(Rect2(f.x - w * 0.4, top + hh * 0.55, w * 0.8, hh * 0.45), Color("202028")) # shorts + legs
	draw_rect(Rect2(f.x - w / 2.0, top + hh * 0.18, w, hh * 0.42), shirt)
	draw_circle(Vector2(f.x, top + hh * 0.09), maxf(1.0, hh * 0.09), Color("d8a070"))

func _draw_defender(d: Dictionary) -> void:
	if world.chaos != null and world.chaos.wall == "strike": return
	_figure(d.x, d.y, d.z, 1.86, Color("c42020"))

func _draw_keeper() -> void:
	var k: Dictionary = world.keeper
	var a = proj(k.ax, k.ay, k.z); var c = proj(k.bx, k.by, k.z)
	if a == null or c == null: return
	_shadow((k.ax + k.bx) / 2.0, k.z, 0.5)
	var w := maxf(2.0, 0.44 * a.z * k.scale)
	var pa := Vector2(a.x, a.y); var pc := Vector2(c.x, c.y)
	draw_line(pa, pc, Color("30c060"), w)
	draw_circle(pc, w * 0.45, Color("f0f020")) # gloves
	draw_circle(pa.lerp(pc, 0.82), w * 0.4, Color("d8a070")) # head just below the hands

func _shadow(x: float, z: float, r: float) -> void:
	var p = proj(x, 0.0, z)
	if p == null: return
	draw_set_transform(Vector2(p.x, p.y), 0.0, Vector2(1.0, 0.3))
	draw_circle(Vector2.ZERO, r * p.z, Color(0, 0.1, 0, 0.35))
	draw_set_transform(Vector2.ZERO)

func _draw_ball() -> void:
	var b: Dictionary = world.ball
	_shadow(b.x, b.z, Sim.R * 1.2)
	var p = proj(b.x, b.y, b.z)
	if p == null: return
	var r := maxf(1.5, Sim.R * p.z)
	draw_circle(Vector2(p.x, p.y), r + 1.0, Color("101018"))
	draw_circle(Vector2(p.x, p.y), r, Color("f8f8f8"))
	var a: float = b.rot
	draw_circle(Vector2(p.x, p.y) + Vector2(cos(a), sin(a)) * r * 0.45, r * 0.3, Color("202028"))

func _draw_arc() -> void: # the aiming guide: first 12 m of the flight with no wobble
	var pts := Sim.preview(world, shot, 12.0)
	for i in range(0, pts.size(), 2):
		var p = proj(pts[i][0], pts[i][1], pts[i][2])
		if p != null: draw_rect(Rect2(roundf(p.x), roundf(p.y), 2, 2), Color(1, 1, 1, 1.0 - float(i) / pts.size()))

func _text(s: String, x: float, y: float, size := 8, col := Color.WHITE, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var w := 0.0 if align == HORIZONTAL_ALIGNMENT_LEFT else W
	var x0 := x if align == HORIZONTAL_ALIGNMENT_LEFT else 0.0
	draw_string(font, Vector2(x0 + 1, y + 1), s, align, w, size, Color.BLACK)
	draw_string(font, Vector2(x0, y), s, align, w, size, col)

func _draw_hud() -> void:
	draw_rect(Rect2(0, 0, W, 26), Color(0.05, 0.06, 0.16, 0.85))
	_text("LEVEL %d" % (level + 1), 4, 11, 8, Color("60e0ff"))
	_text("SCORE %d" % score, 4, 22, 8)
	_text("BEST %d" % best, 0, 11, 8, Color("ffe060"), HORIZONTAL_ALIGNMENT_CENTER)
	for i in 3: draw_circle(Vector2(W - 10 - i * 11, 12), 4, Color("f8f8f8") if i < lives else Color("404050"))
	if streak > 0: _text("STREAK %d  NEXT GOAL X%d" % [streak, Sim.multiplier(streak)], 0, 22, 8, Color("ff8030"), HORIZONTAL_ALIGNMENT_CENTER)

	# bottom panel: styles, aim/power readout, kick bar
	draw_rect(Rect2(0, UI_Y, W, H - UI_Y), Color("141834"))
	for i in 4:
		var on: bool = shot.style == i
		draw_rect(Rect2(3 + i * 66, BTN_Y, 64, 20), Color("30d070") if on else Color("2a3270"))
		_text(Sim.STYLES[i].name, 3 + i * 66 + 32 - Sim.STYLES[i].name.length() * 2.5, BTN_Y + 14, 8, Color("002010") if on else Color("d0dcff"))
	_text(Sim.STYLES[shot.style].desc, 0, UI_Y + 38, 8, Color("a0b0e0"), HORIZONTAL_ALIGNMENT_CENTER)
	draw_rect(Rect2(28, UI_Y + 44, 214, 6), Color("2a3270"))
	draw_rect(Rect2(28, UI_Y + 44, 214 * shot.power, 6), Color("ff8030"))
	draw_rect(Rect2(28 + 107 + 107 * shot.aim - 1, UI_Y + 42, 3, 10), Color.WHITE)
	draw_rect(Rect2(60, UI_Y + 58, 150, 24), Color("c42020") if state == "aim" else Color("502030"))
	_text("KICK", 0, UI_Y + 74, 12, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	if state == "aim" and state_t < 3.0: _text("SWIPE UP TO SHOOT", 0, 60, 8, Color(1, 1, 1, 1.0 - state_t / 3.0), HORIZONTAL_ALIGNMENT_CENTER)

	if state == "result":
		_text(msg, 0, 170, 24, msg_col, HORIZONTAL_ALIGNMENT_CENTER)
		if state_t > 0.9: _text("TAP TO CONTINUE", 0, 200, 8, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	if state == "over":
		draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 0.6))
		_text("FULL TIME", 0, 180, 24, Color("ff6040"), HORIZONTAL_ALIGNMENT_CENTER)
		_text("SCORE %d   BEST %d" % [score, best], 0, 210, 10, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
		if state_t > 0.8: _text("TAP TO PLAY AGAIN", 0, 240, 8, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)

# ------------------------------------------------------------------ save
const SAVE := "user://best.txt"
func _load_best() -> int:
	var f := FileAccess.open(SAVE, FileAccess.READ)
	return clampi(f.get_as_text().to_int(), 0, 1000000) if f else 0
func _save_best() -> void:
	var f := FileAccess.open(SAVE, FileAccess.WRITE)
	if f: f.store_string(str(best))
