extends basic_fleet
class_name mil_fleet

var controller

var admiral: String = "basdbias"
var flagship:Node2D
var designation: String #set by fleet manager - looks like A, A1, B etc
var targetDestinations = []
var isSelected

#merging
var incomingMerges = []

#patrolling
var patrolling
var patrol_points: Array[Vector2] = []
var patrol_index: int = 0
#repairing
var reserved_berths = {}
var inPort = null # which which which, port are you in.

#holding
var _hold_elapsed: float = 0.0

#repairing (continued)
var _repairs_done_early := false   # all ships finished repairs before the fleet reached port

var current_order: FleetOrder
var pending_orders: Array[FleetOrder]
var queued_at #are you waiting for repairs at a dock? which one?

var fuel_consumption

signal fleetSelected(fleet, selectedBool)
signal orderRecieved(orderType)
# Fired whenever an order stops being current, for ANY reason.
# reason examples: "replaced", "completed", "target lost", "timeout", "ships joined"
signal orderEnded(order, reason)
signal engagingTarget(thisfleet, target)


# ============================================================
# ORDER LIFECYCLE
# ============================================================
# Rules:
#   - Never write `current_order = null` anywhere else. Use _drop_order()
#     (order abandoned / invalid) or _complete_order() (order finished,
#     advance to the next queued order).
#   - Every order type's side effects are undone in _cleanup_order().

func accept_order(order: FleetOrder):
	# Clean up whatever we were doing before we overwrite it
	if current_order != null:
		var old = current_order
		_cleanup_order(old)
		orderEnded.emit(old, "replaced")
	current_order = order
	orderRecieved.emit(order.type)
	_on_new_order()
	print(self, " order type recieved ", order.type)

# Order abandoned or became invalid. Does NOT advance the queue.
func _drop_order(reason: String = "dropped") -> void:
	_end_order(false, reason)

# Order finished successfully. Advances to the next pending order if any.
func _complete_order(reason: String = "completed") -> void:
	_end_order(true, reason)

func _end_order(advance: bool, reason: String) -> void:
	var finished = current_order
	if finished == null:
		return
	_cleanup_order(finished)
	current_order = null
	orderEnded.emit(finished, reason)
	if advance and pending_orders.size() > 0:
		accept_order(pending_orders.pop_front())

# Undo everything an order set up. Must be safe to call more than once
# and safe when targets have already been freed.
func _cleanup_order(order: FleetOrder) -> void:
	match order.type:
		FleetOrder.OrderType.MERGE:
			if is_instance_valid(order.target) and "incomingMerges" in order.target:
				order.target.incomingMerges.erase(self)
		FleetOrder.OrderType.REPAIR:
			_cleanup_repair(order)
		FleetOrder.OrderType.PATROL:
			patrol_points.clear()
			patrol_index = 0
			queue_redraw()
		FleetOrder.OrderType.HOLD:
			_hold_elapsed = 0.0
		_:
			pass

func _cleanup_repair(order: FleetOrder) -> void:
	var dy = order.target
	if is_instance_valid(dy):
		# Releases reservations, leaves the queue, frees any berths our ships hold
		dy.cancel_fleet(self)
	_repairs_done_early = false
	# NOTE: deliberately NOT calling exit_port(). A fleet that is docked stays
	# docked until it next moves (_move_towards handles leaving).


func _exit_tree() -> void:
	# Fleet is being freed (disbanded, merged away, scene change)
	if current_order != null:
		_cleanup_order(current_order)
	if inPort != null and is_instance_valid(inPort):
		inPort.eject_fleet(self)


# Called when a new order is accepted
func _on_new_order() -> void:
	match current_order.type:
		FleetOrder.OrderType.ESCORT:
			_setup_escort()
		FleetOrder.OrderType.HOLD:
			_setup_hold()
		FleetOrder.OrderType.MOVE:
			pass
		FleetOrder.OrderType.REPAIR:
			_setup_repair()
		FleetOrder.OrderType.PATROL:
			_setup_patrol()
		FleetOrder.OrderType.INTERCEPT:
			pass
		FleetOrder.OrderType.MERGE:
			current_order.target.incomingMerges.append(self)
		_:
			pass

func _process(delta: float) -> void:
	queue_redraw()
	if current_order == null:
		return
	match current_order.type:
		FleetOrder.OrderType.ESCORT:
			_update_escort(delta)
		FleetOrder.OrderType.HOLD:
			_update_hold(delta)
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
		_:
			pass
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

# HOLD order extra_data (all optional):
#   "wait_for_ships": Array   - complete when ALL of these ships are in this fleet.
#                               Dropped if any of them is freed (sunk) first.
#   "until":          Callable - func(fleet) -> bool. Complete when it returns true.
#   "abort_if":       Callable - func(fleet) -> bool. Drop the order when true.
#   "timeout":        float    - game-time seconds. Completes with reason "timeout".
# With none of these set, the hold lasts until another order replaces it
# (this is what a freshly created fleet gets).
func _setup_hold() -> void:
	_hold_elapsed = 0.0
	# Nothing to cancel if we aren't in the tree yet (fleet creation)
	if not is_inside_tree() or navigation_agent == null:
		return
	# Clearing the nav target at our own position makes us stop.
	# Deliberately NOT calling exit_port(): holding in port stays in port.
	set_movement_target(global_position)

func _update_hold(delta: float) -> void:
	var extra = current_order.extra_data
	_hold_elapsed += delta

	# 1) Abort condition
	var abort_cb = extra.get("abort_if", null)
	if abort_cb is Callable and abort_cb.is_valid() and abort_cb.call(self):
		_drop_order("hold aborted")
		return

	# 2) Waiting for specific ships to join us
	var wait_ships: Array = extra.get("wait_for_ships", [])
	if not wait_ships.is_empty():
		var all_joined := true
		for s in wait_ships:
			if not is_instance_valid(s):
				_drop_order("awaited ship lost")
				return
			if s.fleet != self:
				all_joined = false
		if all_joined:
			_complete_order("ships joined")
			return

	# 3) Custom completion predicate
	var until_cb = extra.get("until", null)
	if until_cb is Callable and until_cb.is_valid() and until_cb.call(self):
		_complete_order("condition met")
		return

	# 4) Timeout
	var timeout: float = extra.get("timeout", 0.0)
	if timeout > 0.0 and _hold_elapsed >= timeout:
		_complete_order("timeout")
		return

func _setup_repair():
	var dockyards = current_order.extra_data["potential_dockyards"]
	var target_dockyard := choose_best_dockyard(dockyards)
	if target_dockyard == null:
		# Nothing to repair at - don't sit on a dead order
		_drop_order("no dockyard")
		return
	reserved_berths.clear()
	_repairs_done_early = false
	for ship in shipsIncluded:
		var berth_index = target_dockyard.reserve_berth(ship)
		if berth_index == -1:
			target_dockyard.queued_ships.append(ship)
			reserved_berths[ship] = null
		else:
			reserved_berths[ship] = berth_index
	current_order.target = target_dockyard
	if inPort == target_dockyard:
		_berth_reserved_ships()   # already docked - no need to sail anywhere
	else:
		_move_towards(target_dockyard.global_position)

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
			# More free berths = better (negative weight), distance breaks ties
			score = -free * 1000 + distance
		else:
			# CASE B — No free berths anywhere
			# fewer queued, fewer incoming, shorter distance = better
			var queued  = dy.queued_ships.size()
			var incoming = dy.incoming_ships.size()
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
	var target = current_order.target
	if is_instance_valid(target) and target.is_inside_tree():
		_move_towards(target.global_position)
	else:
		# Convoy gone (sunk / disbanded) - escort order is meaningless now
		_drop_order("escort target lost")

func _update_move(_delta: float) -> void:
	#change to setup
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
	if not is_instance_valid(current_order.attackTarget):
		_drop_order("intercept target lost")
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
	if not is_instance_valid(current_order.target):
		_drop_order("dockyard lost")
		return
	if inPort == current_order.target:
		return
	if _has_arrived_at(current_order.target):
		enter_port(current_order.target)
		_berth_reserved_ships()
		if _repairs_done_early:
			_complete_order("repaired")

# Move the ships we hold reservations for into their berths.
# Docking and berthing are separate steps: a fleet can be docked with nobody berthed.
func _berth_reserved_ships() -> void:
	var dy = current_order.target
	var eraseKeys = []
	for ship in reserved_berths.keys():
		var berth_index = reserved_berths[ship]
		if berth_index != null:
			dy.berth_ship(dy.berths[berth_index], ship)
			eraseKeys.append(ship)
	for key in eraseKeys:
		reserved_berths.erase(key)

func _has_arrived_at(node: Node2D) -> bool:
	return navigation_agent.is_navigation_finished() \
		and (node.global_position - global_position).length() < 5

# Called by the dockyard when the last of this fleet's ships leaves its berth.
# REPAIR is the whole "return to port, repair, stay" order: once repairs are
# done the order completes but the fleet STAYS docked until it next moves.
func on_repair_complete():
	if current_order == null or current_order.type != FleetOrder.OrderType.REPAIR:
		return   # stale callback (order was replaced) - ignore
	if inPort != current_order.target:
		# queued ships got berths and finished while we were still sailing in;
		# finish the order when we arrive
		_repairs_done_early = true
		return
	# Stay docked: _move_towards() will take us out when we next sail.
	# Advances to the next pending order if there is one (and pops it from
	# the queue), otherwise leaves the fleet with no order.
	_complete_order("repaired")

func enter_port(port: dockyard):
	inPort = port
	visible = false
	port.admit_fleet(self)

func exit_port():
	if inPort == null:
		return
	inPort.eject_fleet(self)
	inPort = null
	visible = true

func _update_merge(_delta):
	if not is_instance_valid(current_order.target):
		# target already disbanded (e.g. merged elsewhere first) — drop the order
		_drop_order("merge target lost")
		return
	set_movement_target(current_order.target.global_position)
	if (current_order.target.global_position - global_position).length() < current_order.extra_data.mergeDistance:
		current_order.target.incomingMerges.erase(self)
		current_order.extra_data.mergeFunction.call(self, current_order.target)

func _update_shadow(_delta):
	var target = current_order.attackTarget
	if not is_instance_valid(target) or not target.is_live:
		_drop_order("shadow target lost")
		return
	var moveTarget = target.position + 50*((global_position - target.position).normalized())
	set_movement_target(moveTarget)

func _update_engage(_delta):
	var target = current_order.attackTarget
	if not is_instance_valid(target) or not target.is_live:
		_drop_order("engage target lost")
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
