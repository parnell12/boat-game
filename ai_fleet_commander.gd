extends battle_admiral
class_name ai_battle_admiral

# Public configuration
@export var reassess_interval: float = 2.0
@export var escort_standoff_distance: float = 600.0
@export var intercept_max_chase: float = 2000.0
@export var fuel_threshold_cautious: float = 0.25
@export var prefer_torpedo_attack_vs: Array = ["BB","CV","CA"]

# State
var objective: String = "destroy_all" # e.g. "escort_run","destroy_all","escape","hold_area"
var objective_data: Dictionary = {}    # freeform per-objective data (escort target id, direction, etc.)

# Internal
var _reassess_timer: float = 0.0

func setup(ships):
	super(ships)
	for ship in ships:
		if ship is basicSupplyShip:
			continue
		if ship.team == team:
			friendlyShips.append(ship)
			ship.visible = false
		else:
			enemyShips.append(ship)


func _ready():
	_reassess_timer = 0.0

func _process(delta):
	super(delta)
	
	_reassess_timer -= delta
	if _reassess_timer <= 0.0:
		_reassess_timer = reassess_interval
		_assign_tasks()

# Public API helpers
func set_objective(obj: String, data: Dictionary = {}):
	objective = obj
	objective_data = data

# Main task assignment
func _assign_tasks():
	if objective == "escort_run":
		_assign_escort_tasks()
	elif objective == "escape":
		_assign_escape_tasks()
	elif objective == "destroy_all":
		_assign_seek_and_destroy()
	elif objective == "hold_area":
		_assign_hold_area()
	else:
		_assign_generic_defensive()

# Scoring helpers
func _distance(a: Vector2, b: Vector2) -> float:
	return a.distance_to(b)

func _fuel_penalty(ship) -> float:
	# preference to conserve low-fuel ships
	if ship.fuel < fuel_threshold_cautious:
		return 1000.0
	return 0.0

func _type_priority_for_task(shipClass: String, task: String) -> float:
	# lower is better
	match task:
		"escort":
			if shipClass in ["DD"]: return 0.0
			if shipClass == "CL": return 5.0
			return 20.0
		"intercept":
			if shipClass in ["CL","DD","CA"]: return 0.0
			if shipClass == "BB": return 5.0
			return 10.0
		"fleet_attack":
			if shipClass in ["BB","CA"]: return 0.0
			return 10.0
		"scout":
			if shipClass in ["DD","CL"]: return 0.0
			return 15.0
		"evade":
			return 0.0
		_:
			return 10.0

# Task assignment implementations

func _assign_escort_tasks():
	# Ensure designated convoy/units get escorts, rest form screen
	var escort_target_id = objective_data.get("escort_target_id", null)
	if escort_target_id == null:
		_assign_generic_defensive()
		return
	var target = _find_friendly_by_id(escort_target_id)
	if not target:
		_assign_generic_defensive()
		return
	# Build priority list of ships near the target
	var candidates = []
	for ship in friendlyShips:
		if not ship.can_receive_orders(): continue
		var score = _distance(ship.global_position, target.global_position)
		score += _type_priority_for_task(ship.shipClass, "escort")
		score += _fuel_penalty(ship)
		candidates.append({"ship": ship, "score": score})
	candidates.sort_custom(_sort_by_score)
	# Assign nearest N escorts (N configurable in objective_data)
	var want_escorts = int(objective_data.get("escort_count", 2))
	for i in range(min(want_escorts, candidates.size())):
		var s = candidates[i].ship
		var task = {
			"name": "escort",
			"target_id": escort_target_id,
			"standoff_distance": escort_standoff_distance
		}
		s.assign_task(task)
		s.debug_show_order(target.global_position, "ESCORT", Color.YELLOW)
	# Remaining ships -> screen / scout
	for j in range(want_escorts, candidates.size()):
		var s2 = candidates[j].ship
		var task2 = {"name":"screen","target_id":escort_target_id}
		s2.assign_task(task2)
		s2.debug_show_order(target.global_position, "SCREEN", Color(0.4,0.7,1.0))

func _assign_escape_tasks():
	# Keep fastest, highest-fuel ships to lead escape, others provide covering smoke/screen
	var escape_dir = objective_data.get("escape_direction", Vector2.RIGHT)
	# simple heuristic: ships with highest fuel & speed (we only have fuel/type) lead
	var ranked = []
	for ship in friendlyShips:
		if not ship.can_receive_orders(): continue
		var score = -ship.fuel
		score += _type_priority_for_task(ship.shipClass, "evade")
		ranked.append({"ship": ship, "score": score})
	ranked.sort_custom(_sort_by_score)
	for i in range(ranked.size()):
		var s = ranked[i].ship
		if i < max(1, int(friendlyShips.size() * 0.4)):
			s.assign_task({"name":"evade","direction": escape_dir, "speed_mode":"fast"})
			s.debug_show_order(s.global_position + escape_dir.normalized()*500, "EVASIVE", Color.ORANGE)
		else:
			s.assign_task({"name":"cover","direction": escape_dir})
			s.debug_show_order(s.global_position + escape_dir.normalized()*300, "COVER", Color(0.8,0.5,0.2))

func _assign_seek_and_destroy():
	# Primary: assign strongest ships to high-threat detected enemies.
	# Secondary: send destroyers/cruisers for torpedo attacks or escorts.
	var contacts = detectedShips.values()
	if contacts.size() ==0:
		# No contacts: use scouts to search expected enemy positions
		_assign_scouts_to_expected()
		return
	# build assignment matrix
	var assignments = []
	for ship in friendlyShips:
		if not ship.can_receive_orders(): continue
		var best_contact = null
		var best_score = INF
		for c in contacts:
			if c.positionEstimate == null:
				continue
			var dist = _distance(ship.global_position, c.positionEstimate)
			var type_pen = _type_priority_for_task(ship.shipClass, "intercept")
			var score = dist + type_pen + _fuel_penalty(ship) - (1 * 50)
			# discourage very long chases
			if dist > intercept_max_chase:
				score += 2000
			if score < best_score:
				best_score = score
				best_contact = c
		if best_contact:
			assignments.append({"ship": ship, "contact": best_contact, "score": best_score})
	# sort by score and assign tasks
	assignments.sort_custom(_assignments_sort)
	for a in assignments:
		var ship = a.ship
		var contact = a.contact
		# If ship is torpedo-abled and contact is high-value, prefer torpedo attack
		if (ship.shipClass in ["DD","CL"]) and (contact.assumedClass in prefer_torpedo_attack_vs):
			var task = {"name":"torpedo_run","target": contact.ship, "approach_vector": contact.positionEstimate}
			ship.assign_task(task)
			ship.debug_show_order(contact.positionEstimate, "TORPEDO", Color.RED)
		else:
			var task2 = {"name":"intercept","target": contact.ship, "intercept_pos": contact.positionEstimate}
			ship.assign_task(task2)
			ship.debug_show_order(contact.positionEstimate, "INTERCEPT", Color(1,0.6,0))

func _assign_hold_area():
	var center = objective_data.get("center", global_position)
	var radius = float(objective_data.get("radius", 800.0))
	# keep heavier ships guarding center, destroyers screening perimeter
	for ship in friendlyShips:
		if not ship.can_receive_orders(): continue
		var d = _distance(ship.global_position, center)
		if d > radius * 0.9:
			ship.assign_task({"name":"fall_in","position": center})
			ship.debug_show_order(center, "FALL IN", Color(0.2,0.8,0.2))
		elif ship.shipClass in ["destroyer","escort"]:
			ship.assign_task({"name":"patrol_ring","center": center, "radius": radius})
			ship.debug_show_order(center + Vector2(radius,0), "PATROL", Color(0.2,0.6,0.9))
		else:
			ship.assign_task({"name":"guard_center","center": center})
			ship.debug_show_order(center, "GUARD", Color(0.6,0.6,1.0))

func _assign_generic_defensive():
	# default: form battle line if a capital ship present, else screen
	var has_capital = false
	for s in friendlyShips:
		if s.shipClass in ["BB","CV","BC"]:
			has_capital = true
			break
	if has_capital:
		_form_line_ahead()
	else:
		_assign_scouts_to_expected()

func _form_line_ahead():
	# crude line formation: order larger ships to form centroid line facing expected enemy bearing
	var centroid = Vector2.ZERO
	var count = 0
	for s in friendlyShips:
		centroid += s.global_position
		count += 1
	if count == 0:
		return
	centroid /= count
	var bearing = Vector2.RIGHT
	if enemyShips.size() > 0:
		# face average expected enemy position
		var avg = Vector2.ZERO
		for e in enemyShips:
			avg += e.estimated_pos
		avg /= enemyShips.size()
		bearing = (avg - centroid).normalized()
	# assign ship slots along a line perpendicular to bearing
	var slot_spacing = 250.0
	var index = 0
	var sorted = friendlyShips.duplicate()
	sorted.sort_custom(_sort_by_size_pref) # prefer larger ships first
	for ship in sorted:
		if not ship.can_receive_orders(): continue
		var lateral = Vector2(-bearing.y, bearing.x)
		var slot_pos = centroid + lateral * (index - sorted.size()/2) * slot_spacing + bearing * 200
		ship.assign_task({"name":"move_to","position": slot_pos})
		ship.debug_show_order(slot_pos, "LINE", Color(0.9,0.9,0.6))
		index += 1

func _assign_scouts_to_expected():
	# send fastest/most-available ships to investigate expected enemy positions
	var expected = enemyShips.duplicate()
	if expected.size() == 0 :
		print("no expected enemies")
		return
	expected.shuffle()
	var scouts = []
	for s in friendlyShips:
		if not s.can_receive_orders(): continue
		if s.shipClass in ["DD","CL"]:
			scouts.append(s)
	if scouts.size() == 0 :
		scouts = friendlyShips.filter(func(x): return x.can_receive_orders())
	for i in range(min(scouts.size(), expected.size())):
		var ship = scouts[i]
		var e = expected[i]
		ship.assign_task({"name":"scout","investigate_pos": e.global_position, "priority": 1})
		ship.debug_show_order(e.global_position, "SCOUT", Color(0.3,0.9,0.3))

# Utility sort methods
func _sort_by_score(a, b):
	return int(a["score"] - b["score"])

func _assignments_sort(a, b):
	return a.score < b.score

func _sort_by_size_pref(a, b):
	# crude preference: battleship > cruiser > destroyer > escort
	var order = {"BB":0, "CV":0, "CA":1, "CL":1, "DD":2, "PT":3, "SS":4}
	var va = order.get(a.shipClass, 5)
	var vb = order.get(b.shipClass, 5)
	return va - vb

# Helpers
func _find_friendly_by_id(id):
	for s in friendlyShips:
		if s.has_method("get_ship_id") and s.get_ship_id() == id:
			return s
	return null
