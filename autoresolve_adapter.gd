class_name AutoresolveDoctrine
extends RefCounted
## Autoresolver adapter for FleetDoctrine / ShipDoctrine. Sim_Ship and Sim_Fleet are inner classes
## of autoresolve_full.gd, so everything here is duck-typed against the fields they already have
## (position, prev_position, heading, speed, size, type, guns, engagement_range, hp_fraction(),
## alive_ships(), ...) plus:
##   Sim_Ship:  directive: Dictionary, mind: Dictionary
##   Sim_Fleet: objective: String, objective_data: Dictionary
## One tick is treated as `seconds_per_tick` seconds, and Sim_Ship.speed as distance per second.
##
## Usage from the autoresolver:
##   var doctrine := AutoresolveDoctrine.new()                       # once
##   doctrine.plan_fleet(acting_fleet, enemies, tick)                # resolve_tick, before the ship loop
##   doctrine.move_ship(ship, tick, torpedo_events, enemies, target) # ship_prepare_and_act, replaces movement
##
## For broadside alignment to matter in the sim, guns need real firing arcs: set has_arc_limit on the
## Weapons in make_sim_fleet (see the patch notes), otherwise every gun fires in every direction.

const SHIP_DISTANCE_KEYS := [
	"arrive_radius", "slow_radius", "waypoint_radius",
	"station_tolerance", "threat_max_range", "lethal_radius", "break_off_min_reach",
]

var reassess_ticks: int = 5                # fleets replan every N ticks (tick 0 always plans)
var seconds_per_tick: float = 1.0
var detection_range: float = 0.0           # 0 = perfect information; >0 = enemies only seen within this range
var engage_standoff_fraction: float = 0.6  # strike ships stop closing at this fraction of their gun range
var evade_hit_multiplier: float = 0.6      # torpedo hit chance multiplier against a ship that is evading

var distance_scale: float = 1.0
var fleet_params: Dictionary = {}
var ship_params: Dictionary = {}
## Per-team overrides merged over fleet_params / ship_params. Handy for A/B tests, e.g.
##   doctrine.team_ship_params = {1: {"broadside_enabled": false}}
##   doctrine.team_fleet_params = {1: {"battle_line_enabled": false}}
var team_fleet_params: Dictionary = {}
var team_ship_params: Dictionary = {}
## Reports ships send upward when their behaviour changes (breaking_off, contact_engaged, ...) as
## [{tick, ship, report}]. Clear it between battles.
var report_log: Array = []


func _init() -> void:
	configure(1.0)


## Retune every distance-like parameter for the autoresolver's world scale (1.0 = same units as the
## tactical scene, i.e. metres). Call again if you change scale.
func configure(scale: float) -> void:
	distance_scale = scale
	fleet_params = FleetDoctrine.scale_params(FleetDoctrine.DEFAULT_PARAMS, scale, FleetDoctrine.DISTANCE_KEYS)
	ship_params = FleetDoctrine.scale_params(ShipDoctrine.DEFAULT_PARAMS, scale, SHIP_DISTANCE_KEYS)
	ship_params["catchup_gain"] = ShipDoctrine.DEFAULT_PARAMS["catchup_gain"] / scale


# =============================================================================
# Fleet layer
# =============================================================================
func plan_fleet(fleet, enemy_fleets: Array, tick: int) -> void:
	if tick % reassess_ticks != 0:
		return

	var units: Array = []
	var own_positions: Array = []
	for s in fleet.alive_ships():
		own_positions.append(s.position)
		s.mind["team"] = fleet.team_id
		units.append({
			"ref": s,
			"pos": s.position,
			"vel": s.position - s.prev_position,
			"ship_class": s.type,
			"fuel": 1.0,
			"max_speed": s.speed,
			"length": float(s.size),
			"gun_range": s.engagement_range,
			"uid": s.id,
			"hp_frac": s.hp_fraction(),
			"can_order": true,
		})
	if units.is_empty():
		return

	var contacts: Array = []
	var expected: Array = []
	for ef in enemy_fleets:
		var alive: Array = ef.alive_ships()
		if alive.is_empty():
			continue
		var sum := Vector2.ZERO
		for e in alive:
			sum += e.position
			if _visible(e.position, own_positions):
				contacts.append({"ref": e, "pos": e.position, "assumed_class": e.type})
		expected.append(sum / float(alive.size()))

	var data: Dictionary = fleet.objective_data.duplicate()
	if not data.has("expected_positions"):
		data["expected_positions"] = expected
	if fleet.objective == FleetDoctrine.OBJ_ESCORT and data.has("escort"):
		var esc: Dictionary = data["escort"]
		var ref = esc.get("ref")
		if is_instance_valid(ref) and ref.is_alive():
			data["escort"] = {"ref": ref, "pos": ref.position}

	var params: Dictionary = fleet_params.duplicate()
	params.merge(team_fleet_params.get(fleet.team_id, {}), true)
	var plan := FleetDoctrine.plan(fleet.objective, data, units, contacts, params)
	for entry in plan:
		var ship = entry.ref
		var d: Dictionary = entry.directive
		# Same rule as AICaptain: only a changed role/path restarts patrol progress.
		if ship.directive.get("role") != d.role or ship.directive.get("path") != d.path:
			ship.mind["waypoint_index"] = 0
		ship.directive = d


func _visible(pos: Vector2, own_positions: Array) -> bool:
	if detection_range <= 0.0:
		return true
	for op in own_positions:
		if op.distance_to(pos) <= detection_range:
			return true
	return false


# =============================================================================
# Ship layer
# =============================================================================
## Decides and performs this ship's movement for one tick. Sets prev_position itself, after the
## decision, so velocity (position - prev_position) is last tick's movement when ShipDoctrine reads it.
##   enemy_fleets      alive enemies become the ship's contacts (filtered by detection_range)
##   preferred_target  the Sim_Ship it is going to shoot at this tick (from choose_target), so the
##                     broadside lines up on the same enemy the guns are aimed at
func move_ship(ship, tick: int, torpedo_events: Array = [], enemy_fleets: Array = [], preferred_target = null) -> Dictionary:
	var vel: Vector2 = ship.position - ship.prev_position
	var self_state := DoctrineSchema.make_self_state({
		"pos": ship.position,
		"vel": vel,
		"heading": ship.heading,
		"speed": vel.length(),
		"max_speed": ship.speed,
		"hp_frac": ship.hp_fraction(),
		"fuel": 1.0,
		"length": float(ship.size),
		"ship_class": ship.type,
		"gun_range": ship.engagement_range,
		"gun_arcs": _gun_arcs(ship),
	})
	var view := DoctrineSchema.make_view(self_state, float(tick) * seconds_per_tick, ship.mind)
	view["anchor"] = _resolve_anchor(ship.directive.get("anchor_ref"))
	view["threats"] = _threats_for(ship, torpedo_events)
	view["contacts"] = _contacts_for(ship, enemy_fleets)
	if is_instance_valid(preferred_target) and preferred_target.is_alive():
		view["engage_target"] = {
			"ref": preferred_target,
			"pos": preferred_target.position,
			"vel": preferred_target.position - preferred_target.prev_position,
		}

	var directive: Dictionary = ship.directive
	if directive.is_empty():
		directive = DoctrineSchema.directive(DoctrineSchema.ROLE_IDLE)

	var params: Dictionary = ship_params.duplicate()
	params.merge(team_ship_params.get(ship.mind.get("team", -1), {}), true)
	if directive.get("role") == DoctrineSchema.ROLE_STRIKE:
		# Close to a fraction of gun range, not to point-blank, so attackers stand off sensibly.
		params["arrive_radius"] = maxf(params["arrive_radius"], ship.engagement_range * engage_standoff_fraction)

	var action := ShipDoctrine.decide(directive, view, params)
	if action.behaviour_changed and not action.reports.is_empty():
		for r in action.reports:
			report_log.append({"tick": tick, "ship": ship.id, "report": r})

	ship.prev_position = ship.position
	var step: float = minf(action.speed, ship.speed) * seconds_per_tick
	if action.kind == DoctrineSchema.KIND_MOVE_POINT:
		var to: Vector2 = action.target_pos - ship.position
		var dist: float = to.length()
		if dist > 0.001 and step > 0.0:
			var dir: Vector2 = to / dist
			ship.position += dir * minf(step, dist)
			ship.heading = dir
	elif action.kind == DoctrineSchema.KIND_MOVE_DIRECTION:
		if action.direction.length_squared() > 0.0001 and step > 0.0:
			ship.position += action.direction * step
			ship.heading = action.direction
	return action


## Multiply a torpedo's hit chance by this. 1.0 unless the target ship is currently evading.
func torpedo_hit_multiplier(target_ship) -> float:
	if target_ship.mind.get("last_behaviour", "") == ShipDoctrine.BEH_EVADE:
		return evade_hit_multiplier
	return 1.0


## Gun arcs for the broadside logic, built once per ship from its Weapons. A gun without
## has_arc_limit can fire in any direction.
func _gun_arcs(ship) -> Array:
	if ship.mind.has("gun_arcs"):
		return ship.mind["gun_arcs"]
	var arcs: Array = []
	for g in ship.guns:
		var w: float = maxf(g.damage, 1.0)
		if g.has_arc_limit:
			arcs.append({"min": g.min_yaw, "max": g.max_yaw, "weight": w})
		else:
			arcs.append({"min": -PI, "max": PI, "weight": w})
	ship.mind["gun_arcs"] = arcs
	return arcs


func _contacts_for(ship, enemy_fleets: Array) -> Array:
	var out: Array = []
	for ef in enemy_fleets:
		for e in ef.alive_ships():
			if detection_range > 0.0 and ship.position.distance_to(e.position) > detection_range:
				continue
			out.append({"ref": e, "pos": e.position, "assumed_class": e.type})
	return out


func _resolve_anchor(ref) -> Dictionary:
	if not is_instance_valid(ref) or not ref.is_alive():
		return {}
	var vel: Vector2 = ref.position - ref.prev_position
	return {"pos": ref.position, "vel": vel, "speed": vel.length(), "heading": ref.heading}


## Sim torpedoes are events, not bodies: reconstruct a moving point from launch/target/progress.
func _threats_for(ship, torpedo_events: Array) -> Array:
	var out: Array = []
	for ev in torpedo_events:
		if ev.target_ship != ship or ev.remaining_ticks <= 0 or ev.travel_ticks <= 0:
			continue
		var progress: float = 1.0 - float(ev.remaining_ticks) / float(ev.travel_ticks)
		var pos: Vector2 = ev.launch_pos.lerp(ev.target_pos, progress)
		var vel: Vector2 = (ev.target_pos - ev.launch_pos) / (float(ev.travel_ticks) * seconds_per_tick)
		out.append({"pos": pos, "vel": vel, "kind": "torpedo"})
	return out
