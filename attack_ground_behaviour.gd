extends Node

# --- References to parent plane and mission objects ---
@export var plane_node: Node  # The plane's main script node
var target: Node2D
var potential_targets: Array[ShipInfo]
var base: Node2D
var target_position: Vector2  # World position of target
var target_velocity
var base_position: Vector2 # World position of base
var nextWeapon
var prioritisedWeapons = []
var flight = [] #array of other planes involved in the same attack 
var formationPos: int # position in the attack formation

var time_in_firing_range := 0.0

# --- Behaviour state ---
enum {
	STATE_RENDEZVOUS,
	STATE_TO_TARGET,
	STATE_ATTACK,
	STATE_RETURN,
	STATE_FORMATION_ATTACK #used for planes which aren't leading the formation
}
var state = STATE_TO_TARGET

# --- Threat avoidance parameters ---
@export var collision_avoidance_radius := 50.0
var noise := FastNoiseLite.new()
var noise_time := 0.0
@export var weave_frequency := 0.5  # Hz, how often the weave oscillates
@export var weave_amplitude := 0.3  # radians, max heading offset
@export var low_altitude := 5.0 # m, altitude when evading
@export var speed_boost := 1.3  # multiplier of optimal_turn_speed

#dive bomb parameters
@export var bomb_attack_altitude := 6000   # m
@export var bomb_dive_angle := deg_to_rad(60)  # desired dive angle
@export var bomb_pullup_g := 4.0# g-force for pull-up
@export var safety_altitude := 50 # m above ground after pull-up

const PREFERRED_APPROACH_DIST := 2000.0
const FIRING_RANGE := 1000.0
const DASH_SPEED_MULT := 1.25
const TIME_IN_RANGE_PENALTY := 3.0


#torpedo parameters
var solution
var solutionTimer = 1000
@export var aggressive_torpedo := true
@export var aggressive_heading_multiplier := 2.0   # how much more heading error we tolerate
@export var aggressive_speed_margin := 1.10        # allow up to 10% over max_launch_speed when aggressive
@export var forced_launch_time := 1.0  
@export var approach_accept_radius := 120.0        # px: "close enough" to approach point
@export var approach_reselect_interval := 0.6     # s: how often to pick a new approach vector
@export var approach_smooth_factor := 0.15        # 0..1 smoothing for approach point updates
@export var max_heading_rate := deg_to_rad(90)    # rad/s maximum change in target_direction
@export var stuck_timeout := 3.0                  # s: time allowed chasing approach before forcing final run
@export var approach_jitter := 0.12               # radians of small random jitter to approach bearing
@export var require_precise_heading := true
@export var precise_heading_tolerance := deg_to_rad(8.0)  # tighter tolerance for actual launch
@export var heading_alignment_distance := 1200.0         # when closer than this, prioritise heading alignment
@export var heading_alignment_weight := 0.95     

# internal state for approach smoothing and stuck detection
var _current_approach_point: Vector2 = Vector2.ZERO
var _last_approach_time := -999.0
var _approach_stuck_timer := 0.0


func _ready() -> void:
	
	# Configure noise for smooth variation
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.frequency = 0.5   # Lower = smoother changes
	noise.seed = randi()
	if target == null:
		target = select_target(potential_targets)
		#TODO create the prioritisedWeapon list
	
	if plane_node.weapons.size()==0:
		return
	prioritisedWeapons = plane_node.weapons
	nextWeapon = prioritisedWeapons[0]
	base = plane_node.base
	_debug_setup()

func _process(delta: float) -> void:
	if !target:
		target= potential_targets.pick_random().ship
	target_position = target.global_position
	target_velocity = target.linear_velocity
	if base:
		base_position = base.position
	match state:
		STATE_TO_TARGET:
			_fly_towards(target_position, delta)
			_avoid_threats(delta)
			_avoid_planes(delta)
			if (target_position - plane_node.global_position).length() < 1500:
				state = STATE_ATTACK
		STATE_ATTACK:
			if nextWeapon.weapon_type == "torpedo":
				_approach_for_torpedo(delta)
			elif nextWeapon.weapon_type == "bomb":
				_approach_for_bomb(delta)	
				if _can_launch_weapon():
					plane_node.force_dive = false
					nextWeapon.launch()
					state = STATE_RETURN
		STATE_RETURN:
			_fly_towards(base_position, delta)
			_avoid_threats(delta)
			_avoid_planes(delta)
	_debug_update()
# --- Core steering towards a point ---
func _fly_towards(point: Vector2, delta: float) -> void:
	var to_target = point - plane_node.global_position
	var desired_heading = to_target.angle()
	var speed = plane_node.velocity.length()

	#heading change
	plane_node.target_direction = desired_heading

	# Adjust speed target
	plane_node.target_speed = plane_node.optimal_turn_speed if state != STATE_RETURN else plane_node.optimal_turn_speed * 0.8

	# Adjust altitude target (simple: match target altitude or cruise)
	if state == STATE_TO_TARGET or state == STATE_ATTACK:
		plane_node.target_altitude = nextWeapon.best_approach_altitude
	else:
		plane_node.target_altitude = plane_node.cruise_altitude

# --- Threat avoidance ---
func _avoid_threats(delta: float) -> void:
	var threat_in_range := false
	noise_time += delta

	for threat in plane_node.enemies:

		var dist = plane_node.global_position.distance_to(threat.global_position)
		if dist < 5000:
			threat_in_range = true

			# Fly low
			plane_node.target_altitude = max(low_altitude, plane_node.target_altitude - plane_node.climb_rate * delta)

			# Go fast
			plane_node.target_speed = min(plane_node.optimal_turn_speed * speed_boost,
										  plane_node.target_speed + 50.0 * delta)

			# Smooth weaving using Perlin noise
			var weave_value = noise.get_noise_1d(noise_time * weave_frequency)
			var heading_offset = weave_value * weave_amplitude
			plane_node.target_direction += heading_offset * delta *1.5

	# Recover altitude when clear
	if not threat_in_range:
		var desired_alt = 50.0
		plane_node.target_altitude = lerp(plane_node.target_altitude, desired_alt, 0.5 * delta)

# --- Friendly collision avoidance ---
func _avoid_planes(delta: float) -> void:
	# Combine plane_node.friendlies and avoid_planes (avoid_planes may contain Node or Node2D)
	for other in plane_node.friendlies:
		if other == plane_node:
			continue
		# ensure other has a global_position
		if not other or not other.has_method("global_position") and not other.has_method("get_global_position"):
			# fallback: try property access
			if not other or not other.global_position:
				continue
		var other_pos = other.global_position
		var dist = plane_node.global_position.distance_to(other_pos)
		if dist < collision_avoidance_radius:
			# stronger lateral avoidance: steer away smoothly
			var away = (plane_node.global_position - other_pos).normalized()
			# blend away angle into target_direction quickly to avoid collisions
			plane_node.target_direction = lerp_angle(plane_node.target_direction, away.angle(), 4.0 * delta)
			# also nudge speed up a little to clear the area
			plane_node.target_speed = max(plane_node.target_speed, plane_node.optimal_turn_speed * 0.9)


func _approach_for_bomb(delta: float) -> void:
	var to_target = target_position - plane_node.global_position
	var distance = to_target.length()

	# Always point nose toward target
	plane_node.target_direction = to_target.angle()
	
	# --- 0 check whether to start dive:
	var dive_dist = plane_node.altitude / tan(plane_node.max_dive_angle)
	# --- 1. High-altitude approach ---
	if distance > dive_dist:
		plane_node.target_altitude = 3000.0
		plane_node.target_speed = plane_node.optimal_turn_speed * 0.9
		return

	# --- 2. Commit to dive ---
	plane_node.target_speed = plane_node.optimal_turn_speed * 1.2

	# Desired dive angle
	plane_node.force_dive = true
	plane_node.target_altitude = 10 # just for debugging - doesn;t affect when in force dive mode
# Constants
const DEG70 = deg_to_rad(70)
const PREFERRED_LAUNCH_DIST := 1000.0

# Approximate lead table: pairs of (distance, lead_offset)
var torpedo_lead_table = [
	{ "dist":  500.0, "lead":  30.0 },
	{ "dist": 1000.0, "lead":  65.0 },
	{ "dist": 2000.0, "lead": 140.0 },
]

# Linear interpolation lookup of lead offset
func _get_lead_offset(distance: float) -> float:
	if distance <= torpedo_lead_table[0].dist:
		return torpedo_lead_table[0].lead*target_velocity.length()
	for i in range(torpedo_lead_table.size() - 1):
		var a = torpedo_lead_table[i]
		var b = torpedo_lead_table[i + 1]
		if distance >= a.dist and distance <= b.dist:
			var t = (distance - a.dist) / (b.dist - a.dist)
			return lerp(a.lead, b.lead, t)
	return torpedo_lead_table[-1].lead  # beyond last entry

func _approach_for_torpedo(delta: float) -> void:
	# Gather geometry
	var pos_plane = plane_node.global_position
	var pos_ship  = target_position
	var to_ship   = pos_ship - pos_plane
	var dist_ship = to_ship.length()

	# Update time-in-range tracker (used by aggressive logic elsewhere)
	if dist_ship < FIRING_RANGE:
		time_in_firing_range += delta
	else:
		time_in_firing_range = max(0.0, time_in_firing_range - delta * 2.0)

	# Get a stable approach point
	var approach_pt = _select_approach_point()

	# If we're far, go to approach point using arrive behaviour
	if dist_ship > PREFERRED_APPROACH_DIST:
		var to_approach = approach_pt - pos_plane
		var dist_to_approach = to_approach.length()

		# Arrival speed scaling
		var arrive_t = clamp(dist_to_approach / PREFERRED_APPROACH_DIST, 0.0, 1.0)
		plane_node.target_speed = lerp(plane_node.optimal_turn_speed * 0.6, plane_node.optimal_turn_speed, arrive_t)

		# Smooth heading change with rate limit
		var desired_dir = to_approach.angle()
		_apply_heading_limit(desired_dir, delta)

		# Altitude: keep within launch constraints while approaching
		if plane_node.altitude > nextWeapon.max_launch_altitude:
			plane_node.target_altitude = max(nextWeapon.max_launch_altitude - 5.0, 0.0)
		else:
			plane_node.target_altitude = lerp(plane_node.target_altitude, nextWeapon.max_launch_altitude * 0.8, 0.5 * delta)

		# Reset stuck timer while making progress toward approach point
		if dist_to_approach > approach_accept_radius:
			_approach_stuck_timer = 0.0
		else:
			# we are within acceptance radius of approach point; start final run
			_approach_stuck_timer += delta

	else:
		# Inside preferred approach distance: do not try to increase distance
		# Compute best local launch point and steer toward it, but with relaxed precision
		var launch_info = _compute_best_launch_point()
		var launch_pt = launch_info.launch_pt
		var impact_pt = launch_info.impact_pt

		# Debug points (optional)
		plane_node.firepoint = impact_pt
		plane_node.hitpoint = launch_pt

		# Desired heading toward launch point
		var desired_dir = (launch_pt - pos_plane).angle()
		# Apply heading limit to avoid over-correction
		_apply_heading_limit(desired_dir, delta)

		# Slight speed bias to prioritise launching
		plane_node.target_speed = clamp(plane_node.optimal_turn_speed * 1.05, 0.0, nextWeapon.max_launch_speed)

		# Altitude clamp
		if plane_node.altitude > nextWeapon.max_launch_altitude:
			plane_node.target_altitude = max(nextWeapon.max_launch_altitude - 5.0, 0.0)
		else:
			plane_node.target_altitude = plane_node.altitude

		# If inside firing range, dash through but keep heading smoothing so we don't oscillate
		if dist_ship < FIRING_RANGE:
			plane_node.target_speed = min(plane_node.target_speed * DASH_SPEED_MULT, nextWeapon.max_launch_speed)
			# bias exit but gently so we still keep a launch heading
			var exit_dir = (pos_plane - pos_ship).normalized()
			plane_node.target_direction = lerp_angle(plane_node.target_direction, exit_dir.angle(), 0.6 * delta)

		# Stuck detection: if we've been trying to reach/hold the approach for too long, force a final run
		_approach_stuck_timer += delta
		if _approach_stuck_timer >= stuck_timeout:
			# commit to a final run: reduce precision requirements and attempt launch
			# nudge target_direction slightly toward impact point but allow exit vector
			var impact_dir = (impact_pt - pos_plane).angle()
			plane_node.target_direction = lerp_angle(plane_node.target_direction, impact_dir, 0.9)
			plane_node.target_speed = min(nextWeapon.max_launch_speed, plane_node.optimal_turn_speed * DASH_SPEED_MULT)
			# reduce stuck timer so we don't immediately re-trigger
			_approach_stuck_timer = 0.0


	# Finally, if we are in a good launch condition, let the existing _can_launch_weapon() and caller handle firing.
	# --- Aggressive launch / exit logic (append to end of _approach_for_torpedo) ---
	# If we have a valid launch opportunity, fire and exit
	if _can_launch_weapon():
		if nextWeapon and nextWeapon.weapon_type == "torpedo":
			nextWeapon.airLaunch()
		# advance weapon list if desired
		if prioritisedWeapons.size() > 0:
			prioritisedWeapons.remove_at(0)
			nextWeapon =  prioritisedWeapons[0] if prioritisedWeapons.size() > 0 else null

		# Immediately adopt an exit behaviour
		state = STATE_RETURN
		var away_dir = (pos_plane - pos_ship).normalized()
		plane_node.target_direction = lerp_angle(plane_node.target_direction, away_dir.angle(), 4.0 * delta)
		plane_node.target_speed = max(plane_node.target_speed, plane_node.optimal_turn_speed * DASH_SPEED_MULT)
		plane_node.target_altitude = max(plane_node.target_altitude, low_altitude + 10.0)
		return

	# Aggressive forced-launch: if we've been inside the firing band long enough, try to fire even if some checks fail
	if aggressive_torpedo and time_in_firing_range >= forced_launch_time:
		# attempt a last-ditch launch if range and altitude are acceptable
		var launch_info = _compute_best_launch_point()
		var impact_pt = launch_info.impact_pt
		var within_range = (pos_plane - impact_pt).length() <= nextWeapon.max_range * 1.1
		var altitude_ok = plane_node.altitude <= nextWeapon.max_launch_altitude + 5.0
		if within_range and altitude_ok:
			if nextWeapon and nextWeapon.weapon_type == "torpedo":
				nextWeapon.airLaunch()
			if prioritisedWeapons.size() > 0:
				prioritisedWeapons.remove_at(0)
				nextWeapon =  prioritisedWeapons[0] if prioritisedWeapons.size() > 0 else null
			state = STATE_RETURN
			# immediate evasive exit
			var away_dir2 = (pos_plane - pos_ship).normalized()
			plane_node.target_direction = lerp_angle(plane_node.target_direction, away_dir2.angle(), 5.0 * delta)
			plane_node.target_speed = max(plane_node.target_speed, plane_node.optimal_turn_speed * DASH_SPEED_MULT)
			plane_node.target_altitude = max(plane_node.target_altitude, low_altitude)
			return

	# Emergency: if extremely close and launch impossible, do evasive exit
	var MIN_SAFE_DISTANCE := 300.0
	if dist_ship < MIN_SAFE_DISTANCE:
		var away_dir2 = (pos_plane - pos_ship).normalized()
		plane_node.target_direction = lerp_angle(plane_node.target_direction, away_dir2.angle(), 5.0 * delta)
		plane_node.target_speed = min( nextWeapon.max_launch_speed if nextWeapon else plane_node.optimal_turn_speed * DASH_SPEED_MULT, plane_node.max_speed)
		plane_node.target_altitude = max(plane_node.target_altitude, low_altitude)
		return

func _can_launch_weapon() -> bool:
	var pos_plane = plane_node.global_position
	var pos_ship  = target_position
	var dist      = pos_plane.distance_to(pos_ship)
	var speed     = plane_node.velocity.length()
	
	match nextWeapon.weapon_type:
		"torpedo":
			# compute impact point using existing lead math
			var ship_dir   = target_velocity.normalized() if target_velocity.length() > 1e-3 else Vector2.RIGHT
			var lead_dist  = _get_lead_offset(dist) * target_velocity.length() / 2
			var impact_pt  = pos_ship + ship_dir * lead_dist

			# heading to the impact point from plane
			var heading_to_target = (impact_pt - pos_plane).angle()
			var heading_diff = abs(wrapf(heading_to_target - plane_node.target_direction, -PI, PI))

			# positional checks (flexible): range and altitude
			var within_range = (pos_plane - impact_pt).length() <= nextWeapon.max_range
			var altitude_ok = plane_node.altitude <= nextWeapon.max_launch_altitude

			# speed check (allow slight overshoot if aggressive mode is enabled)
			var speed_ok = speed <= nextWeapon.max_launch_speed * (aggressive_speed_margin if aggressive_torpedo else 1.0)

			# heading check: use precise tolerance if required
			var heading_ok = true
			if require_precise_heading:
				heading_ok = heading_diff <= precise_heading_tolerance
			else:
				heading_ok = heading_diff <= nextWeapon.required_heading_tolerance * ( aggressive_heading_multiplier if aggressive_torpedo else 1.0)

			# forced launch fallback: if we've been inside firing band long enough, allow launch if range+altitude are OK
			if time_in_firing_range >= forced_launch_time:
				return within_range and altitude_ok

			return within_range and altitude_ok and speed_ok and heading_ok

		"bomb":
			# unchanged bomb logic
			var vertical_velocity = plane_node.vertical_speed
			var dive_angle = atan2(-vertical_velocity, speed)  # negative vertical_speed = nose down
			
			# Must be diving at all
			var is_diving = vertical_velocity < -1  # ~3 degrees
			
			# Compute pull-up geometry
			var pullup_radius = (speed * speed) / (9.81 * bomb_pullup_g)
			var pullup_distance = pullup_radius * sin(dive_angle) + 50.0
			# --- NORMAL RELEASE CONDITION ---
			# --- Compute ballistic impact point ---
			var vx = speed * cos(dive_angle)
			var vy = speed * sin(dive_angle)
			var h = plane_node.altitude
			
			# Time until bomb hits water
			var t = (vy + sqrt(vy * vy + 2.0 * 9.81 * h)) / 9.81
			
			# Horizontal distance bomb will travel
			var d_impact = vx * t
			
			# How close is the target to the predicted impact point?
			var impact_error = abs(dist - d_impact)
			
			# Acceptable error window (tunable)
			var hit_window = 30.0  # meters
			
			var normal_release = impact_error <= hit_window and plane_node.altitude < 800

			
			# --- EMERGENCY RELEASE CONDITION ---
			# If we are inside the pull-up distance, we MUST drop now
			var emergency_release = dist <= pullup_distance
			
			# Final decision
			return is_diving and (normal_release or emergency_release)

	return false

func select_target(targets: Array[ShipInfo]) -> Node2D:	
	if targets == null:
		return null
	var best_target = targets.reduce(func(a, b): return a if a.assumedWeight > b.assumedWeight else b)
	return best_target
	
func _select_approach_point() -> Vector2:
	# Only reselect occasionally to avoid chasing a moving target every frame
	var now = Time.get_ticks_msec() / 1000.0

	if _current_approach_point == Vector2.ZERO or now - _last_approach_time > approach_reselect_interval:
		_last_approach_time = now

		# base direction: prefer ship velocity, fallback to vector from ship to base or plane
		var ship_dir = Vector2.ZERO
		if target_velocity and target_velocity.length() > 1e-3:
			ship_dir = target_velocity.normalized()
		else:
			ship_dir = (target_position - plane_node.global_position).normalized()

		# add small random jitter so runs vary and avoid perfect symmetry
		var bearing_offset = randf_range(-approach_jitter, approach_jitter)
		var approach_dir = ship_dir.rotated(bearing_offset)

		var new_point = target_position + approach_dir * PREFERRED_APPROACH_DIST

		# Smooth update to avoid sudden jumps
		if _current_approach_point == Vector2.ZERO:
			_current_approach_point = new_point
		else:
			_current_approach_point = _current_approach_point.lerp(new_point, approach_smooth_factor)
	# return the stable approach point
	return _current_approach_point

# --- New helper: compute best local launch point using your existing lead math ---
func _compute_best_launch_point() -> Dictionary:
	# Returns a dictionary with keys: launch_pt (Vector2), impact_pt (Vector2), arc_dir (Vector2)
	var pos_plane = plane_node.global_position
	var pos_ship = target_position
	var ship_speed = target_velocity.length()
	var ship_dir =  target_velocity.normalized() if ship_speed > 1e-3 else (pos_ship - pos_plane).normalized()

	# Use your lead table to compute a lead distance (reuse _get_lead_offset)
	var dist_ship = pos_plane.distance_to(pos_ship)
	var lead_scalar = _get_lead_offset(dist_ship)
	# _get_lead_offset returns a value in your table; scale by ship speed to get a sensible lead distance
	var lead_dist = lead_scalar * ship_speed * 0.5

	var impact_pt = pos_ship + ship_dir * lead_dist

	# compute relative bearing and clamp to ±70°
	var angle_plane = (pos_plane - pos_ship).angle()
	var rel_bearing = wrapf(angle_plane - ship_dir.angle(), -PI, PI)
	var clamped_bearing = clamp(rel_bearing, -DEG70, DEG70)
	var arc_dir = ship_dir.rotated(clamped_bearing)

	# choose launch point at preferred distance along arc_dir, but if we're already near impact_pt, bias toward current plane position
	var dist_to_impact = pos_plane.distance_to(impact_pt)
	var launch_pt: Vector2
	if dist_to_impact > PREFERRED_APPROACH_DIST:
		launch_pt = pos_ship + arc_dir * PREFERRED_APPROACH_DIST
	else:
		# if we're already closer than preferred approach, pick a point between impact_pt and current plane pos
		launch_pt = impact_pt + (pos_plane - impact_pt) * 0.9

	return {
		"launch_pt": launch_pt,
		"impact_pt": impact_pt,
		"arc_dir": arc_dir
	}
	
func _apply_heading_limit(desired_angle: float, delta: float) -> void:
	# compute shortest delta angle
	var current = plane_node.target_direction
	var diff = wrapf(desired_angle - current, -PI, PI)
	# clamp by max_heading_rate * delta
	var max_delta = max_heading_rate * delta
	if abs(diff) > max_delta:
		diff = sign(diff) * max_delta
	plane_node.target_direction = wrapf(current + diff, -PI, PI)

# Force the plane to align its heading toward a desired angle more aggressively than moving to a point.
func _ensure_heading_alignment(desired_angle: float, delta: float, aggressive: bool = false) -> void:
	# When we want a precise firing angle, we steer to match heading first.
	# Use a stronger lerp when aggressive is true (final run).
	var weight = heading_alignment_weight
	if aggressive:
		weight = 1.0
	# Apply a faster heading change but still respect max_heading_rate if present
	if has_method("_apply_heading_limit"):
		# prefer using your existing rate limiter if present
		_apply_heading_limit(desired_angle, delta * (1.0 + weight))
	else:
		plane_node.target_direction = lerp_angle(plane_node.target_direction, desired_angle, weight * delta * 4.0)


#temp
# --- Debug drawing exports / state (add near other exports) ---
@export var debug_draw := true
@export var debug_draw_segments := 28
@export var debug_draw_line_width := 2.0
@export var debug_draw_colors := {
	"target": Color8(220, 40, 40),
	"approach": Color8(40, 160, 220),
	"launch": Color8(255, 200, 40),
	"firing_circle": Color8(200, 60, 200, 120),
	"avoid": Color8(120, 220, 120)
}

# --- Internal debug node refs ---
var _dbg_target_line: Line2D
var _dbg_approach_line: Line2D
var _dbg_launch_line: Line2D
var _dbg_firing_circle: Line2D
var _dbg_avoid_lines: Array = []

# --- Helper: create a Line2D with sane defaults and add to current scene ---
func _dbg_create_line(color: Color, width: float = 2.0) -> Line2D:
	var line := Line2D.new()
	line.width = width
	line.default_color = color
	# ensure it's drawn on top
	if line.has_method("set_z_index"):
		line.z_index = 100
	return line

# --- Helper: set circle points on a Line2D (approximates circle) ---
func _dbg_set_circle(line: Line2D, center: Vector2, radius: float, segments: int) -> void:
	var pts := PackedVector2Array()
	pts.resize(segments)
	for i in range(segments):
		var a = TAU * float(i) / float(segments)
		pts[i] = center + Vector2(cos(a), sin(a)) * radius
	line.points = pts

# --- Call once in _ready to create overlay nodes ---
func _debug_setup() -> void:
	if not debug_draw:
		return
	var scene = get_tree().get_current_scene()
	if not scene:
		return

	_dbg_target_line = _dbg_create_line(debug_draw_colors["target"], debug_draw_line_width)
	scene.add_child(_dbg_target_line)

	_dbg_approach_line = _dbg_create_line(debug_draw_colors["approach"], debug_draw_line_width)
	scene.add_child(_dbg_approach_line)

	_dbg_launch_line = _dbg_create_line(debug_draw_colors["launch"], debug_draw_line_width)
	scene.add_child(_dbg_launch_line)

	_dbg_firing_circle = _dbg_create_line(debug_draw_colors["firing_circle"], debug_draw_line_width)
	# make the firing circle a closed loop
	_dbg_firing_circle.closed = true
	scene.add_child(_dbg_firing_circle)

	# prepare a small pool of avoid lines (resize as needed)
	for i in range(8):
		var l = _dbg_create_line(debug_draw_colors["avoid"], debug_draw_line_width * 0.8)
		scene.add_child(l)
		_dbg_avoid_lines.append(l)

# --- Call each frame to update debug visuals ---
func _debug_update() -> void:
	if not debug_draw:
		return
	if not plane_node or not target:
		return

	var pos_plane = plane_node.global_position
	var pos_ship = target_position

	# target line (plane -> ship)
	_dbg_target_line.points = PackedVector2Array([pos_plane, pos_ship])

	# approach line (plane -> stable approach point)
	if _current_approach_point != null and _current_approach_point != Vector2.ZERO:
		_dbg_approach_line.points = PackedVector2Array([pos_plane, _current_approach_point])
	else:
		_dbg_approach_line.points = PackedVector2Array([])

	# launch line (plane -> hitpoint / launch_pt if available)
	var launch_pt = null
	if plane_node.has_meta("hitpoint") and plane_node.meta_has("hitpoint"):
		launch_pt = plane_node.get_meta("hitpoint")
	elif plane_node.has_method("hitpoint") and plane_node.hitpoint:
		launch_pt = plane_node.hitpoint
	elif plane_node.has_method("firepoint") and plane_node.firepoint:
		launch_pt = plane_node.firepoint

	# fallback to plane_node.hitpoint property if present
	if not launch_pt and "hitpoint" in plane_node:
		launch_pt = plane_node.hitpoint

	if launch_pt:
		_dbg_launch_line.points = PackedVector2Array([pos_plane, launch_pt])
	else:
		_dbg_launch_line.points = PackedVector2Array([])

	# firing range circle around ship (visualise enemy firing band)
	_dbg_set_circle(_dbg_firing_circle, pos_ship, FIRING_RANGE, debug_draw_segments)

	# avoid lines: show lines to planes in avoid list (and friendlies)
	var avoid_list = plane_node.friendlies
	var idx := 0
	for other in avoid_list:
		if other == plane_node:
			continue
		if idx >= _dbg_avoid_lines.size():
			# create more lines on demand
			var l = _dbg_create_line(debug_draw_colors["avoid"], debug_draw_line_width * 0.8)
			get_tree().get_current_scene().add_child(l)
			_dbg_avoid_lines.append(l)
		var other_pos = other.global_position
		_dbg_avoid_lines[idx].points = PackedVector2Array([pos_plane, other_pos])
		idx += 1
	# clear remaining avoid lines
	for j in range(idx, _dbg_avoid_lines.size()):
		_dbg_avoid_lines[j].points = PackedVector2Array([])

# --- Cleanup debug nodes when this node is freed (optional but tidy) ---
func _debug_cleanup() -> void:
	if not debug_draw:
		return
	for node in [_dbg_target_line, _dbg_approach_line, _dbg_launch_line, _dbg_firing_circle] + _dbg_avoid_lines:
		if node and node.is_inside_tree():
			node.queue_free()
	_dbg_target_line = null
	_dbg_approach_line = null
	_dbg_launch_line = null
	_dbg_firing_circle = null
	_dbg_avoid_lines.clear()

func _exit_tree() -> void:
	_debug_cleanup()
