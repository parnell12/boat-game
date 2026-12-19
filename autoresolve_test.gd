@tool
extends EditorScript
## Headless test harness for autoresolve_full.gd with the doctrine layers wired in.
##
## Run (PowerShell, using the _console exe):
##   & "C:\path\Godot_v4.x_win64_console.exe" --headless --path "C:\path\project" -s res://autoresolve_test.gd
## (Open the project in the editor once first so global class names are registered.)
##
## 1. Unit checks: ShipDoctrine / FleetDoctrine called directly with hand-built inputs (no sim needed).
## 2. A verbose battle: Alpha (everything on) vs Bravo (baseline), printed every VERBOSE_EVERY ticks.
## 3. A/B matrix: RUNS_PER_CONFIG battles per config. Alpha gets the config under test, Bravo is always
##    the baseline, so "baseline vs baseline" doubles as the symmetry check.
##
## Numbers that matter per config:
##   guns bearing  share of guns whose arc covered the nearest enemy while one was in range
##   hit rate      shells that hit / shells that were fired and resolved
##   damage        total damage dealt (guns + torpedoes)
## "Guns bearing" can go up while hit rate goes down if the sim's roll dispersion punishes broadside
## fire, which is exactly what the "accuracy-weighted" config exists to check.
##
## Ship stats are placeholders; swap in real numbers or build fleets via make_sim_fleet.

const AR_PATH := "res://autoresolver.gd"
const MAX_TICKS := 1800
const VERBOSE_EVERY := 120
const RUNS_PER_CONFIG := 20
const START_HALF_SEPARATION := 15000.0   # each fleet starts this far from the origin

# Firing arcs in degrees from the bow. min > max means the arc wraps through 180.
const FORE := [-135.0, 135.0]    # forward turret: cannot fire astern
const AFT := [45.0, -45.0]       # aft turret: cannot fire ahead
const DD_FORE := [-120.0, 120.0]
const DD_AFT := [60.0, -60.0]

const PRESETS := {
	"BB": {"speed": 15.0, "size": 220, "hp": 1200, "armour": 8.0, "gun_range": 16000.0, "dmg": 120.0, "ap": 8.0, "reload": 25.0, "arcs": [FORE, FORE, AFT], "torp": false},
	"CA": {"speed": 18.0, "size": 190, "hp": 700, "armour": 5.0, "gun_range": 13000.0, "dmg": 70.0, "ap": 5.0, "reload": 15.0, "arcs": [FORE, FORE, AFT], "torp": false},
	"CL": {"speed": 20.0, "size": 160, "hp": 400, "armour": 3.0, "gun_range": 10000.0, "dmg": 35.0, "ap": 3.0, "reload": 8.0, "arcs": [FORE, FORE, AFT], "torp": true},
	"DD": {"speed": 22.0, "size": 110, "hp": 150, "armour": 1.0, "gun_range": 7000.0, "dmg": 18.0, "ap": 1.0, "reload": 6.0, "arcs": [DD_FORE, DD_AFT], "torp": true},
}
const FLEET_COMPOSITION := ["BB", "CA", "CL", "DD", "DD", "DD"]

const BASELINE := {"ship": {"broadside_enabled": false, "break_off_hp": 0.0}, "fleet": {"battle_line_enabled": false, "break_off_hp": 0.0}}
const SHIP_ONLY := {"ship": {}, "fleet": {"battle_line_enabled": false}}
const FULL := {"ship": {}, "fleet": {}}

var AR
var _checks_failed := 0


func _run() -> void:
	AR = load(AR_PATH)
	if AR == null:
		push_error("Could not load %s" % AR_PATH)
		return

	_unit_checks()

	print("\n=== verbose run: Alpha everything on vs Bravo baseline (seed 1) ===")
	print("result: ", go(1, true, FULL, BASELINE))

	for entry in _configs():
		_report(entry[0], entry[1], entry[2])


func _configs() -> Array:
	var accuracy := {
		"ship": {
			"aspect_roll_error_deg": AR.SHIP_ROLL_ERROR_DEG,
			"aspect_pitch_error_deg": AR.SHIP_PITCH_ERROR_DEG,
			"beam_bias": 0.0,
		},
		"fleet": {},
	}
	return [
		["baseline vs baseline (symmetry check)", BASELINE, BASELINE],
		["Alpha: ship-level broadside vs baseline", SHIP_ONLY, BASELINE],
		["Alpha: broadside + battle line + break-off vs baseline", FULL, BASELINE],
		["Alpha: same, aspect weighted by expected accuracy vs baseline", accuracy, BASELINE],
	]


# =============================================================================
# Unit checks (no simulation)
# =============================================================================
func _check(label: String, ok: bool, detail: String = "") -> void:
	if not ok:
		_checks_failed += 1
	print("  [%s] %s %s" % ["PASS" if ok else "FAIL", label, detail])


func _view(hp: float, contacts: Array, extra: Dictionary = {}) -> Dictionary:
	var me := DoctrineSchema.make_self_state({
		"pos": Vector2.ZERO, "heading": Vector2.RIGHT, "max_speed": 20.0, "length": 100.0,
		"hp_frac": hp, "gun_range": 10000.0,
		"gun_arcs": [{"min": deg_to_rad(-135.0), "max": deg_to_rad(135.0), "weight": 2.0},
			{"min": deg_to_rad(45.0), "max": deg_to_rad(-45.0), "weight": 1.0}],
	})
	var v := DoctrineSchema.make_view(me, 0.0, {})
	v["contacts"] = contacts
	for k in extra.keys():
		v[k] = extra[k]
	return v


func _unit_checks() -> void:
	print("=== unit checks ===")
	var enemy := [{"ref": null, "pos": Vector2(5000, 0), "assumed_class": "BB"}]

	var strike := DoctrineSchema.directive(DoctrineSchema.ROLE_STRIKE, {"anchor_pos": Vector2(5000, 0)})
	var a := ShipDoctrine.decide(strike, _view(1.0, enemy))
	_check("healthy striker with enemy in range engages", a.behaviour == "engage", "(%s)" % a.reason)
	var rel_ok: bool = absf(absf(a.direction.angle()) - PI * 0.5) < deg_to_rad(65.0)
	_check("...on a course roughly across the bearing, not at the enemy", rel_ok, "(dir %s)" % a.direction)

	a = ShipDoctrine.decide(strike, _view(0.2, enemy))
	_check("badly damaged striker breaks off", a.behaviour == "break_off", "(%s)" % a.reason)
	_check("...directly away from the enemy", a.direction.x < -0.9, "(dir %s)" % a.direction)

	a = ShipDoctrine.decide(strike, _view(0.2, []))
	_check("damaged but nothing near: carries on", a.behaviour == "follow")

	var stand_fast := DoctrineSchema.directive(DoctrineSchema.ROLE_STRIKE, {"autonomy": 0.0})
	a = ShipDoctrine.decide(stand_fast, _view(0.2, enemy))
	_check("autonomy 0 stands fast instead of breaking off", a.behaviour != "break_off")

	# Escort on station with an enemy in range.
	var anchor := {"pos": Vector2.ZERO, "vel": Vector2.ZERO, "speed": 0.0, "heading": Vector2.RIGHT}
	var escort := DoctrineSchema.directive(DoctrineSchema.ROLE_ESCORT, {
		"offset": Vector2(0, 500), "leash": 600.0, "autonomy": 0.9})
	var v := _view(1.0, [{"ref": null, "pos": Vector2(4000, 500), "assumed_class": "CA"}], {"anchor": anchor})
	v["self"]["pos"] = Vector2(0, 500)   # exactly on station
	a = ShipDoctrine.decide(escort, v)
	_check("high-autonomy escort on station takes the opportunity", a.behaviour == "engage", "(score %.2f)" % a.score)

	escort["autonomy"] = 0.3
	v = _view(1.0, [{"ref": null, "pos": Vector2(4000, 500), "assumed_class": "CA"}], {"anchor": anchor})
	v["self"]["pos"] = Vector2(0, 500)
	a = ShipDoctrine.decide(escort, v)
	_check("low-autonomy escort ignores it", a.behaviour == "follow")

	escort["autonomy"] = 0.5
	v = _view(1.0, [{"ref": null, "pos": Vector2(4000, 0), "assumed_class": "CA"}], {"anchor": anchor})
	v["self"]["pos"] = Vector2(0, 0)   # 500 m off station with a 600 m leash
	a = ShipDoctrine.decide(escort, v)
	_check("escort far off station is pulled back by the leash", a.behaviour == "follow", "(score %.2f)" % a.score)

	# Fleet layer.
	var units := [
		{"ref": "a", "pos": Vector2(0, 0), "ship_class": "DD", "uid": "a", "hp_frac": 1.0},
		{"ref": "b", "pos": Vector2(0, 200), "ship_class": "DD", "uid": "b", "hp_frac": 0.1},
	]
	var plan := FleetDoctrine.plan(FleetDoctrine.OBJ_DESTROY, {}, units, enemy)
	var by_ref := {}
	for e in plan:
		by_ref[e.ref] = e.directive
	_check("healthy unit gets an attack job", by_ref["a"].role == "strike")
	_check("damaged unit withdraws away from the enemy",
		by_ref["b"].role == "run" and by_ref["b"].intent == "withdraw" and by_ref["b"].direction.x < 0.0)

	var capitals := []
	for i in 3:
		capitals.append({"ref": "c%d" % i, "pos": Vector2(0, 300.0 * i), "ship_class": "CA",
			"uid": "c%d" % i, "gun_range": 10000.0, "hp_frac": 1.0})
	plan = FleetDoctrine.plan(FleetDoctrine.OBJ_DESTROY, {}, capitals,
		[{"ref": null, "pos": Vector2(12000, 300), "assumed_class": "BB"}])
	var roles := []
	for e in plan:
		roles.append(e.directive.intent)
	roles.sort()
	_check("capitals in range of the enemy form a battle line (1 lead + 2 followers)",
		roles == ["battle_line", "battle_line", "battle_line_lead"], "(%s)" % str(roles))
	print("  %s" % ("all checks passed" if _checks_failed == 0 else "%d CHECK(S) FAILED" % _checks_failed))


# =============================================================================
# Battles
# =============================================================================
func _report(label: String, alpha_cfg: Dictionary, bravo_cfg: Dictionary) -> void:
	var wins := {0: 0, 1: 0, -1: 0}
	var ticks := 0
	var launches := [0, 0]
	var hits := [0, 0]
	var damage := [0, 0]
	var bearing := [[0, 0], [0, 0]]   # per team: [guns able to bear, guns in range]
	var reports := {}
	for i in RUNS_PER_CONFIG:
		var r := go(1000 + i, false, alpha_cfg, bravo_cfg)
		wins[r.winner] += 1
		ticks += r.ticks
		for t in 2:
			launches[t] += r.launches[t]
			hits[t] += r.hits[t]
			damage[t] += r.damage[t]
			bearing[t][0] += r.bearing[t][0]
			bearing[t][1] += r.bearing[t][1]
		for k in r.reports.keys():
			reports[k] = reports.get(k, 0) + r.reports[k]
	var pct_bearing := func(t: int) -> float:
		return 100.0 * float(bearing[t][0]) / float(maxi(bearing[t][1], 1))
	var pct_hits := func(t: int) -> float:
		return 100.0 * float(hits[t]) / float(maxi(launches[t], 1))
	print("\n--- %s ---" % label)
	print("  Alpha wins=%d  Bravo wins=%d  no winner=%d  avg ticks=%.0f" % [
		wins[0], wins[1], wins[-1], float(ticks) / float(RUNS_PER_CONFIG)])
	print("  guns bearing   Alpha=%.0f%%  Bravo=%.0f%%" % [pct_bearing.call(0), pct_bearing.call(1)])
	print("  shells fired   Alpha=%d  Bravo=%d   hit rate  Alpha=%.1f%%  Bravo=%.1f%%" % [
		launches[0], launches[1], pct_hits.call(0), pct_hits.call(1)])
	print("  damage dealt   Alpha=%d  Bravo=%d" % [damage[0], damage[1]])
	print("  upward reports (both sides): %s" % str(reports))


func go(seed_value: int, verbose: bool, alpha_cfg: Dictionary, bravo_cfg: Dictionary) -> Dictionary:
	var ar = AR.new()
	ar.RNG.seed = seed_value
	ar.doctrine.seconds_per_tick = ar.DEFAULT_TICK_SECONDS
	ar.doctrine.team_ship_params = {0: alpha_cfg.ship, 1: bravo_cfg.ship}
	ar.doctrine.team_fleet_params = {0: alpha_cfg.fleet, 1: bravo_cfg.fleet}
	var fleets := [
		_make_fleet(ar, "Alpha", 0, Vector2(-START_HALF_SEPARATION, 0), Vector2.RIGHT),
		_make_fleet(ar, "Bravo", 1, Vector2(START_HALF_SEPARATION, 0), Vector2.LEFT),
	]

	var battle_log: Array = []
	var shells: Array = []
	var torpedoes: Array = []
	var next_id: Array = [1]
	var ticks_run := 0
	var launches := [0, 0]
	var hits := [0, 0]
	var damage := [0, 0]
	var bearing := [[0, 0], [0, 0]]

	for tick in MAX_TICKS:
		var events: Array = []
		var res: Array = ar.resolve_tick(tick, fleets, battle_log, events, shells, torpedoes, next_id)
		torpedoes = res[0]
		shells = res[1]
		ticks_run = tick + 1
		for e in events:
			if not e.has("source_id"):
				continue
			var team: int = 0 if String(e.source_id).begins_with("Alpha") else 1
			if e.type == "gun_launch":
				launches[team] += 1
			elif e.type == "gun_hit":
				hits[team] += 1
				damage[team] += int(e.damage)
			elif e.type == "torp_hit":
				damage[team] += int(e.damage)
		_accumulate_bearing(ar, fleets, bearing)
		if verbose and tick % VERBOSE_EVERY == 0:
			_print_state(tick, fleets)
		if ar.teams_remaining(fleets).size() <= 1:
			break

	var remaining: PackedInt32Array = ar.teams_remaining(fleets)
	var report_counts := {}
	for r in ar.doctrine.report_log:
		report_counts[r.report.type] = report_counts.get(r.report.type, 0) + 1
	var result := {
		"winner": remaining[0] if remaining.size() == 1 else -1,
		"ticks": ticks_run,
		"alive": [fleets[0].alive_ships().size(), fleets[1].alive_ships().size()],
		"launches": launches,
		"hits": hits,
		"damage": damage,
		"bearing": bearing,
		"reports": report_counts,
	}
	if verbose:
		_print_state(ticks_run - 1, fleets)
	ar.free()
	return result


## For every ship with an enemy inside its gun range: how many of its guns can bear on the nearest one.
func _accumulate_bearing(ar, fleets: Array, acc: Array) -> void:
	for fi in fleets.size():
		var enemy = fleets[1 - fi]
		for s in fleets[fi].alive_ships():
			var nearest = null
			var nearest_d := INF
			for e in enemy.alive_ships():
				var d: float = s.position.distance_to(e.position)
				if d < nearest_d:
					nearest_d = d
					nearest = e
			if nearest == null or nearest_d > s.engagement_range:
				continue
			for g in s.guns:
				acc[fi][1] += 1
				if ar.can_gun_fire_at(s, g, nearest.position):
					acc[fi][0] += 1


func _make_fleet(ar, fleet_name: String, team: int, center: Vector2, heading: Vector2):
	var f = AR.Sim_Fleet.new()
	f.name = fleet_name
	f.team_id = team
	f.formation_center = center
	f.formation_heading = heading
	for i in FLEET_COMPOSITION.size():
		var cls: String = FLEET_COMPOSITION[i]
		f.ships.append(_make_ship("%s_%s%d" % [fleet_name, cls, i], cls))
	ar.assign_formation_slots(f)
	# Spawn in formation, same as make_sim_fleet.
	for s in f.ships:
		s.position = s.formation_slot
		s.prev_position = s.position
		s.heading = heading
		s.position_samples.clear()
		s.record_sample(0.0)
	return f


func _make_ship(ship_id: String, cls: String):
	var spec: Dictionary = PRESETS[cls]
	var s = AR.Sim_Ship.new()
	s.id = ship_id
	s.type = cls
	s.speed = spec.speed
	s.size = spec.size
	s.hp = spec.hp
	s.max_hp = spec.hp
	s.armour = spec.armour
	s.engagement_range = spec.gun_range
	for arc in spec.arcs:
		var g = AR.Weapon.new()
		g.name = "%s gun" % cls
		g.weapon_range = spec.gun_range
		g.damage = spec.dmg
		g.ap = spec.ap
		g.accuracy = 0.5
		g.reload_time = spec.reload
		g.min_yaw = deg_to_rad(arc[0])
		g.max_yaw = deg_to_rad(arc[1])
		g.has_arc_limit = true
		s.guns.append(g)
	if spec.torp:
		var t = AR.Weapon.new()
		t.name = "torpedo"
		t.weapon_range = 9000.0
		t.damage = 200.0
		t.ap = 5.0
		t.accuracy = 1.0
		t.torpedo_speed = 20.0
		s.torpedoes.append(t)
		s.torpedo_range = 9000.0
	s.value = s.max_hp * 0.01 + s.guns.size() * 2.0
	return s


func _print_state(tick: int, fleets: Array) -> void:
	var line := "t=%4d" % tick
	for f in fleets:
		var alive: Array = f.alive_ships()
		var c := Vector2.ZERO
		for s in alive:
			c += s.position
		if alive.size() > 0:
			c /= float(alive.size())
		line += " | %s alive=%d centre=(%.0f, %.0f)" % [f.name, alive.size(), c.x, c.y]
	print(line)
	for f in fleets:
		for s in f.alive_ships():
			print("    %-14s hp=%4d %-3s role=%-7s intent=%-17s behaviour=%-9s guns=%3.0f%%" % [
				s.id, s.hp, s.type,
				s.directive.get("role", "-"), s.directive.get("intent", "-"),
				s.mind.get("last_behaviour", "-"),
				100.0 * float(s.mind.get("firepower_fraction", 0.0))])
