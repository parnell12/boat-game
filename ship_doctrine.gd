class_name ShipDoctrine
extends RefCounted
## Ship-level decision making. Pure functions over plain dictionaries: no nodes, no scene
## tree, no global RNG. The same code can drive a live Ship (AICaptain) or a Sim_Ship
## (autoresolver). See DoctrineSchema for the directive / view / action formats.
##
## Utility system: every behaviour proposes an action with a score, highest score wins.
## Behaviours: follow (carry out the directive), evade (inbound torpedoes), engage (present the
## broadside to an enemy in gun range) and break_off (withdraw when badly damaged).

const BEH_FOLLOW := "follow"
const BEH_EVADE := "evade"
const BEH_ENGAGE := "engage"
const BEH_BREAK_OFF := "break_off"

## All distances in metres, speeds in m/s. Override any of these per ship via `params`.
const DEFAULT_PARAMS := {
	# speed
	"cruise_fraction": 0.75,     # of max speed
	"slow_fraction": 0.4,
	"low_fuel": 0.25,            # below this fuel level speed is capped at cruise
	"min_speed": 3.0,
	# going to points
	"arrive_radius": 150.0,      # within this of the destination = arrived
	"slow_radius": 1200.0,       # start slowing inside this distance (non-strike roles)
	"waypoint_radius": 400.0,    # patrol: switch to next waypoint inside this
	"lead_time": 8.0,            # seconds to lead a moving anchor
	# station keeping (escort)
	"station_tolerance": 100.0,
	"catchup_gain": 0.05,        # extra m/s per metre of station error
	# torpedo evasion
	"threat_horizon": 90.0,      # only react if closest approach is within this many seconds
	"threat_max_range": 6000.0,
	"lethal_radius": 120.0,      # torpedo passing closer than this (+ half hull length) is a threat
	# scoring
	"follow_score": 1.0,
	"evade_score": 8.0,
	# broadside engagement
	"broadside_enabled": true,
	"engage_roles": ["strike", "scout"],   # roles free to manoeuvre for the fight; others keep station
	"engage_score": 3.0,
	"engage_range_fraction": 0.6,          # preferred range, as a fraction of own gun range
	"engage_range_band": 0.25,             # full lean at +-25% range error
	"engage_max_lean_deg": 30.0,           # how far the course may tilt toward/away from the target
	"engage_speed_fraction": 0.75,
	"engage_exit_factor": 1.1,             # stay engaged out to 110% of gun range
	"aspect_step_deg": 10.0,
	"aspect_roll_error_deg": 0.0,          # > 0 (with pitch) weights each aspect by expected accuracy, not just
	"aspect_pitch_error_deg": 0.0,         # guns bearing. Copy the sim's dispersion constants and set beam_bias 0.
	# opportunity engagement: roles with a job, allowed to fight when they have enough autonomy
	"opportunity_roles": ["escort", "hold", "move", "patrol"],
	"opportunity_autonomy": 0.4,
	# break-off
	"break_off_hp": 0.3,
	"break_off_score": 5.0,
	"break_off_threat_factor": 1.3,        # enemies within this multiple of own gun range count
	"break_off_min_reach": 6000.0,         # ...or at least this far, for lightly armed ships
	"beam_bias": 0.05,                     # tie-break toward beam-on when arcs do not decide it
	"hysteresis": 0.3,           # bonus for the behaviour already running, stops flip-flopping
}


## Main entry point. Returns an action dictionary (see DoctrineSchema.action).
## Mutates view.memory (last_behaviour, behaviour_since, waypoint_index).
static func decide(directive: Dictionary, view: Dictionary, params: Dictionary = {}) -> Dictionary:
	var p: Dictionary = DEFAULT_PARAMS.duplicate()
	p.merge(params, true)

	var memory: Dictionary = view.get("memory", {})
	var now: float = view.get("now", 0.0)
	var last: String = memory.get("last_behaviour", "")

	var candidates: Array = [
		_follow_directive(directive, view, p),
		_evade_threats(directive, view, p),
		_engage_broadside(directive, view, p),
		_break_off(directive, view, p),
	]

	var best: Dictionary = {}
	var best_score := -INF
	for c in candidates:
		if c.is_empty():
			continue
		var s: float = c.score
		if c.behaviour == last:
			s += p.hysteresis
		if s > best_score:
			best_score = s
			best = c

	if best.is_empty():
		best = _hold(BEH_FOLLOW, "no behaviour proposed")

	best["behaviour_changed"] = best.behaviour != last
	if best.behaviour != last:
		memory["last_behaviour"] = best.behaviour
		memory["behaviour_since"] = now
	return best


## 1.0 at the anchor, falling to 0.0 at `leash` metres away. Step 4 behaviours use this to
## discount opportunities that would drag the ship too far from its job.
static func leash_factor(distance_from_anchor: float, leash: float) -> float:
	if leash <= 0.0:
		return 1.0
	return clampf(1.0 - distance_from_anchor / leash, 0.0, 1.0)


# =============================================================================
# Behaviour: follow the directive
# =============================================================================
static func _follow_directive(d: Dictionary, view: Dictionary, p: Dictionary) -> Dictionary:
	var me: Dictionary = view["self"]
	var anchor: Dictionary = view.get("anchor", {})
	var role: String = d.get("role", DoctrineSchema.ROLE_IDLE)
	var a: Dictionary

	if role == DoctrineSchema.ROLE_MOVE or role == DoctrineSchema.ROLE_HOLD \
			or role == DoctrineSchema.ROLE_SCOUT or role == DoctrineSchema.ROLE_STRIKE:
		var slow_on_arrival: bool = role != DoctrineSchema.ROLE_STRIKE and role != DoctrineSchema.ROLE_SCOUT
		a = _go_to(_anchor_point(d, anchor, p), d, me, anchor, p, slow_on_arrival)
	elif role == DoctrineSchema.ROLE_ESCORT:
		a = _keep_station(d, me, anchor, p)
	elif role == DoctrineSchema.ROLE_PATROL:
		a = _patrol(d, view, me, anchor, p)
	elif role == DoctrineSchema.ROLE_RUN:
		a = _run(d, me, anchor, p)
	else:
		a = _hold(BEH_FOLLOW, "idle")

	a["score"] = p.follow_score
	return a


static func _anchor_point(d: Dictionary, anchor: Dictionary, p: Dictionary) -> Vector2:
	if not anchor.is_empty():
		return anchor.pos + anchor.get("vel", Vector2.ZERO) * p.lead_time
	return d.get("anchor_pos", Vector2.ZERO)


static func _go_to(dest: Vector2, d: Dictionary, me: Dictionary, anchor: Dictionary, p: Dictionary, slow_on_arrival: bool) -> Dictionary:
	var dist: float = me.pos.distance_to(dest)
	if dist <= p.arrive_radius:
		return _hold(BEH_FOLLOW, "arrived")
	var speed := _desired_speed(d, me, anchor, p)
	if slow_on_arrival and dist < p.slow_radius:
		speed = minf(speed, maxf(p.min_speed, speed * dist / p.slow_radius))
	return _move_point(BEH_FOLLOW, dest, speed, "go to point (%.0f m)" % dist, me, p, true)


static func _keep_station(d: Dictionary, me: Dictionary, anchor: Dictionary, p: Dictionary) -> Dictionary:
	if anchor.is_empty():
		return _hold(BEH_FOLLOW, "escort: anchor lost")
	var anchor_heading: Vector2 = anchor.get("heading", Vector2.RIGHT)
	var offset: Vector2 = d.get("offset", Vector2.ZERO)
	var station: Vector2 = anchor.pos + offset.rotated(anchor_heading.angle())
	var anchor_speed: float = anchor.get("speed", 0.0)
	var error: float = me.pos.distance_to(station)

	var speed: float
	if error <= p.station_tolerance:
		if anchor_speed < p.min_speed:
			return _hold(BEH_FOLLOW, "on station")
		speed = anchor_speed
	else:
		speed = anchor_speed + (error - p.station_tolerance) * p.catchup_gain
	speed = maxf(speed, p.min_speed)

	var predicted: Vector2 = station + anchor.get("vel", Vector2.ZERO) * p.lead_time
	return _move_point(BEH_FOLLOW, predicted, speed, "station keeping (off by %.0f m)" % error, me, p, true)


static func _patrol(d: Dictionary, view: Dictionary, me: Dictionary, anchor: Dictionary, p: Dictionary) -> Dictionary:
	var path: Array = d.get("path", [])
	if path.is_empty():
		return _hold(BEH_FOLLOW, "patrol: empty path")
	var memory: Dictionary = view.get("memory", {})
	var idx: int = int(memory.get("waypoint_index", 0)) % path.size()
	var wp: Vector2 = path[idx]
	if me.pos.distance_to(wp) <= p.waypoint_radius:
		idx = (idx + 1) % path.size()
		memory["waypoint_index"] = idx
		wp = path[idx]
	var speed := _desired_speed(d, me, anchor, p)
	return _move_point(BEH_FOLLOW, wp, speed, "patrol waypoint %d" % idx, me, p, true)


static func _run(d: Dictionary, me: Dictionary, anchor: Dictionary, p: Dictionary) -> Dictionary:
	var dir: Vector2 = d.get("direction", Vector2.ZERO)
	if dir.length_squared() < 0.0001:
		return _hold(BEH_FOLLOW, "run: no direction")
	return _move_direction(BEH_FOLLOW, dir.normalized(), _desired_speed(d, me, anchor, p), "run", me, p, true)


# =============================================================================
# Behaviour: evade inbound torpedoes
# =============================================================================
## For each threat, find the closest point of approach (CPA). If the threat will pass
## within lethal range inside the horizon, turn across its track at full speed, away from
## the side we are already on. Only the most imminent threat is dodged. Survival beats
## orders at ship level, so this scores far above follow.
static func _evade_threats(_d: Dictionary, view: Dictionary, p: Dictionary) -> Dictionary:
	var threats: Array = view.get("threats", [])
	if threats.is_empty():
		return {}
	var me: Dictionary = view["self"]
	var danger_radius: float = p.lethal_radius + me.length * 0.5

	var worst: Dictionary = {}
	var worst_t := INF
	var worst_miss := 0.0

	for t in threats:
		var rel_p: Vector2 = t.pos - me.pos
		if rel_p.length() > p.threat_max_range:
			continue
		var rel_v: Vector2 = t.vel - me.vel
		var v2: float = rel_v.length_squared()
		if v2 < 0.01:
			continue
		var t_cpa: float = -rel_p.dot(rel_v) / v2
		if t_cpa < 0.0 or t_cpa > p.threat_horizon:
			continue   # already past us, or too far in the future to care
		var miss: float = (rel_p + rel_v * t_cpa).length()
		if miss > danger_radius:
			continue
		if t_cpa < worst_t:
			worst_t = t_cpa
			worst_miss = miss
			worst = t

	if worst.is_empty():
		return {}

	# Escape direction: perpendicular to the torpedo's track, on the side we are already on.
	var track: Vector2 = worst.vel
	if track.length_squared() < 0.01:
		track = worst.vel - me.vel
	track = track.normalized()
	var perp := Vector2(-track.y, track.x)
	var lateral: float = (me.pos - worst.pos).dot(perp)
	var side := signf(lateral)
	if absf(lateral) < me.length:
		side = signf(me.heading.dot(perp))   # nearly on the track: take the side needing less turn
	if side == 0.0:
		side = 1.0
	var escape: Vector2 = perp * side

	var urgency: float = clampf(1.0 - worst_t / p.threat_horizon, 0.0, 1.0)
	var a := _move_direction(BEH_EVADE, escape, me.max_speed,
		"evading torpedo (CPA %.0f s, miss %.0f m)" % [worst_t, worst_miss], me, p, false)
	a["score"] = p.evade_score * (0.5 + 0.5 * urgency)
	a["reports"] = [{"type": "torpedo_threat", "pos": worst.pos, "time_to_cpa": worst_t}]
	return a


# =============================================================================
# Behaviour: break off when badly damaged
# =============================================================================
## Below break_off_hp, and with enemies close enough to matter, run directly away from them at full
## speed. Scores between engage and evade (3 to 5, rising as hp falls), so it wins the argument with
## "keep fighting" but never with "dodge that torpedo". A directive with autonomy 0 means "stand fast"
## and disables it. The report lets the fleet layer pull a replan forward and reassign the ship.
static func _break_off(d: Dictionary, view: Dictionary, p: Dictionary) -> Dictionary:
	var me: Dictionary = view["self"]
	var hp: float = me.get("hp_frac", 1.0)
	if hp >= p.break_off_hp:
		return {}
	if float(d.get("autonomy", 0.5)) <= 0.0:
		return {}
	var reach: float = maxf(float(me.get("gun_range", 0.0)) * p.break_off_threat_factor, p.break_off_min_reach)
	var sum := Vector2.ZERO
	var near := 0
	for c in view.get("contacts", []):
		if me.pos.distance_to(c.pos) <= reach:
			sum += c.pos
			near += 1
	if near == 0:
		return {}
	var away: Vector2 = me.pos - sum / float(near)
	if away.length_squared() < 1.0:
		away = -me.heading
	var severity: float = clampf(1.0 - hp / p.break_off_hp, 0.0, 1.0)
	var a := _move_direction(BEH_BREAK_OFF, away.normalized(), me.max_speed,
		"breaking off (hp %.0f%%, %d enemies near)" % [hp * 100.0, near], me, p, false)
	a["score"] = p.break_off_score * (0.6 + 0.4 * severity)
	a["reports"] = [{"type": "breaking_off", "hp_frac": hp}]
	return a


## Where this directive wants the ship to be, for measuring how far it has strayed (the leash).
## Returns null when the role has no meaningful station.
static func _station_point(d: Dictionary, view: Dictionary, p: Dictionary):
	var role: String = d.get("role", DoctrineSchema.ROLE_IDLE)
	var anchor: Dictionary = view.get("anchor", {})
	if role == DoctrineSchema.ROLE_ESCORT:
		if anchor.is_empty():
			return null
		var heading: Vector2 = anchor.get("heading", Vector2.RIGHT)
		var offset: Vector2 = d.get("offset", Vector2.ZERO)
		return anchor.pos + offset.rotated(heading.angle())
	if role == DoctrineSchema.ROLE_HOLD or role == DoctrineSchema.ROLE_MOVE:
		return _anchor_point(d, anchor, p)
	if role == DoctrineSchema.ROLE_PATROL:
		var path: Array = d.get("path", [])
		if path.is_empty():
			return null
		var memory: Dictionary = view.get("memory", {})
		return path[int(memory.get("waypoint_index", 0)) % path.size()]
	return null


# =============================================================================
# Behaviour: broadside engagement
# =============================================================================
## When an enemy is inside gun range, steer so that as much firepower as possible bears on it.
## That usually means a course roughly parallel to the enemy (beam-on, "broadside"), but it is
## found from the ship's gun arcs rather than assumed: a table of "fraction of guns that can fire
## at relative bearing X" is built once per ship from self.gun_arcs, and the best bearing on each
## side is used. With no arcs every aspect is equal and the small beam_bias makes it default to
## beam-on.
##
## Range is held by leaning the course up to engage_max_lean_deg toward the target (too far) or
## away from it (too close), so the ship spirals in or out instead of steaming straight at it.
## Applies only to the roles in params.engage_roles and never under ROE hold_fire.
static func _engage_broadside(d: Dictionary, view: Dictionary, p: Dictionary) -> Dictionary:
	if not p.broadside_enabled:
		return {}
	if d.get("roe", DoctrineSchema.ROE_FREE) == DoctrineSchema.ROE_HOLD:
		return {}
	var role: String = d.get("role", DoctrineSchema.ROLE_IDLE)
	var me: Dictionary = view["self"]
	var score: float = p.engage_score
	if not (role in p.engage_roles):
		# Opportunity engagement for roles that have a job to do: only if the directive gives the ship
		# enough autonomy, and the pull weakens as it strays from its station (the leash). Once it has
		# strayed far enough the score drops below follow and it returns to its post.
		if not (role in p.opportunity_roles):
			return {}
		var autonomy: float = d.get("autonomy", 0.5)
		if autonomy < p.opportunity_autonomy:
			return {}
		var station = _station_point(d, view, p)
		if station == null:
			return {}
		score = p.engage_score * autonomy * leash_factor(me.pos.distance_to(station), float(d.get("leash", 500.0)))
		if score <= p.follow_score:
			return {}
	var gun_range: float = me.get("gun_range", 0.0)
	if gun_range <= 0.0:
		return {}

	var memory: Dictionary = view.get("memory", {})
	var engaging: bool = memory.get("last_behaviour", "") == BEH_ENGAGE
	# Slightly longer reach once engaged, so the ship doesn't flicker in and out at the range limit.
	var limit: float = gun_range * (p.engage_exit_factor if engaging else 1.0)
	var target := _choose_engage_target(d, view, me, limit)
	if target.is_empty():
		return {}

	var to_target: Vector2 = target.pos - me.pos
	var dist: float = to_target.length()
	if dist < 1.0:
		return {}
	var bearing: float = to_target.angle()
	var heading_angle: float = me.heading.angle()

	var table: Array = memory.get("aspect_table", [])
	if table.is_empty():
		table = _build_aspect_table(me.get("gun_arcs", []), p)
		memory["aspect_table"] = table
	var best := _best_aspects(table)

	# Pick a side when the engagement starts (the one needing the smaller turn) and keep it.
	var side: float = memory.get("engage_side", 0.0)
	if not engaging or side == 0.0:
		var turn_pos: float = absf(angle_difference(heading_angle, bearing - best.pos))
		var turn_neg: float = absf(angle_difference(heading_angle, bearing - best.neg))
		side = 1.0 if turn_pos <= turn_neg else -1.0
		memory["engage_side"] = side
	var rel_star: float = best.pos if side > 0.0 else best.neg

	# Range keeping. rel = bearing - heading; lean shrinks |rel| (toward the target) when too far.
	var desired_range: float = gun_range * p.engage_range_fraction
	var range_error: float = dist - desired_range
	var lean: float = clampf(range_error / maxf(desired_range * p.engage_range_band, 1.0), -1.0, 1.0) \
		* deg_to_rad(p.engage_max_lean_deg)
	var rel_cmd: float = rel_star - signf(rel_star) * lean
	var dir := Vector2.from_angle(bearing - rel_cmd)

	var current_rel: float = angle_difference(heading_angle, bearing)
	var fraction: float = _aspect_fraction(table, current_rel)
	memory["firepower_fraction"] = fraction
	memory["engage_rel_deg"] = rad_to_deg(current_rel)

	var a := _move_direction(BEH_ENGAGE, dir, me.max_speed * p.engage_speed_fraction,
		"broadside (%.0f%% of guns bear, range %.0f m)" % [fraction * 100.0, dist], me, p, true)
	a["score"] = score
	a["reports"] = [{"type": "contact_engaged", "pos": target.pos}]
	return a


## The enemy to align on: the one we are actually shooting at (view.engage_target), else the
## directive's assigned target if it is in range, else the nearest contact in range.
static func _choose_engage_target(d: Dictionary, view: Dictionary, me: Dictionary, limit: float) -> Dictionary:
	var hint: Dictionary = view.get("engage_target", {})
	if not hint.is_empty() and me.pos.distance_to(hint.pos) <= limit:
		return hint
	var wanted = d.get("target_ref")
	if wanted != null and not is_instance_valid(wanted):
		wanted = null
	var best: Dictionary = {}
	var best_dist := INF
	for c in view.get("contacts", []):
		var dist: float = me.pos.distance_to(c.pos)
		if dist > limit:
			continue
		if wanted != null and c.get("ref") == wanted:
			return c
		if dist < best_dist:
			best_dist = dist
			best = c
	return best


## One entry per aspect step: {rel, frac, score}. rel is the target's bearing relative to the bow
## (radians, positive = starboard/clockwise on screen); frac is the weighted fraction of guns whose
## arc covers it.
static func _build_aspect_table(arcs: Array, p: Dictionary) -> Array:
	var table: Array = []
	var step: float = deg_to_rad(p.aspect_step_deg)
	var n: int = int(round(TAU / step))
	var roll: float = p.aspect_roll_error_deg
	var pitch: float = p.aspect_pitch_error_deg
	var use_accuracy: bool = roll > 0.0 and pitch > 0.0
	var total := 0.0
	for a in arcs:
		total += float(a.get("weight", 1.0))
	for i in n:
		var rel: float = -PI + step * float(i)
		var frac := 1.0
		if total > 0.0:
			var firing := 0.0
			for a in arcs:
				if _in_arc(rel, a.get("min", -PI), a.get("max", PI)):
					firing += float(a.get("weight", 1.0))
			frac = firing / total
		var beam: float = 1.0 - absf(absf(rel) - PI * 0.5) / (PI * 0.5)   # 1 at +-90 deg, 0 at bow/stern
		# Optional accuracy weighting: expected hits per gun fall off as 1 / (error std dev), and the error
		# std dev mixes roll (worst beam-on) and pitch (worst bow/stern-on). acc is 1 at the best aspect.
		var acc := 1.0
		if use_accuracy:
			var sigma: float = sqrt(pow(roll * sin(rel), 2.0) + pow(pitch * cos(rel), 2.0))
			acc = minf(roll, pitch) / maxf(sigma, 0.0001)
		table.append({"rel": rel, "frac": frac, "score": frac * acc + p.beam_bias * beam})
	return table


## Best relative bearing on the starboard (+) and port (-) side. Ties go to the one nearest the bow.
static func _best_aspects(table: Array) -> Dictionary:
	var best_pos := PI * 0.5
	var best_neg := -PI * 0.5
	var best_pos_score := -INF
	var best_neg_score := -INF
	for e in table:
		var rel: float = e.rel
		var sc: float = e.score
		if rel > 0.0 and sc > best_pos_score:
			best_pos_score = sc
			best_pos = rel
		elif rel < 0.0 and sc >= best_neg_score:
			best_neg_score = sc
			best_neg = rel
	return {"pos": best_pos, "neg": best_neg}


static func _aspect_fraction(table: Array, rel: float) -> float:
	if table.is_empty():
		return 1.0
	var step: float = TAU / float(table.size())
	var idx: int = int(round((wrapf(rel, -PI, PI) + PI) / step)) % table.size()
	return table[idx].frac


## Same arc test the autoresolver uses (min > max means the arc wraps through 180 degrees), plus a
## guard: a span of a full circle is "no restriction". wrapf(PI) returns -PI, so without the guard a
## [-180, 180] turret would collapse to a single angle and never fire.
static func _in_arc(rel: float, min_a: float, max_a: float) -> bool:
	if max_a - min_a >= TAU - 0.01:
		return true
	var a: float = wrapf(rel, -PI, PI)
	var lo: float = wrapf(min_a, -PI, PI)
	var hi: float = wrapf(max_a, -PI, PI)
	if lo <= hi:
		return a >= lo and a <= hi
	return a >= lo or a <= hi


# =============================================================================
# Helpers
# =============================================================================
static func _desired_speed(d: Dictionary, me: Dictionary, anchor: Dictionary, p: Dictionary) -> float:
	var mode: String = d.get("speed_mode", DoctrineSchema.SPEED_CRUISE)
	var frac: float = p.cruise_fraction
	if mode == DoctrineSchema.SPEED_SLOW:
		frac = p.slow_fraction
	elif mode == DoctrineSchema.SPEED_FLANK:
		frac = 1.0
	elif mode == DoctrineSchema.SPEED_MATCH and not anchor.is_empty():
		return clampf(anchor.get("speed", 0.0), 0.0, me.max_speed)
	return me.max_speed * frac


static func _limit_speed(speed: float, me: Dictionary, p: Dictionary, respect_fuel: bool) -> float:
	var s := clampf(speed, 0.0, me.max_speed)
	if respect_fuel and me.fuel < p.low_fuel:
		s = minf(s, me.max_speed * p.cruise_fraction)
	return s


static func _move_point(behaviour: String, target: Vector2, speed: float, reason: String, me: Dictionary, p: Dictionary, respect_fuel: bool) -> Dictionary:
	return DoctrineSchema.action(DoctrineSchema.KIND_MOVE_POINT, behaviour, {
		"target_pos": target,
		"speed": _limit_speed(speed, me, p, respect_fuel),
		"reason": reason,
	})


static func _move_direction(behaviour: String, dir: Vector2, speed: float, reason: String, me: Dictionary, p: Dictionary, respect_fuel: bool) -> Dictionary:
	return DoctrineSchema.action(DoctrineSchema.KIND_MOVE_DIRECTION, behaviour, {
		"direction": dir,
		"speed": _limit_speed(speed, me, p, respect_fuel),
		"reason": reason,
	})


static func _hold(behaviour: String, reason: String) -> Dictionary:
	return DoctrineSchema.action(DoctrineSchema.KIND_HOLD, behaviour, {"reason": reason})
