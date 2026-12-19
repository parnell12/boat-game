class_name FleetDoctrine
extends RefCounted
## Fleet-level planning. Pure functions over plain dictionaries: no nodes, no scene tree, no RNG.
## Output is a list of directives (see DoctrineSchema) that ShipDoctrine then carries out.
## The same code feeds the tactical admiral (live Ship nodes) and the autoresolver (Sim_Ships).
##
## INPUTS
##   units     [{ref, pos, vel, ship_class, fuel, max_speed, length, can_order}]   our ships
##   contacts  [{ref, pos, assumed_class}]                                         what we believe about the enemy
##   data      objective data (see each objective below)
##   params    overrides for DEFAULT_PARAMS
## OUTPUT
##   [{ref: <unit ref>, directive: Dictionary}]   one entry per ship that was given a job
##
## The planner is deterministic: same inputs, same plan. That keeps the autoresolver seedable and
## stops ships being reshuffled every reassessment.

const OBJ_DESTROY := "destroy_all"   # data: expected_positions [Vector2], search_center (optional)
const OBJ_ESCORT := "escort_run"     # data: escort {ref, pos}, escort_count (default 2)
const OBJ_ESCAPE := "escape"         # data: escape_direction Vector2
const OBJ_HOLD := "hold_area"        # data: center Vector2, radius float
const OBJ_DEFENSIVE := "defensive"   # data: expected_positions (optional). Fallback for unknown objectives.

## Distances share one unit (metres in tactical mode). Use scale_params() to retune for another scale.
const DEFAULT_PARAMS := {
	"escort_standoff": 600.0,        # escort ring radius around the escorted ship
	"max_chase": 2000.0,             # contacts further than this get far_penalty
	"low_fuel": 0.25,                # units below this fuel get fuel_penalty
	"torpedo_targets": ["BB", "CV", "CA"],
	"torpedo_classes": ["DD", "CL"],
	"light_classes": ["DD", "CL", "PT"],
	"class_penalty_unit": 100.0,     # one "priority point" of class unsuitability, in distance units
	"contact_load_penalty": 400.0,   # per ship already sent at the same contact (spreads attackers out)
	"fuel_penalty": 1000.0,
	"far_penalty": 2000.0,
	"hold_radius": 800.0,
	"ring_points": 8,
	"line_spacing": 250.0,
	"line_depth": 200.0,
	"escape_leader_fraction": 0.4,
	"default_escort_count": 2,
	# battle line (fleet-level broadside)
	"battle_line_enabled": true,
	"battle_line_classes": ["BB", "BC", "CA"],
	"deploy_range_fraction": 1.25,   # form the line within this multiple of the line's average gun range
	"line_column_spacing": 450.0,
	"break_off_hp": 0.3,             # units below this hp fraction withdraw instead of fighting
}

## Keys of DEFAULT_PARAMS that are distances (what scale_params multiplies).
const DISTANCE_KEYS := [
	"escort_standoff", "max_chase", "class_penalty_unit", "contact_load_penalty",
	"fuel_penalty", "far_penalty", "hold_radius", "line_spacing", "line_depth",
	"line_column_spacing",
]


static func plan(objective: String, data: Dictionary, units: Array, contacts: Array, params: Dictionary = {}) -> Array:
	var p: Dictionary = DEFAULT_PARAMS.duplicate()
	p.merge(params, true)

	var avail: Array = []
	for u in units:
		if u.get("can_order", true):
			avail.append(u)
	if avail.is_empty():
		return []

	var live: Array = []
	for c in contacts:
		if c.get("pos") != null:
			live.append(c)

	# Badly damaged ships withdraw instead of being handed an attack job. Not applied when the objective
	# is already to escape, or when nothing is in contact.
	var healthy: Array = avail
	var hurt: Array = []
	if not live.is_empty() and objective != OBJ_ESCAPE:
		healthy = []
		for u in avail:
			if u.get("hp_frac", 1.0) < p.break_off_hp:
				hurt.append(u)
			else:
				healthy.append(u)

	var out: Array = []
	if not healthy.is_empty():
		out = _plan_objective(objective, data, healthy, live, p)
	out.append_array(_plan_withdraw(hurt, live, data, p))
	return out


static func _plan_objective(objective: String, data: Dictionary, units: Array, live: Array, p: Dictionary) -> Array:
	if objective == OBJ_DESTROY:
		return _plan_destroy(data, units, live, p)
	elif objective == OBJ_ESCORT:
		return _plan_escort(data, units, live, p)
	elif objective == OBJ_ESCAPE:
		return _plan_escape(data, units, p)
	elif objective == OBJ_HOLD:
		return _plan_hold(data, units, p)
	return _plan_defensive(data, units, live, p)


## Damaged ships run directly away from the enemy, or along data.withdraw_direction (e.g. toward home).
static func _plan_withdraw(hurt: Array, contacts: Array, data: Dictionary, p: Dictionary) -> Array:
	var out: Array = []
	if hurt.is_empty():
		return out
	var contact_positions: Array = contacts.map(func(c): return c.pos)
	var centre := _centroid(contact_positions)
	var fixed = data.get("withdraw_direction")
	for u in hurt:
		var dir: Vector2 = u.pos - centre
		if fixed != null:
			dir = fixed
		if dir.length_squared() < 1.0:
			dir = Vector2.RIGHT
		out.append(_entry(u, DoctrineSchema.directive(DoctrineSchema.ROLE_RUN, {
			"direction": dir.normalized(),
			"speed_mode": DoctrineSchema.SPEED_FLANK,
			"roe": DoctrineSchema.ROE_RETURN,
			"intent": "withdraw",
		})))
	return out


## Multiply the named distance keys of a params dictionary by `scale` (returns a copy).
static func scale_params(base: Dictionary, scale: float, keys: Array) -> Dictionary:
	var out: Dictionary = base.duplicate()
	for k in keys:
		if out.has(k):
			out[k] = out[k] * scale
	return out


# =============================================================================
# destroy_all: attack what we can see, otherwise search
# =============================================================================
static func _plan_destroy(data: Dictionary, units: Array, contacts: Array, p: Dictionary) -> Array:
	if contacts.is_empty():
		return _plan_search(data, units, p)

	# Units closest to any contact choose first, so the allocation is stable between calls.
	var line := _plan_battle_line(units, contacts, p)
	var line_refs: Array = line.get("refs", [])
	var ranked: Array = []
	for u in units:
		if u.ref in line_refs:
			continue
		var nearest := INF
		for c in contacts:
			nearest = minf(nearest, u.pos.distance_to(c.pos))
		ranked.append({"u": u, "d": nearest})
	ranked.sort_custom(func(a, b): return a.d < b.d)

	var sent_count := {}     # contact index -> ships already sent at it
	var out: Array = line.get("entries", []).duplicate()
	for r in ranked:
		var u: Dictionary = r.u
		var best_i := 0
		var best_score := INF
		for i in contacts.size():
			var dist: float = u.pos.distance_to(contacts[i].pos)
			var s: float = dist \
				+ _class_penalty(u.ship_class, "intercept", p) \
				+ _fuel_penalty(u, p) \
				+ float(sent_count.get(i, 0)) * p.contact_load_penalty
			if dist > p.max_chase:
				s += p.far_penalty
			if s < best_score:
				best_score = s
				best_i = i
		sent_count[best_i] = sent_count.get(best_i, 0) + 1
		out.append(_strike_entry(u, contacts[best_i], p))
	return out


static func _strike_entry(u: Dictionary, c: Dictionary, p: Dictionary) -> Dictionary:
	var is_light: bool = u.ship_class in p.light_classes
	var torpedo_run: bool = (u.ship_class in p.torpedo_classes) and (c.get("assumed_class", "") in p.torpedo_targets)
	return _entry(u, DoctrineSchema.directive(DoctrineSchema.ROLE_STRIKE, {
		"anchor_pos": c.pos,
		"target_ref": c.get("ref"),
		"leash": p.max_chase,
		"speed_mode": DoctrineSchema.SPEED_FLANK if is_light else DoctrineSchema.SPEED_CRUISE,
		"intent": "torpedo_run" if torpedo_run else "intercept",
	}))


## The fleet half of "present the broadside". Once the capital ships are near gun range they form a
## column astern of a lead ship: a column on a course parallel to the enemy is the formation in which
## every ship is beam-on at once. The fleet decides the formation and the leader's target; the
## leader's own ShipDoctrine (engage_broadside) decides the actual course, and the followers hold
## station on the leader, so they turn with it. Lighter ships are left to attack individually.
## Returns {} (no line) or {"entries": [...], "refs": [the unit refs it directed]}.
static func _plan_battle_line(units: Array, contacts: Array, p: Dictionary) -> Dictionary:
	if not p.battle_line_enabled or contacts.is_empty():
		return {}
	var members: Array = []
	var range_sum := 0.0
	for u in units:
		var gr: float = u.get("gun_range", 0.0)
		if gr > 0.0 and u.ship_class in p.battle_line_classes:
			members.append(u)
			range_sum += gr
	if members.size() < 2:
		return {}

	var positions: Array = members.map(func(m): return m.pos)
	var centre := _centroid(positions)
	var primary: Dictionary = contacts[0]
	var nearest := INF
	for c in contacts:
		var dd: float = centre.distance_to(c.pos)
		if dd < nearest:
			nearest = dd
			primary = c
	if nearest > (range_sum / float(members.size())) * p.deploy_range_fraction:
		return {}

	# Stable order: biggest ship leads; ties broken by uid so the leader doesn't flip between plans.
	var keyed: Array = []
	for m in members:
		keyed.append({"u": m, "k": "%d|%s" % [_size_rank(m.ship_class), str(m.get("uid", ""))]})
	keyed.sort_custom(func(a, b): return a.k < b.k)

	var entries: Array = []
	var refs: Array = []
	var leader: Dictionary = keyed[0].u
	entries.append(_entry(leader, DoctrineSchema.directive(DoctrineSchema.ROLE_STRIKE, {
		"anchor_pos": primary.pos,
		"target_ref": primary.get("ref"),
		"leash": p.max_chase,
		"speed_mode": DoctrineSchema.SPEED_CRUISE,
		"intent": "battle_line_lead",
	})))
	refs.append(leader.ref)
	for i in range(1, keyed.size()):
		var f: Dictionary = keyed[i].u
		entries.append(_entry(f, DoctrineSchema.directive(DoctrineSchema.ROLE_ESCORT, {
			"anchor_ref": leader.ref,
			"anchor_pos": leader.pos,
			"offset": Vector2(-float(i) * p.line_column_spacing, 0.0),
			"leash": p.line_column_spacing,
			"speed_mode": DoctrineSchema.SPEED_MATCH,
			"autonomy": 0.3,   # below the opportunity threshold (stay in the column) but above 0 (may still break off)
			"intent": "battle_line",
		})))
		refs.append(f.ref)
	return {"entries": entries, "refs": refs}


## No contacts: light ships scout the expected enemy positions (nearest scout to each position),
## everyone else advances on the centroid of those positions.
static func _plan_search(data: Dictionary, units: Array, p: Dictionary) -> Array:
	var expected: Array = data.get("expected_positions", []).duplicate()
	if expected.is_empty() and data.get("search_center") != null:
		expected.append(data["search_center"])
	if expected.is_empty():
		return _idle_all(units)

	var scouts: Array = units.filter(func(u): return u.ship_class in p.light_classes)
	if scouts.is_empty():
		scouts = units.duplicate()

	var out: Array = []
	var taken_refs: Array = []
	var remaining: Array = scouts.duplicate()
	for target_pos in expected:
		if remaining.is_empty():
			break
		var best_i := 0
		var best_d := INF
		for i in remaining.size():
			var dd: float = remaining[i].pos.distance_to(target_pos)
			if dd < best_d:
				best_d = dd
				best_i = i
		var u: Dictionary = remaining[best_i]
		remaining.remove_at(best_i)
		taken_refs.append(u.ref)
		out.append(_entry(u, DoctrineSchema.directive(DoctrineSchema.ROLE_SCOUT, {
			"anchor_pos": target_pos,
			"speed_mode": DoctrineSchema.SPEED_FLANK,
			"intent": "search",
		})))

	var centroid := _centroid(expected)
	for u in units:
		if u.ref in taken_refs:
			continue
		out.append(_entry(u, DoctrineSchema.directive(DoctrineSchema.ROLE_MOVE, {
			"anchor_pos": centroid,
			"speed_mode": DoctrineSchema.SPEED_CRUISE,
			"intent": "advance",
		})))
	return out


# =============================================================================
# escort_run: nearest suitable ships ring the target, the rest screen ahead of it
# =============================================================================
static func _plan_escort(data: Dictionary, units: Array, contacts: Array, p: Dictionary) -> Array:
	var esc: Dictionary = data.get("escort", {})
	var ref = esc.get("ref")
	if ref == null or not is_instance_valid(ref):
		return _plan_defensive(data, units, contacts, p)
	var target_pos: Vector2 = esc.get("pos", Vector2.ZERO)

	var cands: Array = []
	for u in units:
		var s: float = u.pos.distance_to(target_pos) \
			+ _class_penalty(u.ship_class, "escort", p) \
			+ _fuel_penalty(u, p)
		cands.append({"u": u, "s": s})
	cands.sort_custom(func(a, b): return a.s < b.s)

	var want: int = mini(int(data.get("escort_count", p.default_escort_count)), cands.size())
	var out: Array = []

	# Close escorts: evenly spaced ring. Offsets are in the escorted ship's frame (x = ahead of it).
	for i in want:
		var angle: float = TAU * float(i) / float(want) + PI / float(maxi(want, 1))
		out.append(_entry(cands[i].u, DoctrineSchema.directive(DoctrineSchema.ROLE_ESCORT, {
			"anchor_ref": ref,
			"anchor_pos": target_pos,
			"offset": Vector2.from_angle(angle) * p.escort_standoff,
			"leash": p.escort_standoff * 0.5,
			"speed_mode": DoctrineSchema.SPEED_MATCH,
			"intent": "escort",
		})))

	# Screen: the rest fan out in an arc ahead at twice the standoff.
	var screen_count: int = cands.size() - want
	for j in screen_count:
		var t: float = 0.5 if screen_count == 1 else float(j) / float(screen_count - 1)
		var angle2: float = lerpf(-PI * 0.45, PI * 0.45, t)
		out.append(_entry(cands[want + j].u, DoctrineSchema.directive(DoctrineSchema.ROLE_ESCORT, {
			"anchor_ref": ref,
			"anchor_pos": target_pos,
			"offset": Vector2.from_angle(angle2) * p.escort_standoff * 2.0,
			"leash": p.escort_standoff,
			"speed_mode": DoctrineSchema.SPEED_MATCH,
			"intent": "screen",
		})))
	return out


# =============================================================================
# escape: fastest ships lead at flank speed, the rest follow as cover at cruise
# =============================================================================
static func _plan_escape(data: Dictionary, units: Array, p: Dictionary) -> Array:
	var dir: Vector2 = data.get("escape_direction", Vector2.RIGHT)
	if dir.length_squared() < 0.0001:
		dir = Vector2.RIGHT
	dir = dir.normalized()

	var keyed: Array = []
	for u in units:
		keyed.append({"u": u, "k": -(float(u.get("max_speed", 0.0)) * 10.0 + float(u.get("fuel", 1.0)))})
	keyed.sort_custom(func(a, b): return a.k < b.k)   # fastest first, then fullest tanks
	var ranked: Array = []
	for e in keyed:
		ranked.append(e.u)

	var leaders: int = maxi(1, int(ranked.size() * p.escape_leader_fraction))
	var out: Array = []
	for i in ranked.size():
		var lead: bool = i < leaders
		out.append(_entry(ranked[i], DoctrineSchema.directive(DoctrineSchema.ROLE_RUN, {
			"direction": dir,
			"speed_mode": DoctrineSchema.SPEED_FLANK if lead else DoctrineSchema.SPEED_CRUISE,
			"intent": "escape_lead" if lead else "escape_cover",
		})))
	return out


# =============================================================================
# hold_area: light ships patrol inside the area, heavies guard the centre, strays fall in
# =============================================================================
static func _plan_hold(data: Dictionary, units: Array, p: Dictionary) -> Array:
	var center: Vector2 = data.get("center", _centroid(units.map(func(u): return u.pos)))
	var radius: float = data.get("radius", p.hold_radius)
	var n: int = units.size()
	var out: Array = []
	for i in n:
		var u: Dictionary = units[i]
		var spot: Vector2 = center + _spread(i, n, radius)
		if u.pos.distance_to(center) > radius * 0.9:
			out.append(_entry(u, DoctrineSchema.directive(DoctrineSchema.ROLE_HOLD, {
				"anchor_pos": spot, "speed_mode": DoctrineSchema.SPEED_CRUISE, "intent": "fall_in"})))
		elif u.ship_class in p.light_classes:
			# Ring radius is kept inside the fall-in threshold (0.7 < 0.9) so patrols never trigger it.
			var phase: float = TAU * float(i) / float(maxi(n, 1))
			out.append(_entry(u, DoctrineSchema.directive(DoctrineSchema.ROLE_PATROL, {
				"path": _ring(center, radius * 0.7, int(p.ring_points), phase),
				"speed_mode": DoctrineSchema.SPEED_CRUISE, "intent": "patrol_ring"})))
		else:
			out.append(_entry(u, DoctrineSchema.directive(DoctrineSchema.ROLE_HOLD, {
				"anchor_pos": spot, "speed_mode": DoctrineSchema.SPEED_CRUISE, "intent": "guard_center"})))
	return out


# =============================================================================
# defensive: battle line if we have capitals, otherwise search
# =============================================================================
static func _plan_defensive(data: Dictionary, units: Array, contacts: Array, p: Dictionary) -> Array:
	var has_capital := false
	for u in units:
		if u.ship_class in ["BB", "CV", "BC"]:
			has_capital = true
			break
	if not has_capital:
		return _plan_search(data, units, p)

	var positions: Array = units.map(func(u): return u.pos)
	var centroid: Vector2 = data.get("line_center", _centroid(positions))

	# Line faces the enemy: contacts first, then expected positions.
	var targets: Array = []
	for c in contacts:
		targets.append(c.pos)
	if targets.is_empty():
		targets = data.get("expected_positions", [])
	var bearing := Vector2.RIGHT
	if not targets.is_empty():
		var to_enemy: Vector2 = _centroid(targets) - centroid
		if to_enemy.length_squared() > 1.0:
			bearing = to_enemy.normalized()

	var sorted: Array = units.duplicate()
	sorted.sort_custom(func(a, b): return _size_rank(a.ship_class) < _size_rank(b.ship_class))

	var lateral := Vector2(-bearing.y, bearing.x)
	var out: Array = []
	for i in sorted.size():
		var offset: float = float(i) - float(sorted.size() - 1) * 0.5
		var slot: Vector2 = centroid + lateral * offset * p.line_spacing + bearing * p.line_depth
		out.append(_entry(sorted[i], DoctrineSchema.directive(DoctrineSchema.ROLE_HOLD, {
			"anchor_pos": slot, "speed_mode": DoctrineSchema.SPEED_CRUISE, "intent": "line_ahead"})))
	return out


# =============================================================================
# Helpers
# =============================================================================
static func _entry(u: Dictionary, directive: Dictionary) -> Dictionary:
	return {"ref": u.ref, "directive": directive}


static func _idle_all(units: Array) -> Array:
	var out: Array = []
	for u in units:
		out.append(_entry(u, DoctrineSchema.directive(DoctrineSchema.ROLE_IDLE)))
	return out


static func _centroid(points: Array) -> Vector2:
	if points.is_empty():
		return Vector2.ZERO
	var sum := Vector2.ZERO
	for pt in points:
		sum += pt
	return sum / float(points.size())


static func _ring(center: Vector2, radius: float, points: int, phase: float) -> Array:
	var path: Array = []
	for i in points:
		path.append(center + Vector2.from_angle(phase + TAU * float(i) / float(points)) * radius)
	return path


## Sunflower-style spread so ships told to hold the same spot don't stack exactly.
static func _spread(i: int, n: int, radius: float) -> Vector2:
	return Vector2.from_angle(float(i) * 2.39996) * radius * 0.2 * sqrt(float(i + 1) / float(maxi(n, 1)))


static func _size_rank(ship_class: String) -> int:
	var order := {"BB": 0, "CV": 0, "CA": 1, "CL": 1, "DD": 2, "PT": 3, "SS": 4}
	return order.get(ship_class, 5)


static func _fuel_penalty(u: Dictionary, p: Dictionary) -> float:
	return p.fuel_penalty if u.get("fuel", 1.0) < p.low_fuel else 0.0


## Lower is better. Expressed in distance units so it can be added to a distance score.
static func _class_penalty(ship_class: String, task: String, p: Dictionary) -> float:
	var v := 10.0
	if task == "escort":
		if ship_class == "DD":
			v = 0.0
		elif ship_class == "CL":
			v = 5.0
		else:
			v = 20.0
	elif task == "intercept":
		if ship_class in ["CL", "DD", "CA"]:
			v = 0.0
		elif ship_class == "BB":
			v = 5.0
	return v * p.class_penalty_unit
