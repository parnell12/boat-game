extends battle_admiral
class_name ai_battle_admiral
## Tactical-scene adapter for FleetDoctrine. This script only translates between live nodes and
## the plain-data planner: it gathers units and contacts, calls FleetDoctrine.plan(), and hands
## each ship its directive. All decision logic lives in FleetDoctrine / ShipDoctrine.

signal report_received(ship, report)

@export var reassess_interval: float = 2.0
@export var escort_standoff_distance: float = 600.0
@export var intercept_max_chase: float = 2000.0
@export var fuel_threshold_cautious: float = 0.25
@export var prefer_torpedo_attack_vs: Array = ["BB", "CV", "CA"]
@export var fleet_params: Dictionary = {}   # any FleetDoctrine.DEFAULT_PARAMS override
@export var debug_orders: bool = false      # forwarded to each AICaptain

# Objectives: "destroy_all", "escort_run", "escape", "hold_area", anything else = defensive.
# objective_data keys are documented at the top of fleet_doctrine.gd.
var objective: String = FleetDoctrine.OBJ_DESTROY
var objective_data: Dictionary = {}
var recent_reports: Array = []

var escortables: Array = []                 # own-team supply ships etc. that can be escorted
var _expected_enemy_positions: Array = []   # briefing positions, not live enemy positions
var _reassess_timer: float = 0.0


func setup(ships):
	super(ships)
	for ship in ships:
		if ship is basicSupplyShip:
			if ship.team == team:
				escortables.append(ship)
			continue
		if ship.team == team:
			friendlyShips.append(ship)
			ship.visible = false
		else:
			enemyShips.append(ship)
			_expected_enemy_positions.append(ship.global_position)


func _process(delta):
	super(delta)
	_reassess_timer -= delta
	if _reassess_timer <= 0.0:
		_reassess_timer = reassess_interval
		_reassess()


# =============================================================================
# Public API
# =============================================================================
func set_objective(obj: String, data: Dictionary = {}) -> void:
	objective = obj
	objective_data = data
	_reassess_timer = 0.0   # apply on the next frame


## Replace the briefing positions used when there are no contacts (scenario scripts, intel updates).
func update_expected_positions(positions: Array) -> void:
	_expected_enemy_positions = positions.duplicate()


## Ships call this when their behaviour changes (e.g. "torpedo_threat"). Stored for now; step 4
## will let reports pull a reassessment forward.
func receive_report(ship, report: Dictionary) -> void:
	recent_reports.append({"ship": ship, "report": report, "time": Time.get_ticks_msec() / 1000.0})
	if recent_reports.size() > 50:
		recent_reports.pop_front()
	# A damaged ship pulling out, or an escort that lost its charge, is worth replanning for now.
	if report.get("type", "") in ["breaking_off", "anchor_lost"]:
		_reassess_timer = minf(_reassess_timer, 0.25)
	report_received.emit(ship, report)


# =============================================================================
# Reassessment
# =============================================================================
func _reassess() -> void:
	var data: Dictionary = objective_data.duplicate()
	if not data.has("expected_positions"):
		data["expected_positions"] = _expected_enemy_positions
	if objective == FleetDoctrine.OBJ_ESCORT:
		data["escort"] = _resolve_escort()

	var plan := FleetDoctrine.plan(objective, data, _build_units(), _build_contacts(), _params())
	for entry in plan:
		var ship = entry.ref
		if not is_instance_valid(ship) or not ship.has_method("assign_directive"):
			continue
		ship.debug_orders = debug_orders
		ship.assign_directive(entry.directive)


func _params() -> Dictionary:
	var p := {
		"escort_standoff": escort_standoff_distance,
		"max_chase": intercept_max_chase,
		"low_fuel": fuel_threshold_cautious,
		"torpedo_targets": prefer_torpedo_attack_vs,
	}
	p.merge(fleet_params, true)
	return p


func _build_units() -> Array:
	friendlyShips = friendlyShips.filter(func(s): return is_instance_valid(s))
	var units: Array = []
	for ship in friendlyShips:
		units.append({
			"ref": ship,
			"pos": ship.global_position,
			"vel": ship.linear_velocity,
			"ship_class": ship.shipClass,
			"fuel": ship.fuel,
			"max_speed": float(ship.maxSpeed),
			"length": ship.length,
			"gun_range": ship.get_gun_range() if ship.has_method("get_gun_range") else 0.0,
			"uid": str(ship.get_instance_id()),
			"hp_frac": float(ship.hp) / float(ship.maxHP) if ship.maxHP > 0.0 else 0.0,
			"can_order": ship.has_method("can_receive_orders") and ship.can_receive_orders(),
		})
	return units


## Contacts come only from shared detections (ShipInfo: ship, positionEstimate, assumedClass).
func _build_contacts() -> Array:
	var out: Array = []
	for info in detectedShips.values():
		if not is_instance_valid(info) or info.positionEstimate == null:
			continue
		out.append({"ref": info.ship, "pos": info.positionEstimate, "assumed_class": info.assumedClass})
	return out


func _resolve_escort() -> Dictionary:
	var ref = objective_data.get("escort_ref", null)
	if ref == null and objective_data.has("escort_target_id"):
		ref = _find_friendly_by_id(objective_data["escort_target_id"])
	if ref == null or not is_instance_valid(ref):
		return {}
	return {"ref": ref, "pos": ref.global_position}


## Searches combat ships and escortable ships (the old version missed supply ships entirely).
func _find_friendly_by_id(id):
	for s in friendlyShips + escortables:
		if is_instance_valid(s) and s.has_method("get_ship_id") and s.get_ship_id() == id:
			return s
	return null
