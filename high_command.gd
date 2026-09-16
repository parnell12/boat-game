extends Node
class_name HighCommand

signal points_changed(new_total: int)
signal goal_started(goal)
signal goal_completed(goal)
signal goal_failed(goal)
signal reinforcements_arrived(ships: Array, port)

class CommandGoal:
	var id: String
	var title: String
	var description: String
	var goal_type: String
	var is_mission: bool = false
	var target_ref
	var target_id: String = ""
	var target_value: float = 0.0   # -1 or 0 = open-ended, never auto-completes
	var progress: float = 0.0
	var reward_mode: String = "on_completion"   # "on_completion" | "incremental" | "both"
	var reward_per_unit: float = 0.0            # points per unit of progress (incremental/both)
	var reward: int = 0                         # lump sum on completion (on_completion/both)
	var start_time: float = 0.0
	var deadline: float = -1.0
	var status: String = "active"
	var extra_data: Dictionary = {}

	func _init(p_id: String, p_title: String, p_type: String,
			p_target_value := -1.0, p_duration := -1.0, p_is_mission := false):
		id = p_id
		title = p_title
		goal_type = p_type
		target_value = p_target_value
		is_mission = p_is_mission
		start_time = Time.get_ticks_msec() / 1000.0
		deadline = start_time + p_duration if p_duration > 0 else -1.0

	func is_expired(now: float) -> bool:
		return deadline > 0 and now > deadline

	func is_open_ended() -> bool:
		return target_value <= 0
		
@export var FleetManager: Node2D
@export var ShipSpawner: Node2D
@export var DetectionManager: Node
@export var playerTeam: int = 1

var points: int = 0
var nextPointTarget = 1000
var active_objectives: Array[CommandGoal] = []
var active_missions: Array[CommandGoal] = []
var history: Array[CommandGoal] = []

var mission_check_interval := 45.0
var max_concurrent_missions := 3
var _mission_timer := 0.0

# Tallies fed by signals, read by goal-progress checks
var tonnage_sunk_since := {}   # goal.id -> float accumulated

var reinforcement_costs := {
	"DD": 100, "CL": 200, "CA": 350, "BB": 800, "CV": 900, "SS": 150
}

var benefit_costs := {
	"emergency_fuel": 150,
	"recon_sweep": 100,
	"priority_repair": 75,
}

var benefit_labels := {
	"emergency_fuel": "Emergency Fuel",
	"recon_sweep": "Recon Sweep",
	"priority_repair": "Priority Repair",
}

func _ready():
	pass
	
func _process(delta):
	var now = Time.get_ticks_msec() / 1000.0
	_mission_timer += delta
	if _mission_timer >= mission_check_interval:
		_mission_timer = 0.0
		_offer_mission()

	for goal in active_objectives.duplicate():
		_update_goal(goal, delta, now)
	for goal in active_missions.duplicate():
		if goal.is_expired(now) and goal.status == "active":
			_resolve_goal(goal, "failed")
		else:
			_update_goal(goal, delta, now)
			
func _update_goal(goal: CommandGoal, delta: float, now: float) -> void:
	match goal.goal_type:
		"protect_convoy":
			# target_ref is the supplyFleet. If it's gone, either it reached
			# port (check your convoy-arrival flag) or it was sunk.
			if not is_instance_valid(goal.target_ref):
				# You'll need some way to distinguish "arrived safely" from
				# "sunk" — e.g. a flag supplyFleet sets before queue_free(),
				# or check goal.extra_data.destination_port for arrival.
				if goal.extra_data.get("arrived", false):
					_resolve_goal(goal, "completed")
				else:
					_resolve_goal(goal, "failed")

		"hold_zone":
			var zone_center: Vector2 = goal.extra_data["center"]
			var zone_radius: float = goal.extra_data["radius"]
			var enemy_present := false
			for fleet in FleetManager.fleets:
				if fleet.team != playerTeam and fleet.position.distance_to(zone_center) <= zone_radius:
					enemy_present = true
					break
			if enemy_present:
				goal.extra_data["clean_time"] = 0.0
			else:
				goal.extra_data["clean_time"] = goal.extra_data.get("clean_time", 0.0) + delta
			goal.progress = goal.extra_data["clean_time"]
			if goal.progress >= goal.target_value:
				_resolve_goal(goal, "completed")

		"sink_tonnage":
			goal.progress = tonnage_sunk_since.get(goal.id, 0.0)
			if goal.progress >= goal.target_value:
				_resolve_goal(goal, "completed")

const REINFORCEMENT_COSTS := {
	"DD": 100, "CL": 200, "CA": 350, "BB": 800, "CV": 900, "SS": 150
}

func can_afford(cost: int) -> bool:
	return points >= cost

func spend_on_reinforcement(ship: ShipCharacteristics, port: Node) -> bool:
	var cost = REINFORCEMENT_COSTS.get(ship.shipType, -1)
	if cost < 0 or not can_afford(cost):
		return false
	points -= cost
	points_changed.emit(points)
	# Hook into whatever spawns ships in your game — not shown in the
	# provided files, so this is a placeholder call.
	var new_ship = ShipSpawner.spawn(ship)
	port.add_ship_to_pool(new_ship)   # or however dockyard intake works
	reinforcements_arrived.emit([new_ship], port)
	return true

# "Other benefits" — cheap flat-cost unlocks, easy to extend
const BENEFIT_COSTS := {
	"emergency_fuel": 150,     # instantly adds to team_fuel
	"recon_sweep": 100,        # reveals enemy intel in a zone for N seconds
	"priority_repair": 75,     # jumps a fleet to front of dockyard queue
}

func spend_on_benefit(benefit: String, args := {}) -> bool:
	var cost = BENEFIT_COSTS.get(benefit, -1)
	if cost < 0 or not can_afford(cost):
		return false
	points -= cost
	points_changed.emit(points)
	match benefit:
		"emergency_fuel":
			args["ai_or_player_controller"].team_fuel += 2000
		"recon_sweep":
			pass # reveal logic here
		"priority_repair":
			pass # bump reserved_berths priority here
	return true

func _award_points(amount: int) -> void:
	points += amount
	points_changed.emit(points)
	
func _offer_mission():
	pass
	
signal goal_progress(goal, amount: float, points_awarded: int)

func add_progress(goal: CommandGoal, amount: float, note: String = "") -> void:
	if goal.status != "active" or amount <= 0:
		return

	goal.progress += amount

	var gained := 0
	if goal.reward_mode in ["incremental", "both"] and goal.reward_per_unit > 0:
		gained = int(round(amount * goal.reward_per_unit))
		if gained > 0:
			_award_points(gained)

	if gained > 0 or note != "":
		goal_progress.emit(goal, amount, gained)

	if not goal.is_open_ended() and goal.progress >= goal.target_value:
		_resolve_goal(goal, "completed")

func _resolve_goal(goal: CommandGoal, result: String) -> void:
	goal.status = result
	if goal.is_mission:
		active_missions.erase(goal)
	else:
		active_objectives.erase(goal)
	history.append(goal)
	if result == "completed" and goal.reward_mode in ["on_completion", "both"]:
		_award_points(goal.reward)
	if result == "completed":
		goal_completed.emit(goal)
	else:
		goal_failed.emit(goal)
	
func start_standing_objective_protect_shipping() -> CommandGoal:
	var goal = CommandGoal.new("standing_convoy_defense", "Protect Mediterranean Shipping", "sink_tonnage")
	goal.reward_mode = "incremental"
	goal.reward_per_unit = 2.0   # 2 points per ton of enemy shipping sunk
	active_objectives.append(goal)
	goal_started.emit(goal)
	return goal
