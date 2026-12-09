extends SceneTree
## Headless tests for the ported sim, mirroring test/physics.test.js, plus parity checks against the JS sim.
## Run: godot --headless --path godot -s res://tests/test_sim.gd   (exits 1 on any failure)

var fails := 0
var cur := ""

func ok(cond: bool, msg := "") -> void:
	if not cond:
		fails += 1
		printerr("  FAIL [%s] %s" % [cur, msg])

func near(a: float, b: float, eps := 1e-9) -> bool: return absf(a - b) < eps

func fly(lvl: int, shot: Dictionary, seed := 7) -> Dictionary:
	var w := Sim.new_world(lvl, seed)
	Sim.kick(w, shot)
	var i := 0
	while i < 240 * 6 and w.result == null:
		Sim.step(w, 1.0 / 240.0); i += 1
	return w

func run(w: Dictionary, n := 1440) -> Dictionary:
	var i := 0
	while i < n and w.result == null:
		Sim.step(w, 1.0 / 240.0); i += 1
	return w

func end_x(shot: Dictionary) -> float: return Sim.preview(Sim.new_world(0, 1), shot, 25.0)[-1][0]

func S(base: Dictionary, extra: Dictionary) -> Dictionary:
	var d := base.duplicate(); d.merge(extra, true); return d

func frange(a: float, b: float, step: float) -> Array: # JS-style accumulating float loop: for (x = a; x <= b; x += step)
	var out := []; var x := a
	while x <= b: out.append(x); x += step
	return out

func _init() -> void:
	var t0 := Time.get_ticks_msec()
	for name in [
		"parity_with_js", "curve", "knuckle_spin", "loft", "straight_wall", "levels_scorable", "mega_speed", "mega_curve",
		"chaos_variety", "chaos_gust", "spot", "power_over_wall", "stars", "multiplier", "xp", "perks", "keeper_corners",
		"hero_perks", "knuckle_dips", "replays", "keeper_angle", "keeper_habit", "people_chaos", "goal_chaos", "daily",
	]:
		cur = name
		var f0 := fails; var s0 := Time.get_ticks_msec()
		call("t_" + name)
		print("%s %s (%d ms)" % ["ok  " if fails == f0 else "FAIL", name, Time.get_ticks_msec() - s0])
	print("%d failures, %.1f s" % [fails, (Time.get_ticks_msec() - t0) / 1000.0])
	quit(1 if fails else 0)

# same inputs as the JS sim must give the same shot (golden values printed by node from www/game.js)
func t_parity_with_js() -> void:
	var w := Sim.new_world(7, 12345, {"dist": 27.0, "ang": -12.0, "habit": 0.5})
	w.L.react = 0.5; w.L.read = 0.4
	Sim.kick(w, {"style": 2, "aim": -0.3, "power": 0.8, "u": 0.6, "v": -0.4, "cv": 0.2, "kn": 0.1})
	run(w)
	ok(w.result == "wall" and near(w.ball.x, -4.596936820360286, 1e-6) and near(w.ball.z, -24.750561420217075, 1e-6) and near(w.keeper.bx, 0.690144307795248, 1e-6),
		"replay %s %f %f %f" % [w.result, w.ball.x, w.ball.z, w.keeper.bx])
	for c in [
		[2, 5, {"style": 1, "aim": -0.25, "power": 0.7, "u": -0.6, "v": -0.8}, "save", 3.2332295194930194, -3.549179060680595],
		[2, 5, {"style": 1, "aim": 0.5, "power": 0.7, "u": 0.6, "v": -0.8}, "post", -1.4765448392476703, -11.583892146122539],
		[6, 3, {"style": 3, "aim": -0.2, "power": 1.0, "u": 0.0, "v": -0.5}, "wall", -3.2112680841578554, -24.12979063477612],
		[4, 9, {"style": 1, "aim": 0.0, "power": 0.7, "u": 0.3, "v": -0.3, "chaos": true}, "wall", -4.895595253451182, -20.64216698258936],
	]:
		var v := fly(c[0], c[2], c[1])
		ok(v.result == c[3] and near(v.ball.x, c[4], 1e-6) and near(v.ball.z, c[5], 1e-6), "L%d %s %f %f" % [c[0], v.result, v.ball.x, v.ball.z])
	ok(fly(4, {"style": 1, "aim": 0.0, "power": 0.7, "u": 0.3, "v": -0.3, "chaos": true}, 9).chaos.name == "TYING LACES", "chaos pick")
	var d := Sim.daily(2026, 12, 9)
	ok(d.no == 16 and d.n == 11 and d.seed == 1875644657 and near(d.spot.dist, 27.3) and d.spot.ang == 29.0 and d.spot.wallN == 5, str(d))

func t_curve() -> void:
	var base := {"aim": 0.0, "power": 0.6, "v": 0.0}
	ok(end_x(S(base, {"style": 1, "u": 0.7})) < end_x(S(base, {"style": 1, "u": 0.0})) - 1.0)
	ok(end_x(S(base, {"style": 2, "u": 0.7})) > end_x(S(base, {"style": 2, "u": 0.0})) + 1.0)

func t_knuckle_spin() -> void:
	var xs := []
	for seed in [1, 2]:
		var w := Sim.new_world(6, seed)
		Sim.kick(w, {"style": 3, "aim": 0.2, "power": 1.0, "u": 0.5, "v": 0.3})
		ok(Sim.hyp3(w.ball.sx, w.ball.sy, w.ball.sz) == 0.0)
		for i in 200: Sim.step(w, 1.0 / 240.0)
		xs.append(w.ball.x)
	ok(absf(xs[0] - xs[1]) > 0.1)

func t_loft() -> void:
	var w := Sim.new_world(0, 1); var s := {"style": 1, "aim": 0.0, "power": 0.6, "u": 0.0}
	ok(Sim.preview(w, S(s, {"v": -0.8}), 9.0)[-1][1] > Sim.preview(w, S(s, {"v": 0.8}), 9.0)[-1][1] + 1.0)

func t_straight_wall() -> void:
	ok(fly(0, {"style": 0, "aim": 0.0, "power": 0.8, "u": 0.0, "v": 0.2}).result != "goal")

func t_levels_scorable() -> void:
	for L in Sim.LEVELS.size():
		var found := false
		for s in 4:
			for a in frange(-1.0, 1.001, 0.1):
				for p in [0.4, 0.7, 1.0]:
					for u in [-0.8, -0.4, 0.0, 0.4, 0.8]:
						for v in [-0.8, -0.4, 0.0]:
							if fly(L, {"style": s, "aim": a, "power": p, "u": u, "v": v}).result == "goal": found = true; break
						if found: break
					if found: break
				if found: break
			if found: break
		ok(found, "level %d has no scoring shot" % (L + 1))

func t_mega_speed() -> void:
	ok(roundi(Sim.speed({"style": 0, "power": 1.0, "mega": true}) * 3.6) == 1000)
	ok(fly(0, {"style": 0, "aim": 0.0, "power": 1.0, "u": 0.0, "v": 0.25, "mega": true}).result == "wall")

func t_mega_curve() -> void:
	var s := {"style": 1, "aim": 0.0, "power": 0.6, "u": 0.7, "v": 0.0}
	ok(end_x(S(s, {"insane": true})) < end_x(s) * 3.0)

func chaos_run(seed: int) -> Dictionary:
	var w := Sim.new_world(4, seed)
	Sim.kick(w, {"style": 1, "aim": 0.0, "power": 0.7, "u": 0.3, "v": -0.3, "chaos": true})
	return run(w)

func t_chaos_variety() -> void:
	var names := {}
	for s in range(1, 121):
		var w := chaos_run(s); names[w.chaos.name] = true; ok(w.result != null, "shot ended")
	ok(names.size() >= 15, "only %d different events" % names.size())
	ok(chaos_run(9).ball.x == chaos_run(9).ball.x)

func t_chaos_gust() -> void:
	var plain := Sim.new_world(0, 3); var gust := Sim.new_world(0, 3)
	var shot := {"style": 0, "aim": 0.0, "power": 0.6, "u": 0.0, "v": -0.3}
	Sim.kick(plain, shot); Sim.kick(gust, shot)
	gust.chaos = {"name": "GUST", "kind": "push", "ax": 6.0, "ay": 0.0, "az": 0.0, "dur": 1.0, "t0": 0.2, "done": false, "osc": 0.0, "wall": null, "keeper": null}
	for i in 480: Sim.step(plain, 1.0 / 240.0); Sim.step(gust, 1.0 / 240.0)
	ok(gust.ball.x > plain.ball.x + 0.3, "gust moved it %.2f m" % (gust.ball.x - plain.ball.x))

func t_spot() -> void:
	var w := Sim.new_world(0, 1, {"dist": 35.0, "ang": 30.0})
	ok(absf(Sim._hyp2(w.ball.x, w.ball.z) - 35.0) < 1e-9 and w.ball.x > 0.0)

func t_power_over_wall() -> void:
	var over := 0
	for v in frange(-1.0, -0.4, 0.1):
		for power in [0.6, 0.8, 1.0]:
			for aim in [-0.25, 0.25]:
				var w := Sim.new_world(6, 1); w.keeper.z = 50.0 # keeper out of the way: testing the flight only
				Sim.kick(w, {"style": 0, "aim": aim, "power": power, "u": 0.0, "v": v})
				var at_wall := 0.0; var i := 0
				while i < 240 * 6 and w.result == null:
					Sim.step(w, 1.0 / 240.0); i += 1
					if at_wall == 0.0 and w.ball.z > w.wall[0].z: at_wall = w.ball.y
				if w.result == "goal" and at_wall > 2.0: over += 1
	ok(over >= 3, "only %d power shots went over the wall and in" % over)

func t_stars() -> void:
	var w := func(result, ev := {}, st := {}): return {"result": result, "ev": ev, "st": st}
	ok(Sim.stars(w.call("save"), true) == 0)
	ok(Sim.stars(w.call("goal"), false) == 1)
	ok(Sim.stars(w.call("goal", {"target": true}), false) == 1)
	ok(Sim.stars(w.call("goal"), true) == 2)
	for c in [[{"target": true}, {}], [{"post": 1}, {}], [{}, {"late": true}], [{}, {"knuckle": true}]]:
		ok(Sim.stars(w.call("goal", c[0], c[1]), true) == 3)

func t_multiplier() -> void:
	ok([0, 1, 2, 4, 9].map(Sim.multiplier) == [1, 2, 3, 5, 5])
	var gap := func(x, y): return Sim.miss_by({"ev": {"out": {"x": x, "y": y}}})
	ok(near(gap.call(Sim.HW + 0.3, 1.0), 0.3 - Sim.R - Sim.PR))
	ok(near(gap.call(0.0, Sim.GH + 0.5), 0.5 - Sim.R - Sim.PR))
	ok(Sim.miss_by({"ev": {}}) == null)

func t_xp() -> void:
	ok(Sim.xp_for(2, 1, 25, true) == 10 * Sim.xp_for(2, 1, 25), "CHAOS mode pays 10x XP")
	ok([0, 79, 80, 450, 1999, 2000, 99999].map(Sim.rank_of) == [0, 0, 1, 3, 5, 6, 6])
	ok(Sim.xp_for(3, 0, 18) > Sim.xp_for(1, 0, 18))
	ok(Sim.xp_for(1, 4, 18) > Sim.xp_for(1, 0, 18))
	ok(Sim.xp_for(1, 0, 30) > Sim.xp_for(1, 0, 18))

func t_perks() -> void:
	var s := {"style": 1, "power": 1.0}
	ok(absf(Sim.speed(S(s, {"pw": 0.1})) - Sim.speed(s) - 0.1 * Sim.STYLES[1].vMax) < 1e-9)
	var c := {"style": 1, "aim": 0.0, "power": 0.6, "u": 0.7, "v": 0.0}
	ok(end_x(S(c, {"cv": 0.2})) < end_x(c) - 0.3)

func t_keeper_corners() -> void:
	var far_s := 0; var far_n := 0; var near_s := 0; var near_n := 0; var seed := 1
	for L in [2, 8]:
		for st in 4:
			for a in frange(-1.0, 1.001, 0.2):
				for p in [0.4, 0.7, 1.0]:
					for v in [-0.8, -0.4, 0.0]:
						var shot := {"style": st, "aim": a, "power": p, "u": 0.6 * Sim.sgn(a), "v": v}; var sd := seed; seed += 1
						var free := Sim.new_world(L, sd); free.keeper.z = 50.0; Sim.kick(free, shot); run(free)
						if free.result != "goal": continue # only shots that were going in
						var w := fly(L, shot, sd); var dx := absf(free.ev.goal.x - w.keeper.px)
						if dx > 2.4:
							far_n += 1
							if w.result != "goal": far_s += 1
						elif dx < 1.2:
							near_n += 1
							if w.result != "goal": near_s += 1
	ok(far_n > 10 and float(far_s) / far_n < 0.35, "corner shots saved %d/%d" % [far_s, far_n])
	ok(near_n > 10 and float(near_s) / near_n > 0.5, "near shots saved %d/%d" % [near_s, near_n])

func t_hero_perks() -> void:
	var w := Sim.new_world(6, 1); var s := {"style": 0, "aim": 0.0, "power": 0.8, "u": 0.0, "v": -0.6}
	ok(Sim.preview(w, S(s, {"tp": 0.35}), 20.0)[-1][1] < Sim.preview(w, s, 20.0)[-1][1] - 0.3)
	var x := func(kn):
		var v := Sim.new_world(6, 5)
		Sim.kick(v, {"style": 3, "aim": 0.0, "power": 1.0, "u": 0.0, "v": 0.0, "kn": kn})
		for i in 220: Sim.step(v, 1.0 / 240.0)
		return v.ball.x
	ok(absf(x.call(1.0) - x.call(0.0)) > 0.05)

func t_knuckle_dips() -> void:
	var kg := 0; var ko := 0; var cg := 0; var n := 0; var seed := 1
	for L in [0, 6]:
		for a in frange(-1.0, 1.001, 0.2):
			for p in [0.5, 0.8, 1.0]:
				for v in [-0.9, -0.5, 0.0]:
					var sd := seed; seed += 1
					var k := fly(L, {"style": 3, "aim": a, "power": p, "u": 0.0, "v": v}, sd)
					var c := fly(L, {"style": 1, "aim": a, "power": p, "u": 0.6 * Sim.sgn(a), "v": v}, sd)
					n += 1
					if k.result == "goal": kg += 1
					if k.result == "over": ko += 1
					if c.result == "goal": cg += 1
	ok(float(ko) / n < 0.25, "knuckleballs over the bar: %d/%d" % [ko, n])
	ok(kg >= cg * 0.6, "knuckle goals %d vs curve goals %d" % [kg, cg])

func t_replays() -> void:
	var play := func():
		var w := Sim.new_world(7, 12345, {"dist": 27.0, "ang": -12.0, "habit": 0.5})
		w.L.react = 0.5; w.L.read = 0.4
		Sim.kick(w, {"style": 2, "aim": -0.3, "power": 0.8, "u": 0.6, "v": -0.4, "cv": 0.2, "kn": 0.1})
		run(w, 240 * 6)
		return [w.result, w.ball.x, w.ball.y, w.ball.z, w.keeper.bx, w.keeper.by]
	ok(play.call() == play.call())

func t_keeper_angle() -> void:
	ok(absf(Sim.new_world(0, 1).keeper.x) < 1e-9) # central kick: dead centre
	ok(Sim.new_world(2, 1).keeper.x < 0.0) # ball on the right, wall covers the near post: he favours the left
	ok(Sim.new_world(4, 1).keeper.x > 0.0) # and the mirror case

func t_keeper_habit() -> void:
	ok(Sim.new_world(6, 1, {"habit": 1.0}).keeper.x > Sim.new_world(6, 1).keeper.x + 0.3)
	var base := 0; var learned := 0; var seed := 1
	for L in [3, 6]:
		for a in frange(0.1, 1.001, 0.1):
			for p in [0.5, 0.8]:
				for st in [0, 1, 3]:
					for v in [-0.8, -0.4]:
						var shot := {"style": st, "aim": a, "power": p, "u": 0.6 if st == 1 else 0.0, "v": v}; var sd := seed; seed += 1
						var a0 := Sim.new_world(L, sd); Sim.kick(a0, shot); run(a0)
						var a1 := Sim.new_world(L, sd, {"habit": 1.0}); Sim.kick(a1, shot); run(a1)
						if a0.ev.has("goal") and a0.ev.goal.x > 0.0: base += 1
						if a1.ev.has("goal") and a1.ev.goal.x > 0.0: learned += 1
	ok(learned < base, "right-side goals: fresh keeper %d, learned keeper %d" % [base, learned])

func pc_run(L: int, shot: Dictionary, name, until = null) -> Dictionary:
	var w := Sim.new_world(L, 2); Sim.kick(w, shot)
	if name != null: Sim.apply_chaos(w, Sim.chaos_named(name))
	var i := 0
	while i < 1440 and w.result == null and not (until != null and until.call(w)):
		Sim.step(w, 1.0 / 240.0); i += 1
	return w

func t_people_chaos() -> void:
	var at_wall := {"style": 0, "aim": 0.0, "power": 0.7, "u": 0.0, "v": -0.3}
	ok(pc_run(0, at_wall, null).ev.has("wall"), "normally blocked")
	var laces := pc_run(0, at_wall, "SHOELACES")
	ok(not laces.ev.has("wall"), "goes over a wall lying on the grass")
	ok(laces.wall.all(func(d): return d.y == 0.0) and laces.keeper.state == "down", "nobody jumps, keeper flat out")
	ok(not pc_run(0, at_wall, "ON STRIKE").ev.has("wall"), "no wall to hit")
	var right := {"style": 1, "aim": 0.6, "power": 0.7, "u": 0.0, "v": -0.5}
	var decided := func(w): return w.keeper.has("t0")
	var calm := pc_run(6, right, null, decided); var cat := pc_run(6, right, "CAT", decided)
	ok(Sim.sgn(calm.keeper.tx - calm.keeper.px) == -Sim.sgn(cat.keeper.tx - cat.keeper.px), "cat sends him the other way")
	ok(pc_run(6, right, "NAP").keeper.state == "ready")
	var g := Sim.new_world(6, 2); Sim.kick(g, right); Sim.apply_chaos(g, Sim.chaos_named("GIANT KEEPER")); Sim.step(g, 1.0 / 240.0)
	ok(near(g.keeper.by, 1.7 * 1.5), "giant keeper stands 1.5x tall")
	var spread := func(w):
		var m := 0.0
		for i in range(1, w.wall.size()): m = maxf(m, Sim._hyp2(w.wall[i].x - w.wall[i - 1].x, w.wall[i].z - w.wall[i - 1].z))
		return m
	var d0 := Sim.new_world(6, 2); var d1 := Sim.new_world(6, 2); Sim.kick(d1, right); Sim.apply_chaos(d1, Sim.chaos_named("DANCE"))
	ok(spread.call(d1) > spread.call(d0) + 0.3, "dancing opens gaps in the wall")

func goal_at(name, x: float):
	var w := Sim.new_world(0, 2); Sim.kick(w, {"style": 0, "aim": 0.0, "power": 0.5, "u": 0.0, "v": 0.0})
	if name != null: Sim.apply_chaos(w, Sim.chaos_named(name))
	w.L.react = 99.0; w.ball.merge({"x": x, "y": 1.0, "z": -1.0, "vx": 0.0, "vy": 0.0, "vz": 12.0, "sx": 0.0, "sy": 0.0, "sz": 0.0}, true); w.wob = null
	run(w, 960)
	return w.result

func act_run(L: int, s: int, name: String) -> Dictionary:
	var w := Sim.new_world(L, s)
	Sim.kick(w, {"style": 1, "aim": 0.1, "power": 0.7, "u": 0.3, "v": -0.3, "chaos": true, "chaosName": name})
	var log := []; var i := 0
	while i < 240 * 8 and w.result == null:
		Sim.step(w, 1.0 / 240.0); i += 1
		log.append([w.ft, Sim._hyp2(w.ball.x - w.start.x, w.ball.z - w.start.z)])
	return {"w": w, "log": log}

func t_goal_chaos() -> void:
	ok(goal_at(null, 4.5) != "goal"); ok(goal_at("BIG GOAL", 4.5) == "goal")
	ok(goal_at(null, 2.8) == "goal"); ok(goal_at("TINY GOAL", 2.8) != "goal")
	Sim.new_world(0, 1); ok(Sim.goal() == [3.66, 2.44], "the next shot gets a normal goal back")
	var j := act_run(4, 3, "JUGGLE")
	ok(j.log.filter(func(e): return e[0] < 1.55).all(func(e): return e[1] < 0.01), "keeps it on the spot while juggling")
	ok(j.w.tOff >= 1.6 and j.w.result != null, "then volleys it and the shot resolves")
	for L in 12:
		for s in range(1, 6):
			ok(act_run(L, s, "DRIBBLE").w.result == "goal", "dribbles it in on level %d" % L)
			ok(act_run(L, s, "CHEEKY CHIP").w.result == "goal", "chips it in on level %d" % L)
	var d: Dictionary = act_run(5, 1, "DRIBBLE").w
	ok(d.keeper.state == "down" and not d.ev.has("wall") and not d.ev.has("save"), "round the wall, keeper sold a dummy")

func t_daily() -> void:
	var a := Sim.daily(2026, 11, 25); var b := Sim.daily(2026, 11, 25); var c := Sim.daily(2026, 11, 26)
	ok(a == b, "the same date always gives the same kick")
	ok(Sim.daily(2026, 11, 24).no == 1 and a.no == 2 and c.no == 3 and Sim.daily(2027, 1, 1).no == 39, "numbering")
	ok(a.spot != c.spot, "the next day is a different kick")
	var shots := []
	for st in 4:
		for aim in frange(-1.0, 1.001, 0.1):
			for v in [-0.8, -0.4, 0.0]:
				for u in [-0.6, 0.0, 0.6]: shots.append({"style": st, "aim": aim, "power": 0.75, "u": u, "v": v})
	var day := Time.get_unix_time_from_datetime_dict({"year": 2026, "month": 11, "day": 25})
	for i in 30:
		var dt := Time.get_datetime_dict_from_unix_time(day + i * 86400)
		var d := Sim.daily(dt.year, dt.month, dt.day)
		ok(d.spot.dist >= 20 and d.spot.dist <= 32 and absf(d.spot.ang) <= 30 and d.spot.wallN >= 3 and d.spot.wallN <= 5, "sensible kick %d" % d.no)
		var scores := false
		for s in shots:
			var spot: Dictionary = d.spot.duplicate(); spot.habit = 0.0
			var w := Sim.new_world(d.n, d.seed, spot); Sim.kick(w, s)
			if run(w).result == "goal": scores = true; break
		ok(scores, "daily #%d can be scored" % d.no)
