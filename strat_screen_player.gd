extends Node2D

@export var detection_manager: Node
@export var fleet_manager: Node
var max_fuel = 20000.0
var team_fuel = 20000.0
var team_fuel_regen = 15.0

var team = 1
var myfleets = []
var myPorts = []
var my_convoys = []
var enemies_detected = []

var selectingFleets = true
var selectingPorts = true
var selectingIntel = true
var selectedFleets = []
var selectedPorts= []
var selectedDetections= []
var _box_selecting := false   # true while select_in_rect is adding fleets


#controls management
var mouse_press_pos := Vector2.ZERO
var is_dragging := false
var is_right_dragging:=false
var drag_started:=false
var drag_start := Vector2.ZERO
var drag_end := Vector2.ZERO
var path_points: Array[Vector2] =[]
var area_points =[]
@onready var overlay = $InputOverlay
const CLOSE_THRESHOLD := 32.0 # pixels
const DRAG_THRESHOLD := 8.0   # minimum movement to count as drag
	#targetting and cursor management

var slow_motion := true
var slow_scale := 0.25
@export var cursor_controller: Node2D

var pendingInput = 0 #only used where the nextMouse is unclear -> target enemy and target ally specifically
var nextMouse:nextMouseOptions = nextMouseOptions.Default:
	set(value):
		nextMouse = value
		enter_targetting_mode(value) 
enum nextMouseOptions {Default, Define_Route, Define_Area, Attack_Enemy, Target_Port, Target_Ally, Force_Move }

signal selected_fleet_change(newSelectedFleets)
signal selected_port_change(newSelectedPorts)
signal selected_detections_change(newSelectedPorts)
signal order_cancelled()
# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	team_fuel=min(team_fuel+team_fuel_regen*delta, max_fuel)
	queue_redraw()

func _ready():
	for port in get_tree().get_nodes_in_group("dockyards"): # only military dockyards
		if port.team ==team:
			myPorts.append(port)

func _unhandled_input(event: InputEvent) -> void:
	# Helper lambdas (optional) to keep code readable
	var get_pos := func() -> Vector2: return get_global_mouse_position()
	# --- Mouse button pressed ---
	if event is InputEventMouseButton and event.pressed:
		mouse_press_pos = get_pos.call()

		# LEFT BUTTON pressed
		if event.button_index == MOUSE_BUTTON_LEFT:
			match nextMouse:
				nextMouseOptions.Define_Route:
					# Treat left press as starting a route (same as right-drag)
					is_right_dragging = true
					drag_started = false
					path_points.clear()
					change_next_input(nextMouseOptions.Default)
					overlay.path_points = path_points
					overlay.show_path = drag_started
					overlay.queue_redraw()
				nextMouseOptions.Define_Area:
					# Start collecting area points for left-button drag
					is_dragging = false
					drag_started = false
					area_points.clear()
					change_next_input(nextMouseOptions.Default)
				_:
					# Default selection behaviour
					is_dragging = false

		# RIGHT BUTTON pressed
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			# Only allow right-button orders if fleets selected (same as before)
			if selectedFleets.size() > 0:
				match nextMouse:
					nextMouseOptions.Define_Area:
					# Start collecting area points for right-button drag
						is_right_dragging = true
						drag_started = false
						area_points.clear()
						change_next_input(nextMouseOptions.Default)
					_:
						# Default right-drag route behaviour
						is_right_dragging = true
						drag_started = false
						path_points.clear()
						overlay.path_points = path_points
						overlay.show_path = drag_started
						overlay.queue_redraw()


	# --- Mouse button released ---
	elif event is InputEventMouseButton and not event.pressed:
		# LEFT BUTTON released
		if event.button_index == MOUSE_BUTTON_LEFT:
			match nextMouse:
				nextMouseOptions.Define_Route:
					# Treat left release like right release (issue route/move)
					if drag_started:
						var end_pos = get_pos.call()
						if path_points.size() > 2 and end_pos.distance_to(path_points[0]) < CLOSE_THRESHOLD:
							# Issue patrol order with path_points as extra_data['Patrol Route']
							var avg = Vector2()
							for path_point in path_points:
								avg += path_point
							avg = avg/path_points.size()
							for fleet in selectedFleets:
								issue_patrol_order(fleet,avg,path_points.duplicate())
							path_points.clear()
							overlay.path_points = path_points.duplicate()
							overlay.show_path = drag_started
							overlay.queue_redraw()

					else:
						# simple left-click while in Define_Route: cancel
						nextMouse = nextMouseOptions.Default
					is_right_dragging = false
					drag_started = false

				nextMouseOptions.Define_Area:
					# Finish area definition for left-button
					if area_points.size() > 0:
						# Add final point
						area_points.append(get_pos.call())
						# Test closure: first vs last
						if area_points.size() > 2 and area_points[-1].distance_to(area_points[0]) < CLOSE_THRESHOLD:
							# Enclosed area defined: handle area (area_points)
							var avg = Vector2()
							for point in area_points:
								avg +=point 
							avg = avg/area_points.size()
							for fleet in selectedFleets:
								issue_roam_order(fleet,avg, area_points)
							overlay.area_points = area_points
							overlay.show_area = drag_started
							overlay.queue_redraw()
						else:
							# Not closed: do nothing
							pass
					is_dragging = false
					drag_started = false

				nextMouseOptions.Target_Port:
						#check if click was on a port
						var onport = null
						for port in myPorts:
							if mouse_press_pos.distance_to(port.global_position) <= 5:
								onport = port
						if onport!= null:
							for fleet in selectedFleets:
								issue_repair_order(fleet, [onport])
								change_next_input(nextMouseOptions.Default)
						else:
							for fleet in selectedFleets:
								issue_repair_order(fleet, myPorts)
							change_next_input(nextMouseOptions.Default)
				
				nextMouseOptions.Target_Ally:
					var onFleet = null
					for fleet in myfleets:
						if mouse_press_pos.distance_to(fleet.global_position) <= 5:
							onFleet = fleet
					if onFleet != null:
						for fleet in selectedFleets:
							match pendingInput:
								2:
									issue_escort_order(fleet, [onFleet])
								9:
									issue_merge_order(fleet, [onFleet])
								_:
									pass
						change_next_input(nextMouseOptions.Default)
				
				nextMouseOptions.Force_Move:
					for fleet in selectedFleets:
							issue_move_order(fleet, mouse_press_pos)
							change_next_input(nextMouseOptions.Default)
				
				nextMouseOptions.Attack_Enemy:
					var target = cursor_controller.current_magnet_target
					if target:
						for fleet in selectedFleets:
							issue_engage_order(fleet, target)
							change_next_input(nextMouseOptions.Default)
					else:
						# Left click elsewhere does nothing
						pass

				_:
					# Default left-release selection behaviour
					if is_dragging:
						drag_end = get_pos.call()
						var rect := Rect2(drag_start, drag_end - drag_start).abs()
						var additive := Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_CTRL)
						select_in_rect(rect, additive)
						is_dragging = false
					else:
						if not Input.is_key_pressed(KEY_SHIFT) and not Input.is_key_pressed(KEY_CTRL):
							deselect_all()
							print("blank press")

		# RIGHT BUTTON released
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			
			# Only proceed if fleets selected (same as before)
			if selectedFleets.size() > 0:
				match nextMouse:
					nextMouseOptions.Define_Area:
						# Finish area definition for right-button
						if area_points.size() > 0:
							area_points.append(get_pos.call())
							if area_points.size() > 2 and area_points[-1].distance_to(area_points[0]) < CLOSE_THRESHOLD:
								# Enclosed area defined: handle area (area_points)
								# e.g. handle_defined_area(area_points)
								pass
							else:
								# Not closed: handle as open polyline or cancel
								pass
						is_right_dragging = false
						drag_started = false
					
					nextMouseOptions.Target_Port:
						#check if click was on a port
						#otherwise:
						for fleet in selectedFleets:
							issue_repair_order(fleet, myPorts)
							change_next_input(nextMouseOptions.Default)
					
					nextMouseOptions.Force_Move:
						for fleet in selectedFleets:
								issue_move_order(fleet, mouse_press_pos)
								change_next_input(nextMouseOptions.Default)
						
					nextMouseOptions.Attack_Enemy:
						var target = cursor_controller.current_magnet_target
						if target:
							for fleet in selectedFleets:
								issue_engage_order(fleet, target)
								change_next_input(nextMouseOptions.Default)
						else:
							# Right click elsewhere cancels targeting
							change_next_input(nextMouseOptions.Default)	
						
					_:
						# --- SMART CONTEXTUAL RIGHT CLICK ---
						var ctx = _get_context_target(mouse_press_pos)
						print(ctx)
						match ctx.type:
							"enemy":
								for fleet in selectedFleets:
									issue_engage_order(fleet, ctx.target)
								change_next_input(nextMouseOptions.Default)

							"ally":
								for fleet in selectedFleets:
									issue_escort_order(fleet, [ctx.target])
								change_next_input(nextMouseOptions.Default)

							"port":
								for fleet in selectedFleets:
									issue_repair_order(fleet, [ctx.target])
								change_next_input(nextMouseOptions.Default)

							"none":
								# FALL BACK TO ORIGINAL MOVE/PATROL LOGIC
								if drag_started:
									
									var end_pos = get_pos.call()
									if path_points.size() > 2 and end_pos.distance_to(path_points[0]) < CLOSE_THRESHOLD:
										var avg := Vector2()
										for p in path_points:
											avg += p
										avg /= path_points.size()

										for fleet in selectedFleets:
											issue_patrol_order(fleet, avg, path_points.duplicate())

										path_points.clear()
										overlay.path_points = path_points
										overlay.show_path = drag_started
										overlay.queue_redraw()
									else:
										# TODO: move along path
										pass
								else:
									var move_pos = get_pos.call()
									var delayed = Input.is_key_pressed(KEY_SHIFT)
									for fleet in selectedFleets:
										issue_move_order(fleet, move_pos, delayed)

								is_right_dragging = false
								drag_started = false

	# --- Mouse motion handling ---
	elif event is InputEventMouseMotion:
		var current_pos = get_pos.call()

		# If Define_Route and left button is held, treat left-drag as right-drag
		var left_held = (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
		var right_held = (event.button_mask & MOUSE_BUTTON_MASK_RIGHT) != 0

		# --- Selection rectangle (default left-drag) ---
		if left_held and nextMouse == nextMouseOptions.Default:
			if not is_dragging and mouse_press_pos.distance_to(current_pos) > DRAG_THRESHOLD:
				is_dragging = true
				drag_start = mouse_press_pos
			if is_dragging:
				drag_end = current_pos

		# --- Route building (right-drag or left-as-route) ---
		if (right_held and selectedFleets.size() > 0 and nextMouse != nextMouseOptions.Define_Area) or (left_held and nextMouse == nextMouseOptions.Define_Route):
			# Use the same logic for building path_points
			if not drag_started and mouse_press_pos.distance_to(current_pos) > DRAG_THRESHOLD:
				drag_started = true
				# append the initial anchor
				path_points.append(mouse_press_pos)
			if drag_started and (path_points.size() == 0 or current_pos.distance_to(path_points[-1]) > 4.0):
				path_points.append(current_pos)
			overlay.path_points = path_points.duplicate()
			overlay.show_path = drag_started
			overlay.queue_redraw()
		# --- Area building (either button when in Define_Area) ---
		if nextMouse == nextMouseOptions.Define_Area and (left_held or right_held):
			# Start area capture when movement exceeds threshold
			if not drag_started and mouse_press_pos.distance_to(current_pos) > DRAG_THRESHOLD:
				drag_started = true
				# seed with initial point
				area_points.append(mouse_press_pos)
			# append points while dragging, but avoid too-dense points
			if drag_started and (area_points.size() == 0 or current_pos.distance_to(area_points[-1]) > 4.0):
				area_points.append(current_pos)

func change_next_input(inputType: nextMouseOptions):
	nextMouse = inputType

func enter_targetting_mode(mode):
	match mode:
		nextMouseOptions.Default:
			cursor_controller.set_mode(CursorController.CursorMode.DEFAULT)

		nextMouseOptions.Define_Route, nextMouseOptions.Define_Area:
			cursor_controller.set_mode(CursorController.CursorMode.DEFAULT)

		nextMouseOptions.Attack_Enemy:
			cursor_controller.set_mode(CursorController.CursorMode.ATTACK_ENEMY, enemies_detected)

		nextMouseOptions.Target_Port:
			cursor_controller.set_mode(CursorController.CursorMode.TARGET_PORT, myPorts)

		nextMouseOptions.Target_Ally:
			cursor_controller.set_mode(CursorController.CursorMode.TARGET_ALLY, myfleets)

		nextMouseOptions.Force_Move:
			cursor_controller.set_mode(CursorController.CursorMode.FORCE_MOVE)

func _draw():
	if is_dragging:
		var rect := Rect2(drag_start, drag_end - drag_start).abs()
		draw_rect(rect, Color(0, 0.5, 1, 0.3), true)
		draw_rect(rect, Color(0, 0.5, 1), false)

func select_in_rect(rect: Rect2, preserve_existing: bool):
	if not preserve_existing:
		deselect_all()

	var space_state = get_world_2d().direct_space_state
	var query = PhysicsShapeQueryParameters2D.new()
	query.transform = Transform2D.IDENTITY
	query.shape = RectangleShape2D.new()
	query.shape.extents = rect.size / 2
	query.transform.origin = rect.position + rect.size / 2
	query.collide_with_areas = true

	var results = space_state.intersect_shape(query)

	
	# --- EXISTING FLEET SELECTION ---
	if selectingFleets:
		_box_selecting = true
		for result in results:
			var fleet = result.collider.get_parent()
			if fleet and fleet is mil_fleet and not selectedFleets.has(fleet) and fleet.visible:
				fleet.set_selected(true)
			elif fleet and fleet is supplyFleet:
				pass	
				#print(fleet.shipsIncluded)
		_box_selecting = false
		if selectedFleets.size() > 0:
			return

	# --- EXISTING PORT SELECTION ---
	if selectingPorts:
		for result in results:
			var port = result.collider
			if port and port is Merchant_Port and not selectedPorts.has(port):
				selectedPorts.append(port)
				selected_port_change.emit(selectedPorts)
				
	# --- SELECTING INTEL CONTACTS ---
	if selectingIntel:
		for result in results:
			var collider = result.collider

			if collider is Area2D and collider.has_meta("intel_contact"):
				var contact_id = collider.get_meta("target_id")
				var intel_team = collider.get_meta("team")
				var contact = detection_manager.intel_data[team].get(contact_id)
				if contact && intel_team == team:
					selectedDetections.append(contact)
					selected_detections_change.emit(selectedDetections)
		return

func _is_additive() -> bool:
	return _box_selecting or Input.is_key_pressed(KEY_CTRL)

func onFleetSelected(fleet, selected):
	if selected:
		if not _is_additive():
			# deselect everyone EXCEPT the fleet being selected
			print("here")
			for other in selectedFleets.duplicate():
				if other != fleet:
					other.set_selected(false)
		if not selectedFleets.has(fleet):
			selectedFleets.append(fleet)
	else:
		selectedFleets.erase(fleet)
	selected_fleet_change.emit(selectedFleets)

func deselect_all():
	deselect_all_fleets()
	deselect_all_ports()
	deselect_all_detections()

func deselect_all_fleets():
	while selectedFleets.size() >0:
		selectedFleets[0].set_selected(false)
		
func deselect_all_ports():
	selectedPorts = []
	selected_port_change.emit(selectedPorts)
		
func deselect_all_detections():
	selectedDetections = []
	selected_detections_change.emit(selectedDetections)	
		
func on_fleet_added(fleet):
	if fleet.team == team:
		if fleet is mil_fleet:
			myfleets.append(fleet)
		elif fleet is supplyFleet:
			my_convoys.append(fleet)

func on_fleet_removed(fleet):
	if fleet.team == team:
		if fleet is mil_fleet:
			myfleets.erase(fleet)
		elif fleet is supplyFleet:
			my_convoys.erase(fleet)

func on_enemy_detected(intel_node, detecting_team):
	if detecting_team == team:
		enemies_detected.append(intel_node)

func on_enemy_lost(intel_node):
	if enemies_detected.has(intel_node):
		enemies_detected.erase(intel_node)

func issue_hold_order(fleet: mil_fleet, delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.hold(), delayed)

func issue_move_order(fleet: mil_fleet, pos: Vector2, delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.move(pos), delayed)

func issue_patrol_order(fleet: mil_fleet, center: Vector2, route: Array[Vector2], delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.patrol(center, route), delayed)

func issue_roam_order(fleet: mil_fleet, center: Vector2, area: Array[Vector2], delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.roam(center, area), delayed)

func issue_merge_order(fleet: mil_fleet, target, delayed := false):
	OrderDispatcher.dispatch(fleet, OrderFactory.merge(target, fleet_manager.merge_fleets,null), delayed)

func issue_repair_order(fleet: mil_fleet, potential_ports := [], delayed := false):
	if potential_ports.is_empty():
		potential_ports = myPorts
	OrderDispatcher.dispatch(fleet, OrderFactory.repair(potential_ports), delayed)

func issue_escort_order(fleet: mil_fleet, potential_targets := [], delayed := false):
	if potential_targets.is_empty():
		potential_targets = my_convoys
	var target = potential_targets.pick_random()
	OrderDispatcher.dispatch(fleet, OrderFactory.escort(target), delayed)

func issue_engage_order(fleet: mil_fleet, target_node, delayed := false):
	var target = detection_manager.intel_data[team][target_node.get_meta("target_id")]
	OrderDispatcher.dispatch(fleet, OrderFactory.engage(target), delayed)
	
func _get_context_target(pos: Vector2):
	var space := get_world_2d().direct_space_state

	var query := PhysicsPointQueryParameters2D.new()
	query.position = pos
	query.collide_with_areas = true
	query.collide_with_bodies = false

	var results := space.intersect_point(query, 8) # up to 8 hits

	for r in results:
		print(r.collider)
		var area = r.collider
		
		# Enemy intel contacts (Area2D)
		if area in enemies_detected:
			print("attacking ", area)
			return {"type": "enemy", "target": area}

		# Friendly fleet selection areas (child Area2D)
		if area.get_parent() in my_convoys:
			print("escorting ", area.get_parent())
			return {"type": "ally", "target": area.get_parent()}

		# Friendly ports (Area2D)
		if area is Merchant_Port:
			var mil_dock = area.get_node_or_null("Military Dockyard")
			if mil_dock and mil_dock in myPorts:
				print("repairing at ", mil_dock)
				return {"type": "port", "target": mil_dock}

	return {"type": "none", "target": null}

func merge_all_selected(delayed := false) -> void:
	if selectedFleets.size() < 2:
		return

	var primary_fleet = selectedFleets[0]
	issue_hold_order(primary_fleet, delayed)
	for i in range(1, selectedFleets.size()):
		var fleet = selectedFleets[i]

		issue_merge_order(fleet, primary_fleet, delayed)
