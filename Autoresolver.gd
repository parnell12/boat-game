# autoresolve_full.gd
extends Node

var doctrine := AutoresolveDoctrine.new()
signal battle_resolved(summary: Dictionary)
# =========================
# Config and RNG
# =========================
const DEFAULT_TICKS = 1800
const DEFAULT_TICK_SECONDS = 1.0
const TORPEDO_SPEED_DEFAULT = 20.0
const UNCERTAINTY_MAX_RADIUS = 200.0
var RNG := RandomNumberGenerator.new()

# Formation spacing constants (tune to taste)
const FORMATION_SPACING_FORWARD = 300.0
const FORMATION_SPACING_LATERAL = 180.0
const FORMATION_REAR_OFFSET = -400.0
const FORMATION_CAPITAL_OFFSET = -100.0
const FORMATION_ESCORT_OFFSET = 200.0
# Ship movement dispersion
const SHIP_ROLL_ERROR_DEG = 1
const SHIP_PITCH_ERROR_DEG = 0.30
const SHIP_YAW_ERROR_DEG = 0.08

const SHIP_MOTION_DISPERSION_MULTIPLIER = 1.0

# =========================
# Weapon, Ship, Fleet classes
# =========================
class Weapon:
	var name: String = ""
	var weapon_range: float = 0.0
	var damage: float = 0.0
	var ap: float = 0.0
	var accuracy: float = 0.8
	# optional torpedo speed override
	var torpedo_speed: float = 0.0
	var reload_time: float = 1.0
	var next_fire_time: float = 0.0
	# firing solution computer integration
	var solution_computer = null
	var range_table: Array = []
	var uncertainty_factor: float = 0.0

	var has_arc_limit: bool = false
	var min_yaw: float = -PI
	var max_yaw: float = PI

class Sim_Ship:
	var id: String = ""
	var type: String = "" # e.g., "carrier", "battleship", "destroyer", "sub"
	var speed: float = 0.0
	var size: int = 1
	var armour: float = 0.0
	var hp: int = 100
	var max_hp: int = 100
	var guns: Array = [] # Weapon[]
	var torpedoes: Array = [] # Weapon[]
	var depth_charges: Array = [] # Weapon[]
	var flight_deck: Array = [] # ints per sortie wave (planes per squadron)
	var value: float = 1.0
	var is_sub: bool = false
	var retreating: bool = false
	var directive: Dictionary = {} 
	var mind: Dictionary = {}

	# Positioning and formation
	var position: Vector2 = Vector2.ZERO
	var prev_position: Vector2 = Vector2.ZERO
	var heading: Vector2 = Vector2(1, 0)
	var position_samples: Array = [] # Array of [Vector2, float_time] (newest first)
	var engagement_range: float = 100.0
	var torpedo_range: float = 120.0
	var torpedo_speed: float = TORPEDO_SPEED_DEFAULT
	var screening_priority: float = 1.0
	var formation_slot: Vector2 = Vector2.ZERO
	var formation_role: String = "" # "carrier", "capital", "escort"

	func record_sample(sim_time: float) -> void:
		position_samples.push_front([position, sim_time])
		if position_samples.size() > 5:
			position_samples.resize(5)

	func is_alive() -> bool:
		return hp > 0

	func hp_fraction() -> float:
		if max_hp <= 0:
			return 0.0
		return float(hp) / float(max_hp)

class Sim_Fleet:
	var name: String = ""
	var team_id: int = 0
	var ships: Array = [] # Ship[]
	var retreat_threshold: float = 0.15
	var formation_center: Vector2 = Vector2.ZERO
	var formation_heading: Vector2 = Vector2(1, 0)
	var objective: String = "destroy_all" 
	var objective_data: Dictionary = {}
	func alive_ships() -> Array:
		var out = []
		for s in ships:
			if s.is_alive():
				out.append(s)
		return out

	func fleet_value() -> float:
		var v = 0.0
		for s in ships:
			if s.is_alive():
				v += s.value
		return v

	func avg_speed() -> float:
		var total = 0.0
		var count = 0
		for s in ships:
			if s.is_alive():
				total += s.speed
				count += 1
		return total / count if count > 0 else 0.0

# =========================
# Torpedo event
# =========================
class TorpedoEvent:
	var id: int = 0
	var attacker_fleet = null
	var attacker_ship = null
	var target_fleet = null
	var target_ship = null
	var launch_pos: Vector2 = Vector2.ZERO
	var target_pos: Vector2 = Vector2.ZERO
	var travel_ticks: int = 0
	var remaining_ticks: int = 0
	var weapon = null

class ShellEvent:
	var attacker_id: String = ""
	var target_ship: Sim_Ship = null
	var weapon: Weapon = null

	var aim_position: Vector2 = Vector2.ZERO
	var launch_position: Vector2 = Vector2.ZERO

	var launch_time: float = 0.0
	var impact_time: float = 0.0

	var base_accuracy: float = 0.5
	var range_factor: float = 0.0
	var attacker_speed: float = 0.0

func _init() -> void:
	doctrine.seconds_per_tick = DEFAULT_TICK_SECONDS
# =========================
# Firing solution helpers (mirrors firing_solution_computer)
# =========================
func _estimate_target_velocity_from_samples(samples: Array) -> Vector2:
	if samples.size() < 2:
		return Vector2.ZERO
	var s1 = samples[0]
	var s2 = samples[1]
	var dt = float(s2[1] - s1[1])
	if is_zero_approx(dt):
		return Vector2.ZERO
	return (s2[0] - s1[0]) / dt

func _interpolate_range_table(range_table: Array, target_range: float) -> Dictionary:
	if range_table.is_empty():
		return {"time": 0.0, "elev": 0.0}
	var lower_index = null
	var upper_index = null
	for i in range(range_table.size()):
		var d = range_table[i].range
		if d <= target_range:
			lower_index = i
		if d >= target_range and upper_index == null:
			upper_index = i
	if lower_index != null and upper_index != null and lower_index != upper_index:
		var lower_entry = range_table[lower_index]
		var upper_entry = range_table[upper_index]
		var denom := float(upper_entry.range - lower_entry.range)
		var t = 0.0 if is_zero_approx(denom) else (target_range - lower_entry.range) / denom
		return {
			"time": lerp(lower_entry.time, upper_entry.time, t),
			"elev": lerp(lower_entry.angle, upper_entry.angle, t)
		}
	elif lower_index != null:
		var e = range_table[lower_index]
		return {"time": e.time, "elev": e.angle}
	elif upper_index != null:
		var e = range_table[upper_index]
		return {"time": e.time, "elev": e.angle}
	return {"time": 0.0, "elev": 0.0}

func _random_point_in_circle(radius: float) -> Vector2:
	var angle := RNG.randf() * TAU
	var r := sqrt(RNG.randf()) * radius
	return Vector2(cos(angle), sin(angle)) * r

func _ship_motion_scatter(
	ship: Sim_Ship,
	aim_position: Vector2
) -> Vector2:

	var to_target := aim_position - ship.position
	var target_range := to_target.length()

	if target_range <= 0.0:
		return Vector2.ZERO

	var firing_direction := to_target.normalized()
	var lateral_direction := Vector2(
		-firing_direction.y,
		firing_direction.x
	)

	# Angle between ship heading and firing direction
	var relative_angle := angle_difference(
		ship.heading.angle(),
		firing_direction.angle()
	)

	# Roll has greatest influence when firing broadside.
	var roll_influence := absf(sin(relative_angle))

	# Pitch has greatest influence when firing fore or aft.
	var pitch_influence := absf(cos(relative_angle))

	var elevation_error_deg := (
		RNG.randfn(0.0, SHIP_ROLL_ERROR_DEG) * roll_influence
		+
		RNG.randfn(0.0, SHIP_PITCH_ERROR_DEG) * pitch_influence
	)

	var bearing_error_deg := RNG.randfn(
		0.0,
		SHIP_YAW_ERROR_DEG
	)

	var range_error := target_range * tan(
		deg_to_rad(elevation_error_deg)
	)

	var lateral_error := target_range * tan(
		deg_to_rad(bearing_error_deg)
	)

	return (
		firing_direction * range_error
		+
		lateral_direction * lateral_error
	) * SHIP_MOTION_DISPERSION_MULTIPLIER

func _compute_gun_solution(ship: Sim_Ship, target: Sim_Ship, gun: Weapon, sim_time: float) -> Dictionary:
	var samples := target.position_samples
	var vel := Vector2.ZERO
	var target_pos := target.position

	if samples.size() >= 2:
		vel = _estimate_target_velocity_from_samples(samples)
		target_pos = samples[0][0]
	elif target.prev_position != Vector2.ZERO and target.prev_position != target.position:
		vel = (target.position - target.prev_position) / DEFAULT_TICK_SECONDS

	var table: Array = gun.range_table
	if table.is_empty() and gun.solution_computer != null and gun.solution_computer.range_table is Array:
		table = gun.solution_computer.range_table

	var uncertainty: float = gun.uncertainty_factor
	if gun.solution_computer != null:
		uncertainty = float(gun.solution_computer.uncertainty_factor)

	# Initial range prediction at +5.0s (matches firing_solution_computer.compute_solution)
	var predicted := target_pos + vel * 5.0
	var target_range := (predicted - ship.position).length()

	var interp := _interpolate_range_table(table, target_range)
	var time_to_impact := float(interp.get("time", 0.0))
	if time_to_impact <= 0.0 and gun.weapon_range > 0.0:
		# Fallback time-of-flight estimate if table has no time entry
		time_to_impact = (target.position - ship.position).length() / maxf(1.0, gun.weapon_range * 0.25)

	# Refine predicted position using interpolated flight time
	predicted = target_pos + vel * time_to_impact

	# Existing firing solution uncertainty
	var scatter_offset := Vector2.ZERO

	if uncertainty > 0.0:
		var radius := uncertainty * UNCERTAINTY_MAX_RADIUS
		scatter_offset = _random_point_in_circle(radius)

	# Additional uncertainty caused by ship movement
	var motion_scatter := _ship_motion_scatter(
		ship,
		predicted
	)

	# Combine independent errors
	predicted += scatter_offset + motion_scatter

	var rel_vec := predicted - ship.position

	return {
		"rotation": rel_vec.angle(),
		"elevation": interp.get("elev", 0.0),
		"time_to_impact": time_to_impact,
		"predicted_target": predicted,
		"scatter_radius": uncertainty * UNCERTAINTY_MAX_RADIUS if uncertainty > 0.0 else 0.0,
		"sim_time": sim_time
	}

func _solution_miss_penalty(aim_pos: Vector2, target: Sim_Ship, uncertainty: float) -> float:
	if uncertainty <= 0.0:
		return 1.0
	var aim_error := aim_pos.distance_to(target.position)
	# ~15% of hull length in metres gives a realistic hit radius (~15m for a 100m ship)
	var hit_radius := clampf(float(target.size) * 0.15, 4.0, 45.0)
	if aim_error <= hit_radius:
		return 1.0
	var excess := (aim_error - hit_radius) / maxf(15.0, hit_radius * 2.0)
	return clampf(1.0 / (1.0 + excess * excess), 0.03, 1.0)
	
# =========================
# Utility functions
# =========================

func _is_angle_in_arc(rel_angle: float, min_a: float, max_a: float) -> bool:
	# Normalizes relative angle into [-PI, PI] and checks against [min_a, max_a].
	var a := wrapf(rel_angle, -PI, PI)
	var lo := wrapf(min_a, -PI, PI)
	var hi := wrapf(max_a, -PI, PI)
	if lo <= hi:
		return a >= lo and a <= hi
	# Wraps across +/-PI boundary
	return a >= lo or a <= hi

func can_gun_fire_at(ship: Sim_Ship, gun: Weapon, target_pos: Vector2) -> bool:
	if not gun.has_arc_limit:
		return true
	var to_target := target_pos - ship.position
	if to_target.length_squared() <= 0.0001:
		return true
	var ship_yaw := ship.heading.angle()
	var aim_yaw := to_target.angle()
	var rel_yaw := angle_difference(ship_yaw, aim_yaw)
	return _is_angle_in_arc(rel_yaw, gun.min_yaw, gun.max_yaw)

func distance(a: Vector2, b: Vector2) -> float:
	return a.distance_to(b)

func hit_chance(base: float, attacker_speed: float, target_speed: float, range_factor: float, target_size: float) -> float:
	var speed_factor = clamp(1.0 - (target_speed - attacker_speed) * 0.02, 0.5, 1.2)
	# Calibrated for target_size in metres (~100m -> ~1.15x)
	var size_factor = clamp(0.85 + target_size * 0.003, 0.5, 1.5)
	return clamp(base * speed_factor * range_factor * size_factor, 0.01, 0.99)

func apply_damage(target: Sim_Ship, dmg: float, ap: float) -> int:
	var armour_diff = target.armour - ap
	var reduction = clamp(armour_diff * 0.05, -0.5, 0.9)
	var effective = dmg * (1.0 - reduction)
	var applied = max(1, int(round(effective)))
	target.hp -= applied
	return applied

func _record_event(
	tick: int,
	event_type: String,
	battle_log: Array,
	tick_events: Array,
	log_text: String,
	data: Dictionary = {}
) -> void:
	battle_log.append(log_text)
	var ev := {
		"tick": tick,
		"type": event_type,
		"text": log_text
	}
	for k in data.keys():
		ev[k] = data[k]
	tick_events.append(ev)

# =========================
# Formation assignment and movement
# =========================
func assign_formation_slots(fleet: Sim_Fleet) -> void:
	var carriers = []
	var capitals = []
	var escorts = []
	for s in fleet.ships:
		if s.type == "CV":
			carriers.append(s)
			s.formation_role = "carrier"
		elif s.type == "BB" or s.type == "CA" or s.type == "BC":
			capitals.append(s)
			s.formation_role = "capital"
		else:
			escorts.append(s)
			s.formation_role = "escort"
		match s.formation_role:
			"escort":
				s.screening_priority = 1.0
			"capital":
				s.screening_priority = 0.4
			"carrier":
				s.screening_priority = 0.2
	var place_row = func (list_ships: Array, forward_offset: float, lateral_spacing: float) -> void:
		var n = list_ships.size()
		for i in range(n):
			var idx = i - (n - 1) / 2.0
			var lateral = idx * lateral_spacing
			var slot = fleet.formation_center + fleet.formation_heading.rotated(deg_to_rad(90)) * lateral + fleet.formation_heading * forward_offset
			list_ships[i].formation_slot = slot
	place_row.call(escorts, FORMATION_ESCORT_OFFSET, FORMATION_SPACING_LATERAL)
	place_row.call(capitals, FORMATION_CAPITAL_OFFSET, FORMATION_SPACING_LATERAL)
	place_row.call(carriers, FORMATION_REAR_OFFSET, FORMATION_SPACING_LATERAL)

func _move_ship_toward(ship: Sim_Ship, destination: Vector2, max_dist: float) -> void:
	var delta := destination - ship.position
	var dist := delta.length()
	if dist <= 0.001 or max_dist <= 0.0:
		return
	var step := minf(max_dist, dist)
	var dir := delta / dist
	ship.prev_position = ship.position
	ship.position += dir * step
	ship.heading = dir

func maintain_formation_and_move(ship: Sim_Ship, max_move: float) -> void:
	var desired = ship.formation_slot
	var jitter = Vector2(RNG.randf_range(-1, 1), RNG.randf_range(-1, 1)) * 0.5
	desired += jitter
	var to_slot = desired - ship.position
	if to_slot.length() > 1.0:
		_move_ship_toward(ship, desired, max_move)

# =========================
# Geometry helper
# =========================
func closest_point_on_segment(a: Vector2, b: Vector2, s_pos: Vector2):
	var seg = b - a
	var seg_len_sq = seg.length_squared()
	if seg_len_sq < 0.000001:
		return null
	var t = (s_pos - a).dot(seg) / seg_len_sq
	if t < 0.0 or t > 1.0:
		return null
	return a + seg * t

func is_between_line(a: Vector2, b: Vector2, s_pos: Vector2, max_dist: float) -> bool:
	var closest = closest_point_on_segment(a, b, s_pos)
	if closest == null:
		return false
	return distance(closest, s_pos) <= max_dist

# =========================
# Target selection with screening penalty
# =========================
func choose_target(attacker: Sim_Ship, enemy_fleets: Array) -> Dictionary:
	var best = {}
	var best_score = -INF
	for fleet in enemy_fleets:
		for s in fleet.alive_ships():
			var dist = distance(attacker.position, s.position)
			var range_penalty = 1.0
			if dist > attacker.engagement_range:
				range_penalty *= 0.4 
			if dist > attacker.torpedo_range:
				range_penalty *= 0.6
			var dps_est = 0.0
			for g in s.guns:
				dps_est += g.damage * g.accuracy
			var score = (s.value * 1.0 + dps_est * 0.5 + s.size * 0.2) * range_penalty
			score *= 1.0 + (1.0 - s.hp_fraction()) * 0.3
			var screening_penalty = 1.0
			for sc in fleet.alive_ships():
				if sc.formation_role == "escort" and is_between_line(attacker.position, s.position, sc.position, 12.0):
					screening_penalty *= 0.6
			score *= screening_penalty
			if score > best_score:
				best_score = score
				best = {"ship": s, "fleet": fleet, "dist": dist}
	return best

# =========================
# Ship action and carrier sorties
# =========================
func ship_prepare_and_act(
	tick: int,
	ship: Sim_Ship,
	acting_fleet: Sim_Fleet,
	enemies: Array,
	battle_log: Array,
	tick_events: Array,
	shell_events: Array,
	torpedo_events: Array,
	next_torpedo_id: Array
) -> void:
	if ship.formation_slot == Vector2.ZERO:
		assign_formation_slots(acting_fleet)   # still sets formation_role for screening
	var target_info = choose_target(ship, enemies)
	doctrine.move_ship(ship, tick, torpedo_events, enemies, target_info.get("ship"))
	if target_info == {}:
		return
	if target_info == {}:
		return
	var target = target_info.ship
	var sim_time := float(tick) * DEFAULT_TICK_SECONDS

	# Guns
	for g in ship.guns:
		if sim_time < g.next_fire_time:
			continue

		var gun_range: float = g.weapon_range if g.weapon_range > 0.0 else ship.engagement_range

		if ship.position.distance_to(target.position) > gun_range:
			continue

		var solution := _compute_gun_solution(ship, target, g, sim_time)

		var aim_pos: Vector2 = solution["predicted_target"]

		if not can_gun_fire_at(ship, g, aim_pos):
			continue

		var range_factor: float = clampf(
			1.0 - (ship.position.distance_to(aim_pos) / maxf(1.0, gun_range)) * 0.5,
			0.5,
			1.0
		)

		var shell := ShellEvent.new()

		shell.attacker_id = ship.id
		shell.target_ship = target
		shell.weapon = g

		shell.launch_position = ship.position
		shell.aim_position = aim_pos

		shell.launch_time = sim_time
		shell.impact_time = sim_time + maxf(
			0.0,
			float(solution["time_to_impact"])
		)

		shell.base_accuracy = g.accuracy
		shell.range_factor = range_factor
		shell.attacker_speed = ship.speed

		shell_events.append(shell)
		_record_event(
			tick,
			"gun_launch",
			battle_log,
			tick_events,
			"%s fires %s at %s" % [
				ship.id,
				g.name,
				target.id
			],
			{
				"source_id": ship.id,
				"target_id": target.id,
				"weapon": g.name,
				"launch_pos": ship.position,
				"aim_pos": aim_pos,
				"impact_time": shell.impact_time
			}
		)	
		g.next_fire_time = sim_time + maxf(
			DEFAULT_TICK_SECONDS,
			g.reload_time
		)
	if target.is_sub:
		for dc in ship.depth_charges:
			if distance(ship.position, target.position) <= dc.weapon_range:
				var range_factor = clamp(1.0 - (distance(ship.position, target.position) / dc.weapon_range), 0.2, 1.0)
				var hc = hit_chance(dc.accuracy, ship.speed, target.speed, range_factor, target.size)
				if RNG.randf() < hc:
					var applied = apply_damage(target, dc.damage, dc.ap)
					_record_event(
						tick,
						"dc_hit",
						battle_log,
						tick_events,
						"%s depth‑charges %s for %d" % [ship.id, target.id, applied],
						{
							"source_id": ship.id,
							"target_id": target.id,
							"weapon": dc.name,
							"damage": applied,
							"pos": target.position
						}
					)
					if not target.is_alive():
						_record_event(
							tick,
							"sunk",
							battle_log,
							tick_events,
							"%s is destroyed by depth charges" % target.id,
							{
								"target_id": target.id,
								"cause": "depth_charge",
								"pos": target.position
							}
						)
						return

	# torpedoes: launch as events if within torpedo_range
	for t in ship.torpedoes:
		if distance(ship.position, target.position) <= ship.torpedo_range:
			var dist = distance(ship.position, target.position)
			var torp_speed = t.torpedo_speed if t.torpedo_speed > 0 else ship.torpedo_speed
			torp_speed = torp_speed if torp_speed > 0 else TORPEDO_SPEED_DEFAULT
			var travel_time = maxi(1, int(ceil(dist / torp_speed)))
			var torp_id := int(next_torpedo_id[0])
			next_torpedo_id[0] = torp_id + 1
			var ev = TorpedoEvent.new()
			ev.id = torp_id
			ev.attacker_fleet = acting_fleet
			ev.attacker_ship = ship
			ev.target_fleet = target_info.fleet
			ev.target_ship = target
			ev.launch_pos = ship.position
			ev.target_pos = target.position
			ev.travel_ticks = travel_time
			ev.remaining_ticks = travel_time
			ev.weapon = t
			torpedo_events.append(ev)
			_record_event(
				tick,
				"torp_launch",
				battle_log,
				tick_events,
				"%s launches torpedo at %s travel %d" % [ship.id, target.id, travel_time],
				{
					"torpedo_id": torp_id,
					"source_id": ship.id,
					"target_id": target.id,
					"launch_pos": ev.launch_pos,
					"target_pos": ev.target_pos,
					"travel_ticks": travel_time
				}
			)

	# carrier sorties
	if ship.flight_deck.size() > 0:
		carrier_sortie(tick, ship, enemies, battle_log, tick_events)

func carrier_sortie(tick: int, attacker: Sim_Ship, enemy_fleets: Array, battle_log: Array, tick_events: Array) -> void:
	if attacker.flight_deck.size() == 0:
		return
	var best_fleet = null
	var best_val = -1.0
	for f in enemy_fleets:
		var v = f.fleet_value()
		if v > best_val:
			best_val = v
			best_fleet = f
	if best_fleet == null:
		return
	for planes in attacker.flight_deck:
		if planes <= 0:
			continue
		var target_info = choose_target(attacker, [best_fleet])
		if target_info == {}:
			continue
		var target = target_info.ship
		var base_acc = 0.4 + clamp(planes * 0.02, 0.0, 0.4)
		if RNG.randf() < base_acc:
			var dmg = planes * 4
			var applied = apply_damage(target, dmg, 2)
			_record_event(
				tick,
				"sortie",
				battle_log,
				tick_events,
				"%s carrier sortie damages %s for %d" % [attacker.id, target.id, applied],
				{
					"source_id": attacker.id,
					"target_id": target.id,
					"planes": planes,
					"damage": applied,
					"pos": target.position
				}
			)
			if not target.is_alive():
				_record_event(
					tick,
					"sunk",
					battle_log,
					tick_events,
					"%s is sunk by carrier strike" % target.id,
					{
						"target_id": target.id,
						"cause": "carrier_sortie",
						"pos": target.position
					}
				)
				return

func process_shell_events(
	tick: int,
	battle_log: Array,
	tick_events: Array,
	shell_events: Array
) -> Array:
	
	var remaining: Array = []
	var sim_time: float = float(tick) * DEFAULT_TICK_SECONDS

	for shell in shell_events:

		if sim_time < shell.impact_time:
			remaining.append(shell)
			continue

		var target: Sim_Ship = shell.target_ship

		if target == null or not target.is_alive():
			continue

		var aim_error: float = shell.aim_position.distance_to(
			target.position
		)

		var hit_radius: float = clampf(
			float(target.size) * 0.15,
			4.0,
			45.0
		)

		var scatter_factor: float = 1.0

		if aim_error < hit_radius:

			var applied: int = apply_damage(
				target,
				shell.weapon.damage,
				shell.weapon.ap
			)

			_record_event(
				tick,
				"gun_hit",
				battle_log,
				tick_events,
				"%s hits %s with %s for %d" % [
					shell.attacker_id,
					target.id,
					shell.weapon.name,
					applied
				],
				{
					"source_id": shell.attacker_id,
					"target_id": target.id,
					"weapon": shell.weapon.name,
					"damage": applied,
					"aim_pos": shell.aim_position,
					"target_pos": target.position,
					"aim_error": aim_error
				}
			)

			if not target.is_alive():

				_record_event(
					tick,
					"sunk",
					battle_log,
					tick_events,
					"%s is sunk" % target.id,
					{
						"target_id": target.id,
						"cause": "gun",
						"pos": target.position
					}
				)

		else:

			_record_event(
				tick,
				"gun_miss",
				battle_log,
				tick_events,
				"%s misses %s with %s" % [
					shell.attacker_id,
					target.id,
					shell.weapon.name
				],
				{
					"source_id": shell.attacker_id,
					"target_id": target.id,
					"weapon": shell.weapon.name,
					"aim_pos": shell.aim_position,
					"target_pos": target.position,
					"pos": shell.aim_position,
					"aim_error": aim_error
				}
			)
	return remaining

# =========================
# Torpedo processing and screening
# =========================
func process_torpedo_events(tick: int, fleets: Array, battle_log: Array, tick_events: Array, torpedo_events: Array) -> Array:
	var remaining = []
	for ev in torpedo_events:
		ev.remaining_ticks -= 1
		if ev.target_ship != null and ev.target_ship.is_alive():
			ev.target_pos = ev.target_ship.position
		if ev.remaining_ticks > 0:
			remaining.append(ev)
			continue

		var intercepted = false
		var potential_screeners = []
		for s in ev.target_fleet.alive_ships():
			if s == ev.target_ship:
				continue
			var screen_radius = 10.0 + s.size * 5.0
			if is_between_line(ev.launch_pos, ev.target_pos, s.position, screen_radius):
				potential_screeners.append({"ship": s, "screen_radius": screen_radius})

		for entry in potential_screeners:
			var s = entry.ship
			var screen_radius = entry.screen_radius
			var d_to_torp = distance(s.position, ev.target_pos)
			var proximity_factor = clamp(1.0 - (d_to_torp / screen_radius), 0.0, 1.0) if screen_radius > 0 else 0.0
			var size_factor = clamp(0.5 + s.size * 0.2, 0.5, 2.0)
			var base_intercept = 0.15 * s.screening_priority
			if s.formation_role == "escort":
				base_intercept += 0.25
			var intercept_chance = clamp(base_intercept + proximity_factor * 0.5 * size_factor, 0.05, 0.95)
			if RNG.randf() < intercept_chance:
				var applied = apply_damage(s, ev.weapon.damage * 0.8, ev.weapon.ap + 2)
				var aimed_id = ev.target_ship.id if ev.target_ship else "unknown"
				_record_event(
					tick,
					"torp_intercept",
					battle_log,
					tick_events,
					"%s intercepts torpedo aimed at %s and takes %d" % [s.id, aimed_id, applied],
					{
						"torpedo_id": ev.id,
						"source_id": ev.attacker_ship.id if ev.attacker_ship else "",
						"screener_id": s.id,
						"target_id": aimed_id,
						"damage": applied,
						"pos": s.position
					}
				)
				if not s.is_alive():
					_record_event(
						tick,
						"sunk",
						battle_log,
						tick_events,
						"%s is sunk while screening" % s.id,
						{
							"target_id": s.id,
							"cause": "torpedo_intercept",
							"pos": s.position
						}
					)
				intercepted = true
				break

		if intercepted:
			continue

		if ev.target_ship != null and ev.target_ship.is_alive():
			var hc = hit_chance(ev.weapon.accuracy * 0.7, ev.attacker_ship.speed, ev.target_ship.speed, 1.0, ev.target_ship.size)
			hc *= doctrine.torpedo_hit_multiplier(ev.target_ship)
			if RNG.randf() < hc:
				var torp_dmg = ev.weapon.damage * (1.0 + ev.target_ship.size * 0.25)
				var applied = apply_damage(ev.target_ship, torp_dmg, ev.weapon.ap + 5)
				_record_event(
					tick,
					"torp_hit",
					battle_log,
					tick_events,
					"%s torpedo hits %s for %d" % [ev.attacker_ship.id, ev.target_ship.id, applied],
					{
						"torpedo_id": ev.id,
						"source_id": ev.attacker_ship.id,
						"target_id": ev.target_ship.id,
						"damage": applied,
						"pos": ev.target_ship.position
					}
				)
				if not ev.target_ship.is_alive():
					_record_event(
						tick,
						"sunk",
						battle_log,
						tick_events,
						"%s is sunk by torpedo" % ev.target_ship.id,
						{
							"target_id": ev.target_ship.id,
							"cause": "torpedo",
							"pos": ev.target_ship.position
						}
					)
			else:
				_record_event(
					tick,
					"torp_miss",
					battle_log,
					tick_events,
					"Torpedo from %s misses %s" % [ev.attacker_ship.id, ev.target_ship.id],
					{
						"torpedo_id": ev.id,
						"source_id": ev.attacker_ship.id,
						"target_id": ev.target_ship.id,
						"pos": ev.target_pos
					}
				)
		else:
			_record_event(
				tick,
				"torp_no_target",
				battle_log,
				tick_events,
				"Torpedo from %s finds no valid target" % ev.attacker_ship.id,
				{
					"torpedo_id": ev.id,
					"source_id": ev.attacker_ship.id,
					"pos": ev.target_pos
				}
			)
	return remaining

# =========================
# Snapshot builders for animation
# =========================
func _build_ship_snapshots(fleets: Array) -> Array:
	var out: Array = []
	for f in fleets:
		for s in f.ships:
			out.append({
				"id": s.id,
				"team_id": f.team_id,
				"fleet_name": f.name,
				"type": s.type,
				"formation_role": s.formation_role,
				"position": s.position,
				"prev_position": s.prev_position,
				"heading": s.heading,
				"hp": s.hp,
				"max_hp": s.max_hp,
				"alive": s.is_alive(),
				"retreating": s.retreating
			})
	return out

func _build_torpedo_snapshots(torpedo_events: Array) -> Array:
	var out: Array = []
	for ev in torpedo_events:
		var progress := 0.0
		if ev.travel_ticks > 0:
			progress = clamp(1.0 - (float(ev.remaining_ticks) / float(ev.travel_ticks)), 0.0, 1.0)
		var current_pos = ev.launch_pos.lerp(ev.target_pos, progress)
		out.append({
			"id": ev.id,
			"attacker_id": ev.attacker_ship.id if ev.attacker_ship else "",
			"target_id": ev.target_ship.id if ev.target_ship else "",
			"team_id": ev.attacker_fleet.team_id if ev.attacker_fleet else -1,
			"launch_pos": ev.launch_pos,
			"current_pos": current_pos,
			"target_pos": ev.target_pos,
			"travel_ticks": ev.travel_ticks,
			"remaining_ticks": ev.remaining_ticks,
			"progress": progress
		})
	return out

# =========================
# Tick resolution and simulation
# =========================
func _sort_fleet_by_speed(a, b):
	return a.avg_speed() > b.avg_speed()

func teams_remaining(fleets: Array) -> PackedInt32Array:
	var teams = {}
	for f in fleets:
		if f.fleet_value() > 0:
			teams[f.team_id] = true
	var out = PackedInt32Array()
	for k in teams.keys():
		out.append(int(k))
	return out

func resolve_tick(
	tick: int,
	fleets: Array,
	battle_log: Array,
	tick_events: Array,
	shell_events: Array,
	torpedo_events: Array,
	next_torpedo_id: Array
) -> Array:
	var order = fleets.duplicate()
	order.sort_custom(self._sort_fleet_by_speed)
	var sim_time := float(tick) * DEFAULT_TICK_SECONDS
	for acting_fleet in order:
		if acting_fleet.fleet_value() <= 0:
			continue
		var enemies = []
		for f in fleets:
			if f == acting_fleet:
				continue
			if f.team_id == acting_fleet.team_id:
				continue
			if f.fleet_value() > 0:
				enemies.append(f)
		if enemies.size() == 0:
			continue
		advance_fleet_formation(acting_fleet, enemies)
		assign_formation_slots(acting_fleet)
		doctrine.plan_fleet(acting_fleet, enemies, tick)
		for ship in acting_fleet.alive_ships():
			ship_prepare_and_act(tick, ship, acting_fleet, enemies, battle_log, tick_events,shell_events, torpedo_events, next_torpedo_id)
		for ship in acting_fleet.ships:
			ship.record_sample(sim_time)
	var remaining_shells := process_shell_events(
		tick,
		battle_log,
		tick_events,
		shell_events
	)

	shell_events.clear()
	shell_events.append_array(remaining_shells)

	var torp_events = process_torpedo_events(
		tick,
		fleets,
		battle_log,
		tick_events,
		torpedo_events
	)
	
	return[torp_events, shell_events]

func simulate_battle(real_fleets: Array, location = Vector2(0, 0), options: Dictionary = {}) -> Dictionary:
	var sim_fleets = []
	if location == Vector2(0, 0):
		for fleet in real_fleets:
			location += fleet.global_position
		if real_fleets.size() > 0:
			location = location / real_fleets.size()
	for fleet in real_fleets:
		sim_fleets.append(make_sim_fleet(fleet, location))

	var ticks = int(options["ticks"]) if options.has("ticks") else DEFAULT_TICKS
	var retreat_enabled = bool(options["retreat_enabled"]) if options.has("retreat_enabled") else false
	var battle_log: Array = []
	var frames: Array = []

	if options.has("seed"):
		RNG.seed = int(options["seed"])
	else:
		RNG.randomize()

	var initial_values = {}
	for f in sim_fleets:
		initial_values[f.name] = f.fleet_value()

	var shell_events: Array = []
	var torpedo_events: Array = []
	var next_torpedo_id: Array = [1]
	var storetick = 0

	for tick in range(ticks):
		storetick += 1
		var tick_events: Array = []
		var events = resolve_tick(tick, sim_fleets, battle_log, tick_events, shell_events,torpedo_events, next_torpedo_id)
		torpedo_events = events[0]
		shell_events = events[1]

		if retreat_enabled:
			for f in sim_fleets:
				var init_val = initial_values.get(f.name, 0.0)
				if init_val > 0 and f.fleet_value() / init_val <= f.retreat_threshold:
					for s in f.ships:
						if s.is_alive():
							s.hp = 0
							s.retreating = true
					_record_event(
						tick,
						"retreat",
						battle_log,
						tick_events,
						"%s retreats at tick %d" % [f.name, tick],
						{
							"fleet_name": f.name,
							"team_id": f.team_id,
							"pos": f.formation_center
						}
					)

		frames.append({
			"tick": tick,
			"ships": _build_ship_snapshots(sim_fleets),
			"torpedoes": _build_torpedo_snapshots(torpedo_events),
			"shells": _build_shell_snapshots(
				shell_events,
				float(tick + 1) * DEFAULT_TICK_SECONDS
			),
			"events": tick_events
		})

		var teams = teams_remaining(sim_fleets)
		if teams.size() <= 1:
			break

	var summary = {
		"ticks": storetick,
		"log": battle_log,
		"frames": frames,
		"sim_fleets": []
	}
	for f in sim_fleets:
		var survivors = []
		for s in f.ships:
			if s.is_alive():
				survivors.append({"id": s.id, "hp": s.hp, "type": s.type})
		summary["sim_fleets"].append({
			"name": f.name,
			"team_id": f.team_id,
			"initial_value": initial_values.get(f.name, 0.0),
			"remaining_value": f.fleet_value(),
			"survivors": survivors
		})
	var remaining_teams = teams_remaining(sim_fleets)
	summary["winning_team"] = remaining_teams[0] if remaining_teams.size() == 1 else -1
	emit_signal("battle_resolved", summary)
	return summary

# =========================
# Example helper to create a simple fleet (for testing)
# =========================
func make_sim_fleet(fleet, location) -> Sim_Fleet:
	print(fleet, " engaged")
	var f = Sim_Fleet.new()
	f.name = fleet.name
	f.team_id = fleet.team
	f.formation_center = (fleet.global_position - location)*2000
	f.formation_heading = (location - fleet.global_position).normalized()
	if f.formation_heading == Vector2.ZERO:
		f.formation_heading = Vector2(1, 0)
	for d in fleet.shipsIncluded:
		var s = Sim_Ship.new()
		s.id = str(d.name)
		s.type = d.shipClass
		s.speed = d.maxSpeed
		s.size = d.length
		if d.shipClass == "SS":
			s.is_sub = true
		s.armour = d.armour
		s.hp = d.hp
		s.max_hp = s.hp
		s.position = f.formation_center
		s.prev_position = s.position
		s.heading = f.formation_heading
		s.record_sample(0.0)

		s.guns = []
		for gunTurret in d.guns:
			for gun in gunTurret.guns:
				var sim_gun = Weapon.new()
				for control in d.firing_solution_computers:
					if control != null and control.gun_type != null and control.gun_type.resource_path.get_file().trim_suffix('.tres') == gun.gun_name:
						sim_gun.weapon_range = control.firing_range if control.firing_range != null else 2000
						sim_gun.solution_computer = control
						if control.range_table is Array:
							sim_gun.range_table = control.range_table.duplicate()
						sim_gun.uncertainty_factor = float(control.uncertainty_factor)
				sim_gun.ap = gun.apHeuristic
				sim_gun.name = gun.gun_name
				sim_gun.damage = gun.shellRes.damage
				sim_gun.reload_time = maxf(0.0, float(gun.loadTime))
				sim_gun.next_fire_time = 0.0
				sim_gun.min_yaw = deg_to_rad(gunTurret.min_rotation_deg)
				sim_gun.max_yaw = deg_to_rad(gunTurret.max_rotation_deg)
				sim_gun.has_arc_limit = (sim_gun.max_yaw - sim_gun.min_yaw) < TAU - 0.01
				s.guns.append(sim_gun)

		s.torpedoes = []
		for tube in d.torpedo_tubes:
			if tube.torpedoRes == null:
				continue
			var sim_torp = Weapon.new()
			sim_torp.name = tube.torpedo_scene.name
			sim_torp.damage = tube.torpedo_scene.damage
			sim_torp.ap = 1
			sim_torp.weapon_range = tube.torpedo_scene.max_range
			sim_torp.accuracy = 1
			sim_torp.torpedo_speed = tube.torpedo_scene.max_speed
			s.torpedoes.append(sim_torp)

		s.depth_charges = []
		for dc in d.depth_charge_throwers:
			var sim_dc = Weapon.new()
			sim_dc.name = dc.name
			sim_dc.damage = dc.damage
			sim_dc.ap = dc.ap
			sim_dc.weapon_range = dc.range
			sim_dc.accuracy = dc.accuracy
			s.depth_charges.append(sim_dc)

		s.flight_deck = []
		var flight_deck_node = d.get_node_or_null("FlightDeck")
		if flight_deck_node and flight_deck_node.squadron_plane_resources:
			for squadron in flight_deck_node.squadron_plane_resources:
				s.flight_deck.append(squadron.size())

		s.engagement_range = 0.0
		for g in s.guns:
			s.engagement_range = max(s.engagement_range, g.weapon_range)
		if s.engagement_range <= 0.0:
			s.engagement_range = 100.0

		s.torpedo_range = 0.0
		for t in s.torpedoes:
			s.torpedo_range = max(s.torpedo_range, t.weapon_range)
		if s.torpedo_range <= 0.0:
			s.torpedo_range = 120.0

		s.value = s.max_hp * 0.01 + s.guns.size() * 2.0 + s.depth_charges.size() * 0.5
		if s.flight_deck.size() > 0:
			s.value += 5.0

		f.ships.append(s)
	assign_formation_slots(f)
	for s in f.ships:
		s.position = s.formation_slot
		s.prev_position = s.position
		s.position_samples.clear()
		s.record_sample(0.0)
	return f

# Tactical movement tuning constants
const TACTICAL_SUPERIORITY_CLOSE_RATIO = 1.5
const TACTICAL_WEAK_STANDOFF_RATIO = 0.65
const TACTICAL_CRUISE_SPEED_FACTOR = 0.75
const TACTICAL_CIRCLE_WEIGHT = 0.75

func _compute_enemy_centroid(enemies: Array) -> Dictionary:
	var sum_pos := Vector2.ZERO
	var count := 0
	var total_val := 0.0
	for f in enemies:
		total_val += f.fleet_value()
		for s in f.alive_ships():
			sum_pos += s.position
			count += 1
	if count == 0:
		return { "valid": false, "pos": Vector2.ZERO, "value": total_val }
	return { "valid": true, "pos": sum_pos / float(count), "value": total_val }

func _desired_combat_range(fleet: Sim_Fleet, strength_ratio: float) -> float:
	var alive := fleet.alive_ships()
	if alive.is_empty():
		return 100.0
	var sum_range := 0.0
	for s in alive:
		var effective_r = s.engagement_range
		if s.torpedoes.size() > 0:
			effective_r = maxf(effective_r, s.torpedo_range * 0.85)
		sum_range += effective_r
	var base_range := maxf(30.0, sum_range / float(alive.size()))

	if strength_ratio >= TACTICAL_SUPERIORITY_CLOSE_RATIO:
		# Much stronger: press in closer to maximize gun/torpedo hits
		return base_range * 0.45
	elif strength_ratio <= TACTICAL_WEAK_STANDOFF_RATIO:
		# Outmatched: keep maximum safe standoff near outer range
		return base_range * 0.95
	else:
		# Even match: hold moderate standoff while maneuvering
		return base_range * 0.80

func advance_fleet_formation(fleet: Sim_Fleet, enemies: Array) -> void:
	var enemy_info := _compute_enemy_centroid(enemies)
	if not enemy_info["valid"]:
		return

	var enemy_center: Vector2 = enemy_info["pos"]
	var to_enemy := enemy_center - fleet.formation_center
	var dist := to_enemy.length()
	if dist <= 0.001:
		return

	var radial_dir := to_enemy / dist
	var own_val := fleet.fleet_value()
	var enemy_val: float = maxf(0.001, float(enemy_info["value"]))
	var strength_ratio := own_val / enemy_val
	var is_much_stronger := strength_ratio >= TACTICAL_SUPERIORITY_CLOSE_RATIO

	var target_range := _desired_combat_range(fleet, strength_ratio)

	# Choose a consistent circling direction per fleet so formations wheel cleanly
	var flank_sign := 1.0 if (fleet.team_id % 2 == 0) else -1.0
	var tangent_dir := Vector2(-radial_dir.y, radial_dir.x) * flank_sign

	# Radial pull/push to reach and maintain tactical standoff range
	var radial_weight := 0.0
	var range_error := dist - target_range
	if range_error > 8.0:
		radial_weight = clampf(range_error / maxf(40.0, target_range), 0.35, 1.0)
	elif range_error < -8.0 and not is_much_stronger:
		# Back off gently if pushed inside preferred standoff when not dominant
		radial_weight = -clampf(absf(range_error) / maxf(40.0, target_range), 0.2, 0.65)

	# Circle more strongly once within 1.4x target range; prioritize closing when far or dominant
	var circle_weight := 0.0
	if dist <= target_range * 1.45:
		circle_weight = TACTICAL_CIRCLE_WEIGHT * (0.5 if is_much_stronger else 1.0)
	else:
		circle_weight = TACTICAL_CIRCLE_WEIGHT * 0.25

	var move_dir := radial_dir * radial_weight + tangent_dir * circle_weight
	if move_dir.length_squared() <= 0.0001:
		move_dir = tangent_dir
	else:
		move_dir = move_dir.normalized()

	# Face toward the enemy while moving along the tactical course
	if is_much_stronger and dist > target_range * 1.25:
		fleet.formation_heading = radial_dir
	else:
		fleet.formation_heading = tangent_dir

	# Moderate cruise speed when circling/maintaining range; full speed when closing in
	var avg_spd := fleet.avg_speed()
	var speed_factor := 1.0 if (is_much_stronger and range_error > 8.0) else TACTICAL_CRUISE_SPEED_FACTOR
	var step := minf(avg_spd * speed_factor, dist)
	fleet.formation_center += move_dir * step

func _build_shell_snapshots(shell_events: Array, sim_time: float) -> Array:
	var out: Array = []

	for shell in shell_events:
		var duration: float = maxf(
			0.001,
			shell.impact_time - shell.launch_time
		)

		var progress: float = clampf(
			(sim_time - shell.launch_time) / duration,
			0.0,
			1.0
		)

		out.append({
			"attacker_id": shell.attacker_id,
			"target_id": shell.target_ship.id if shell.target_ship != null else "",
			"launch_pos": shell.launch_position,
			"aim_pos": shell.aim_position,
			"current_pos": shell.launch_position.lerp(
				shell.aim_position,
				progress
			),
			"progress": progress,
			"launch_time": shell.launch_time,
			"impact_time": shell.impact_time
		})

	return out	
