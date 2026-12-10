# autoresolve_full.gd
extends Node


signal battle_resolved(summary: Dictionary)
# =========================
# Config and RNG
# =========================
const DEFAULT_TICKS = 120
const TORPEDO_SPEED_DEFAULT = 20.0
var RNG := RandomNumberGenerator.new()

# Formation spacing constants (tune to taste)
const FORMATION_SPACING_FORWARD = 30.0
const FORMATION_SPACING_LATERAL = 18.0
const FORMATION_REAR_OFFSET = -40.0
const FORMATION_CAPITAL_OFFSET = -10.0
const FORMATION_ESCORT_OFFSET = 20.0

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

	# Positioning and formation
	var position: Vector2 = Vector2.ZERO
	var engagement_range: float = 100.0
	var torpedo_range: float = 120.0
	var torpedo_speed: float = TORPEDO_SPEED_DEFAULT
	var screening_priority: float = 1.0
	var formation_slot: Vector2 = Vector2.ZERO
	var formation_role: String = "" # "carrier", "capital", "escort"

	func is_alive() -> bool:
		return hp > 0

	func hp_fraction() -> float:
		return float(hp) / float(max_hp)

class Sim_Fleet:
	var name: String = ""
	var team_id: int = 0
	var ships: Array = [] # Ship[]
	var retreat_threshold: float = 0.15
	var formation_center: Vector2 = Vector2.ZERO
	var formation_heading: Vector2 = Vector2(1, 0)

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
	var attacker_fleet = null
	var attacker_ship = null
	var target_fleet = null
	var target_ship = null
	var launch_pos = Vector2.ZERO
	var target_pos = Vector2.ZERO
	var travel_ticks = 0
	var remaining_ticks = 0
	var weapon = null

# NOTE: moved out of member state and into simulate_battle()/resolve_tick()'s
# call chain as a local Array, threaded through as a parameter. This avoids
# two concurrent simulate_battle() calls (e.g. two battles resolving in the
# same frame) stomping on each other's in-flight torpedoes.

# =========================
# Utility functions
# =========================
func distance(a: Vector2, b: Vector2) -> float:
	return a.distance_to(b)

func hit_chance(base: float, attacker_speed: float, target_speed: float, range_factor: float, target_size: float) -> float:
	var speed_factor = clamp(1.0 - (target_speed - attacker_speed) * 0.02, 0.5, 1.2)
	var size_factor = clamp(0.6 + target_size * 0.1, 0.5, 2.0)
	return clamp(base * speed_factor * range_factor * size_factor, 0.01, 0.99)

func apply_damage(target: Sim_Ship, dmg: float, ap: float) -> int:
	var armour_diff = target.armour - ap
	var reduction = clamp(armour_diff * 0.05, -0.5, 0.9)
	var effective = dmg * (1.0 - reduction)
	var applied = max(1, int(round(effective)))
	target.hp -= applied
	return applied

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
		# screening_priority derives from formation_role: escorts screen best,
		# capitals screen poorly, carriers barely screen at all. This feeds
		# directly into torpedo interception odds in process_torpedo_events().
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

func maintain_formation_and_move(ship: Sim_Ship, max_move: float) -> void:
	var desired = ship.formation_slot
	var jitter = Vector2(RNG.randf_range(-1, 1), RNG.randf_range(-1, 1)) * 0.5
	desired += jitter
	var to_slot = desired - ship.position
	var dist = to_slot.length()
	if dist > 1.0:
		var move = min(max_move, dist)
		ship.position += to_slot.normalized() * move

# =========================
# Geometry helper
# =========================
# Returns whether s_pos lies within max_dist of the segment a->b, using the
# scalar projection parameter t clamped to [0,1] so points behind "a" or past
# "b" are correctly excluded (Vector2.project() alone can't distinguish
# "behind the segment" from "on it", since length() is always positive).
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
			# screening penalty: if allied escorts lie between attacker and candidate, reduce attractiveness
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
func ship_prepare_and_act(ship: Sim_Ship, acting_fleet: Sim_Fleet, enemies: Array, battle_log: Array, torpedo_events: Array) -> void:
	# ensure formation slots exist
	if ship.formation_slot == Vector2.ZERO:
		assign_formation_slots(acting_fleet)
	# move toward formation slot first
	maintain_formation_and_move(ship, ship.speed)
	# allow limited local maneuver toward nearest enemy if close
	var nearest = null
	var nearest_dist = INF
	for f in enemies:
		for s in f.alive_ships():
			var d = distance(ship.position, s.position)
			if d < nearest_dist:
				nearest_dist = d
				nearest = s
	if nearest != null and nearest_dist < ship.engagement_range * 1.5:
		# small local move toward contact
		var dir = (nearest.position - ship.position)
		if dir.length() > 0.1:
			ship.position += dir.normalized() * min(ship.speed * 0.5, dir.length())
	# choose target
	var target_info = choose_target(ship, enemies)
	if target_info == {}:
		return
	var target = target_info.ship
	# guns if in range
	if distance(ship.position, target.position) <= ship.engagement_range:
		for g in ship.guns:
			var range_factor = clamp(1.0 - (distance(ship.position, target.position) / ship.engagement_range) * 0.5, 0.5, 1.0)
			var hc = hit_chance(g.accuracy, ship.speed, target.speed, range_factor, target.size)
			if RNG.randf() < hc:
				var applied = apply_damage(target, g.damage, g.ap)
				battle_log.append("%s hits %s with %s for %d" % [ship.id, target.id, g.name, applied])
				if not target.is_alive():
					battle_log.append("%s is sunk" % target.id)
					return
	if target.is_sub:
		for dc in ship.depth_charges:
			if distance(ship.position, target.position) <= dc.weapon_range:
				var range_factor = clamp(1.0 - (distance(ship.position, target.position) / dc.weapon_range), 0.2, 1.0)
				var hc = hit_chance(dc.accuracy, ship.speed, target.speed, range_factor, target.size)
				if RNG.randf() < hc:
					var applied = apply_damage(target, dc.damage, dc.ap)
					battle_log.append("%s depth‑charges %s for %d" % [ship.id, target.id, applied])
					if not target.is_alive():
						battle_log.append("%s is destroyed by depth charges" % target.id)
						return
	# torpedoes: launch as events if within torpedo_range
	for t in ship.torpedoes:
		if distance(ship.position, target.position) <= ship.torpedo_range:
			var dist = distance(ship.position, target.position)
			var torp_speed = t.torpedo_speed if t.torpedo_speed > 0 else ship.torpedo_speed
			torp_speed = torp_speed if torp_speed > 0 else TORPEDO_SPEED_DEFAULT
			var travel_time = int(ceil(dist / torp_speed))
			var ev = TorpedoEvent.new()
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
			battle_log.append("%s launches torpedo at %s travel %d" % [ship.id, target.id, travel_time])
	# carrier sorties
	if ship.flight_deck.size() > 0:
		carrier_sortie(ship, enemies, battle_log)

func carrier_sortie(attacker: Sim_Ship, enemy_fleets: Array, battle_log: Array) -> void:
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
			battle_log.append("%s carrier sortie damages %s for %d" % [attacker.id, target.id, applied])
			if not target.is_alive():
				battle_log.append("%s is sunk by carrier strike" % target.id)
				return

# =========================
# Torpedo processing and screening
# =========================
func process_torpedo_events(fleets: Array, battle_log: Array, torpedo_events: Array) -> Array:
	var remaining = []
	for ev in torpedo_events:
		ev.remaining_ticks -= 1
		if ev.target_ship != null and ev.target_ship.is_alive():
			ev.target_pos = ev.target_ship.position
		if ev.remaining_ticks > 0:
			remaining.append(ev)
			continue
		# arrival: find potential screeners in target fleet (excluding target).
		# Each candidate keeps its own screen_radius so the interception-chance
		# calculation below doesn't need to (incorrectly) re-derive it from
		# the ship object itself.
		var intercepted = false
		var potential_screeners = []
		for s in ev.target_fleet.alive_ships():
			if s == ev.target_ship:
				continue
			var screen_radius = 10.0 + s.size * 5.0
			if is_between_line(ev.launch_pos, ev.target_pos, s.position, screen_radius):
				potential_screeners.append({"ship": s, "screen_radius": screen_radius})
		# evaluate interception, prefer escorts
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
				battle_log.append("%s intercepts torpedo aimed at %s and takes %d" % [s.id, ev.target_ship.id if ev.target_ship else "unknown", applied])
				if not s.is_alive():
					battle_log.append("%s is sunk while screening" % s.id)
				intercepted = true
				break
		if intercepted:
			continue
		# no interception: apply to target if alive
		if ev.target_ship != null and ev.target_ship.is_alive():
			var hc = hit_chance(ev.weapon.accuracy * 0.7, ev.attacker_ship.speed, ev.target_ship.speed, 1.0, ev.target_ship.size)
			if RNG.randf() < hc:
				var torp_dmg = ev.weapon.damage * (1.0 + ev.target_ship.size * 0.25)
				var applied = apply_damage(ev.target_ship, torp_dmg, ev.weapon.ap + 5)
				battle_log.append("%s torpedo hits %s for %d" % [ev.attacker_ship.id, ev.target_ship.id, applied])
				if not ev.target_ship.is_alive():
					battle_log.append("%s is sunk by torpedo" % ev.target_ship.id)
			else:
				battle_log.append("Torpedo from %s misses %s" % [ev.attacker_ship.id, ev.target_ship.id if ev.target_ship else "unknown"])
		else:
			battle_log.append("Torpedo from %s finds no valid target" % ev.attacker_ship.id)
	return remaining

# =========================
# Tick resolution and simulation
# =========================
func _sort_fleet_by_speed(a, b):
	return int(sign(b.avg_speed() - a.avg_speed()))

func teams_remaining(fleets: Array) -> PackedInt32Array:
	var teams = {}
	for f in fleets:
		if f.fleet_value() > 0:
			teams[f.team_id] = true
	var out = PackedInt32Array()
	for k in teams.keys():
		out.append(int(k))
	return out

func resolve_tick(fleets: Array, battle_log: Array, torpedo_events: Array) -> Array:
	var order = fleets.duplicate()
	order.sort_custom(self._sort_fleet_by_speed)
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
		# ensure formation slots assigned for this fleet
		assign_formation_slots(acting_fleet)
		for ship in acting_fleet.alive_ships():
			ship_prepare_and_act(ship, acting_fleet, enemies, battle_log, torpedo_events)
	# after all ships acted, process torpedoes
	return process_torpedo_events(fleets, battle_log, torpedo_events)

func simulate_battle(real_fleets: Array, location = Vector2(0, 0), options: Dictionary = {}) -> Dictionary:
	var sim_fleets = []
	if location == Vector2(0, 0):
		for fleet in real_fleets:
			location += fleet.global_position
		location = location / real_fleets.size()
	for fleet in real_fleets:
		sim_fleets.append(make_sim_fleet(fleet, location))
	var ticks = int(options["ticks"]) if options.has("ticks") else DEFAULT_TICKS
	# Use options.has("seed") to decide determinism, rather than checking the
	# value itself — a deliberately-passed seed of 0 should still be honored.
	var retreat_enabled = bool(options["retreat_enabled"]) if options.has("retreat_enabled") else false
	var battle_log: Array = []
	if options.has("seed"):
		RNG.seed = int(options["seed"])
	else:
		RNG.randomize()
	# store initial fleet values
	var initial_values = {}
	for f in sim_fleets:
		initial_values[f.name] = f.fleet_value()
	# local, per-call torpedo event list (was previously a member var shared
	# across all simulate_battle() calls, risking cross-contamination if two
	# battles ever resolve concurrently).
	var torpedo_events: Array = []
	var storetick = 0
	for tick in range(ticks):
		storetick += 1
		torpedo_events = resolve_tick(sim_fleets, battle_log, torpedo_events)
		# retreat checks
		if retreat_enabled:
			for f in sim_fleets:
				var init_val = initial_values.get(f.name, 0.0)
				if init_val > 0 and f.fleet_value() / init_val <= f.retreat_threshold:
					for s in f.ships:
						if s.is_alive():
							s.hp = 0
					battle_log.append("%s retreats at tick %d" % [f.name, tick])
		var teams = teams_remaining(sim_fleets)
		if teams.size() <= 1:
			break
	# build summary
	var summary = {"ticks": storetick, "log": battle_log, "sim_fleets": []}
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
	# Fleets now start on the real line connecting them, facing each other,
	# instead of all sharing the same (1,1) heading and a mirrored center.
	f.formation_center = fleet.global_position - location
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

		# weapons arrays may be provided
		s.guns = []
		for gunTurret in d.guns:
			for gun in gunTurret.guns:
				var sim_gun = Weapon.new()
				for control in d.firing_solution_computers:
					if control.gun_type == gun:
						sim_gun.weapon_range = control.range
				sim_gun.ap = gun.apHeuristic
				sim_gun.name = gun.gun_name
				sim_gun.damage = gun.shellRes.damage
				s.guns.append(sim_gun)

		# Torpedoes: mirrors the gun/depth-charge pattern above.
		# NOTE: this assumes torpedo_tube_res exposes a "torpedo" resource
		# with damage/ap/range/accuracy/speed fields, analogous to how
		# gun_turret_res exposes "shell" (gun.shellRes above). As written,
		# ship_spawner.gd's spawnTorpedoTube() does NOT currently copy any
		# stats onto the instantiated tube node - that needs a matching fix
		# upstream before d.torpedo_tubes[i] will actually have this data.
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

		# Flight deck: pull squadron sizes from the spawned FlightDeck node's
		# squadron_plane_resources (set in ship_spawner.gd's spawn()), one
		# int per squadron, matching what carrier_sortie() expects to iterate.
		s.flight_deck = []
		var flight_deck_node = d.get_node_or_null("FlightDeck")
		if flight_deck_node and flight_deck_node.squadron_plane_resources:
			for squadron in flight_deck_node.squadron_plane_resources:
				s.flight_deck.append(squadron.size())

		# Engagement / torpedo range now derive from actual weapon ranges
		# instead of being identical flat constants for every ship class.
		s.engagement_range = 0.0
		for g in s.guns:
			s.engagement_range = max(s.engagement_range, g.weapon_range)
		if s.engagement_range <= 0.0:
			s.engagement_range = 100.0 # fallback for gunless ships

		s.torpedo_range = 0.0
		for t in s.torpedoes:
			s.torpedo_range = max(s.torpedo_range, t.weapon_range)
		if s.torpedo_range <= 0.0:
			s.torpedo_range = 120.0 # fallback for ships with no torpedoes

		# Value heuristic (was a flat placeholder "1" for every ship).
		# Rewards durability, gun count, and carrier/DC capability - tune
		# weights to taste; this just gives choose_target() something
		# meaningfully different to prioritize between ship classes.
		s.value = s.max_hp * 0.01 + s.guns.size() * 2.0 + s.depth_charges.size() * 0.5
		if s.flight_deck.size() > 0:
			s.value += 5.0

		f.ships.append(s)
	assign_formation_slots(f)
	return f
