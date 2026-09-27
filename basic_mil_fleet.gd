extends basic_fleet
class_name mil_fleet

var controller

var admiral: String = "basdbias"
var flagship:Node2D
var designation: String #set by fleet manager - looks like A, A1, B etc
var targetDestinations = []
var isSelected
#patrolling
var patrolling
var patrol_points: Array[Vector2] = []
var patrol_index: int = 0
#repairing
var reserved_berths = {}
var inPort = null # which which which, port are you in.

var current_order: FleetOrder
var pending_orders: Array[FleetOrder]
var queued_at #are you waiting for repairs at a dock? which one?

var fuel_consumption

signal fleetSelected(fleet, selectedBool)
signal orderRecieved(orderType)
signal engagingTarget(thisfleet, target)

# Called when the node enters the scene tree for the first time.

		
func accept_order(order: FleetOrder):
	current_order = order
	orderRecieved.emit(order.type)
	_on_new_order()
	print(order.type)

# Called when a new order is accepted
func _on_new_order() -> void:
	match current_order.type:
		FleetOrder.OrderType.ESCORT:
			_setup_escort()
			#print(self," escorting")
		FleetOrder.OrderType.MOVE:
			#print(self," moving")
			pass
		FleetOrder.OrderType.REPAIR:
			_setup_repair()
			pass
		FleetOrder.OrderType.PATROL:
			#print(self," patrolling")
			_setup_patrol()
		FleetOrder.OrderType.INTERCEPT:
			#print(self," intercepting")
			pass
		FleetOrder.OrderType.MERGE:
			#print(self," merging")
			current_order.target.incomingMerges.append(self)
		_:
			pass
		
func _process(delta: float) -> void:
	queue_redraw()
	if current_order == null:
		return
	#print(current_order.type, " ",navigation_agent.target_position)
	match current_order.type:
		FleetOrder.OrderType.ESCORT:
			_update_escort(delta)
		FleetOrder.OrderType.MOVE:
			_update_move(delta)
		FleetOrder.OrderType.PATROL:
			_update_patrol(delta)
		FleetOrder.OrderType.INTERCEPT:
			_update_intercept(delta)
		FleetOrder.OrderType.MERGE:
			_update_merge(delta)
		FleetOrder.OrderType.SHADOW:
			_update_shadow(delta)
		FleetOrder.OrderType.ENGAGE:
			_update_engage(delta)
		FleetOrder.OrderType.REPAIR:
			_update_repair(delta)
	if speed>1.0:
		controller.team_fuel -= fuel_consumption * delta

func estimate_power():
	var estimate = 1
	for ship in shipsIncluded:
		estimate += 1
		if ship.shipClass == "BB" or ship.shipClass == "CV":
			estimate +=5
		elif ship.shipClass == "CA" or ship.shipClass == "BC":
			estimate +=3
		elif ship.shipClass == "CL":
			estimate +=1
	return estimate

func addShip(ship: Node2D):
	shipsIncluded.append(ship)
	ship.fleet = self
	if shipsIncluded.size() == 1:
		flagship = ship
	
func removeShip(ship: Node2D):
	shipsIncluded.erase(ship)
	if (flagship == ship and shipsIncluded.size()>0):
		flagship = shipsIncluded[randi() % shipsIncluded.size()]
		
func set_selected(selected: bool):
	$selectiongraphic.visible = selected
	isSelected = selected
	fleetSelected.emit(self, selected)
				
#setups
func _setup_escort() -> void:
	# Could assign formation or something
	pass
		
func _setup_patrol() -> void:
	patrol_points.clear()
	patrol_index = 0
	var center = current_order.position
	if current_order.extra_data.has("Patrol Route"):
		patrol_points = current_order.extra_data["Patrol Route"]
	else:
		var radius = 50.0  # Designer-tweakable
		var count = 4       # Number of patrol points

		for i in count:
			var angle = TAU * float(i) / count
			var offset = Vector2(cos(angle), sin(angle)) * radius
			var raw_point = center + offset

			# Snap to nearest valid point on navmesh
			var valid_point = _get_valid_patrol_point(raw_point, navigation_agent)
			patrol_points.append(valid_point)
	queue_redraw()

func _get_valid_patrol_point(point: Vector2, nav_agent: NavigationAgent2D) -> Vector2:
	# Snap the point to the closest valid location on the navmesh
	var nav_map := nav_agent.get_navigation_map()
	return NavigationServer2D.map_get_closest_point(nav_map, point)

func _setup_repair():
	var dockyards = current_order.extra_data["potential_dockyards"]
	var target_dockyard := choose_best_dockyard(dockyards)
	if target_dockyard == null:
		return
	reserved_berths.clear()
	for ship in shipsIncluded:
		var berth_index = target_dockyard.reserve_berth(ship)
		if berth_index == -1:
			target_dockyard.queued_ships.append(ship)
			reserved_berths[ship] = null
		else:
			reserved_berths[ship] = berth_index
	current_order.target = target_dockyard
	_move_towards(current_order.target.global_position)

func choose_best_dockyard(dockyards: Array) -> Node2D:
	if dockyards.is_empty():
		return null

	var any_free := false

	# First pass: detect if ANY dockyard has free berths
	for dy in dockyards:
		if _count_free_berths(dy) > 0:
			any_free = true
			break

	var best_dockyard = null
	var best_score := INF

	for dy in dockyards:
		var free := _count_free_berths(dy)
		var distance := global_position.distance_to(dy.global_position)

		var score := 0.0

		if any_free:
			# CASE A — At least one dockyard has free berths
			# More free berths = better (negative weight)
			# Shorter distance = better
			#
			# Weighting:
			#   free berths dominate choice
			#   distance breaks ties
			score = -free * 1000 + distance

		else:
			# CASE B — No free berths anywhere
			# Use queue + incoming load + distance
			var queued  = dy.queued_ships.size()
			var incoming = dy.incoming_ships.size()

			# Weighted scoring:
			#   fewer queued ships = better
			#   fewer incoming ships = better
			#   shorter distance = better
			score = queued * 100 + incoming * 50 + distance

		if score < best_score:
			best_score = score
			best_dockyard = dy
	return best_dockyard
	
func _count_free_berths(dy) -> int:
	var count := 0
	for berth in dy.berths:
		if berth["occupied"] == false and berth["reserved_by"] == null:
			count += 1
	return count


# --- Behavior implementations ---
func _update_escort(_delta: float) -> void:
	if current_order.target and current_order.target.is_inside_tree():
		var target_pos = current_order.target.global_position
		_move_towards(target_pos)

func _update_move(_delta: float) -> void:
	#change to setup
	print("moving")
	_move_towards(current_order.position)

func _update_patrol(_delta: float) -> void:
	if patrol_points.is_empty():
		return

	var target_pos = patrol_points[patrol_index]
	var dist = global_position.distance_to(target_pos)

	if dist < 15.0:
		patrol_index = (patrol_index + 1) % patrol_points.size()

	_move_towards(patrol_points[patrol_index])

func _update_intercept(_delta: float) -> void:
	if current_order.attackTarget == null:
		#need to ask for new order?
		return

	# Extract target data
	var last_seen_pos: Vector2 = current_order.attackTarget.position
	var target_heading: Vector2 = current_order.attackTarget.heading.normalized()
	var target_speed: float = current_order.attackTarget.speed
	var time_last_seen: float = current_order.attackTarget.last_seen

	# Estimate time since last seen
	var time_since_seen = Time.get_ticks_msec() / 1000.0 - time_last_seen

	# Predict target position
	var predicted_pos = last_seen_pos + target_heading * target_speed * time_since_seen * (1440.0/2000.0)

	# Move toward predicted position
	_move_towards(predicted_pos)

func _update_repair(_delta):
	if current_order.target == null:
		return
	if inPort == current_order.target:
		return
	if navigation_agent.is_navigation_finished() and (current_order.target.global_position-global_position).length()<5:
		var eraseKeys = []
		enter_port(current_order.target)
		for ship in reserved_berths.keys():
			var berth_index = reserved_berths[ship]
			if berth_index != null:
				current_order.target.berth_ship(current_order.target.berths[berth_index],ship)
				eraseKeys.append(ship)
		for key in eraseKeys:
			reserved_berths.erase(key)
	
func on_repair_complete():
		exit_port()
		if pending_orders.size()>0:
			accept_order(pending_orders[0])
		else:
			current_order = null

func enter_port(port: dockyard):
	inPort = port
	visible = false
	port.admit_fleet(self)

func exit_port():
	inPort.eject_fleet(self)
	inPort = null
	visible = true

func _update_merge(_delta):
	if not is_instance_valid(current_order.target):
		# target already disbanded (e.g. merged elsewhere first) — drop the order
		current_order = null
		return
	set_movement_target(current_order.target.global_position)
	if (current_order.target.global_position - global_position).length() < current_order.extra_data.mergeDistance:
		current_order.target.incomingMerges.erase(self)
		current_order.extra_data.mergeFunction.call(self, current_order.target)

func _update_shadow(_delta):
	var target = current_order.attackTarget
	if target == null or not target.is_live:
		current_order = null
		return
	var moveTarget = target.position + 50*((global_position - target.position).normalized())
	set_movement_target(moveTarget)

func _update_engage(_delta):
	var target = current_order.attackTarget
	if target == null or not target.is_live:
		current_order = null
		return
	set_movement_target(target.position)
	var now = Time.get_ticks_msec() / 1000.0
	if abs(now - target.last_seen) < 0.1:
		if target.is_live and (global_position - target.position).length() < 15:
			engagingTarget.emit(self, target.fleet_id)

func _move_towards(target_pos: Vector2) -> void:
	if inPort != null:
		exit_port()
	if navigation_agent.target_position != target_pos:
		set_movement_target(target_pos)


func get_ship_fuel_multiplier(ship_type):
	match ship_type:
		"BB": return 4.0   # Battleship
		"CV": return 3.5   # Carrier
		"CA": return 2.0   # Heavy cruiser
		"CL": return 1.5   # Light cruiser
		"DD": return 1.0   # Destroyer
		"SS": return 0.8   # Submarine
		_: return 1.0
