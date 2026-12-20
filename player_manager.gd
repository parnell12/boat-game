extends battle_admiral

signal New_Ship_Selected(selected_ships: Array)

enum InputState { IDLE, BOX_SELECT, DIRECTION_DRAG, PATH_DRAG, RADIAL_MENU }

var dir_drag_ships: Array = []
var dir_drag_origin: Vector2 = Vector2.ZERO
var dir_drag_current: Vector2 = Vector2.ZERO

# Visual feedback: each entry is {pos, color, radius, max_radius, age, duration, label}
var command_pings: Array[Dictionary] = []

var input_state: InputState = InputState.IDLE
var selectedShips: Array = []
var selectedPlanes: Array = []
var clickableEnemies: Array = [] # enemy ships and contacts

# Config for giving a path
@export var sample_spacing: float = 32.0        # px between raw samples while dragging
@export var chaikin_iters: int = 3              # smoothing iterations (0 = no smoothing)
@export var path_spacing: float = 24.0          # px desired spacing between output waypoints
@export var min_drag_distance: float = 8.0      # ignore tiny drags
@export var pick_radius: float = 48.0           # fallback click radius for ships

# Controls & UI
@export var group_select_Node: PackedScene
@export var followEscortButton: PackedScene
@onready var preview_line: Line2D = $LinePreview
@onready var ui_layer: CanvasLayer = $CanvasLayer # add a CanvasLayer child for screen-space menus

var active_menu: Control = null
var menu_target_ship: Ship = null

var selectingShips: bool = true:
	set(value):
		selectingShips = value
		if !value:
			_clear_selected_ships()

var selectingPlanes: bool = true:
	set(value):
		selectingPlanes = value
		if !value:
			_clear_selected_planes()

# Drag state
var left_drag_start: Vector2 = Vector2.ZERO
var left_drag_end: Vector2 = Vector2.ZERO
var rc_drag_start: Vector2 = Vector2.ZERO
var rc_path: Array = []

var camera: Camera2D = null


func _ready() -> void:
	preview_line.visible = false
	preview_line.clear_points()


func setup(ships: Array) -> void:
	super(ships)
	for ship in BattleManager.ships:
		if ship.team == team:
			friendlyShips.append(ship)
		else:
			enemyShips.append(ship)
		if !ship.Ship_Selected.is_connected(_on_new_selection) and ship.team == team:
			ship.Ship_Selected.connect(_on_new_selection)
	camera = get_viewport().get_camera_2d()


func on_plane_destroyed(p: plane) -> void:
	if p in selectedPlanes:
		selectedPlanes.erase(p)
	super(p)


func _on_new_ship_spotted(ship, spottingShip: Ship, detectionType) -> void:
	if ship.team == team:
		return
	super(ship, spottingShip, detectionType)
	if !detectedShips[ship].visible:
		detectedShips[ship].visible = true


func _on_spotted_ship_left(ship, spottingShip: Ship, detectionType) -> void:
	if ship.team == team:
		return
	super(ship, spottingShip, detectionType)


# --- Input Entry Point ---

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			_cancel_active_action()
		elif event.keycode == KEY_S or event.keycode == KEY_H:
			_stop_selected_ships()
		return

	if event is InputEventMouseButton:
		var world_pos := get_global_mouse_position()
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if event.pressed:
					_begin_left_action(world_pos, event.shift_pressed)
				elif input_state == InputState.BOX_SELECT or input_state == InputState.DIRECTION_DRAG :
					_finish_left_action(event.shift_pressed)
			MOUSE_BUTTON_RIGHT:
				if event.pressed:
					_begin_right_action(world_pos)
				else:
					_finish_right_action(world_pos)

	elif event is InputEventMouseMotion: 
		if input_state == InputState.BOX_SELECT:
			left_drag_end = get_global_mouse_position()
			queue_redraw()
		elif input_state == InputState.DIRECTION_DRAG:
			dir_drag_current = get_global_mouse_position()
			queue_redraw()



func _process(delta: float) -> void:
	_update_command_pings(delta)
	super(delta)
	if input_state == InputState.PATH_DRAG:
		_update_right_drag(get_global_mouse_position())
	if input_state == InputState.BOX_SELECT:
		queue_redraw()


func _draw() -> void:
	if input_state == InputState.BOX_SELECT:
		var rect := Rect2(left_drag_start, left_drag_end - left_drag_start)
		draw_rect(rect, Color(0, 0.5, 1, 0.3), true)
		draw_rect(rect, Color(0, 0.5, 1, 1), false)

	elif input_state == InputState.DIRECTION_DRAG:
		var dir := (dir_drag_current - dir_drag_origin)
		if dir.length() > 1.0:
			var n := dir.normalized()
			var tip := dir_drag_current
			var head_a := tip - n.rotated(0.45) * 24.0
			var head_b := tip - n.rotated(-0.45) * 24.0
			draw_line(dir_drag_origin, tip, Color(0.2, 0.9, 1.0, 0.9), 3.0)
			draw_line(tip, head_a, Color(0.2, 0.9, 1.0, 0.9), 3.0)
			draw_line(tip, head_b, Color(0.2, 0.9, 1.0, 0.9), 3.0)

	for ping in command_pings:
		var t: float = clampf(ping["age"] / ping["duration"], 0.0, 1.0)
		var ease_t := 1.0 - pow(1.0 - t, 2.0)
		var radius := lerpf(10.0, ping["max_radius"], ease_t)
		var col: Color = ping["color"]
		col.a = (1.0 - t) * 0.85
		draw_arc(ping["pos"], radius, 0.0, TAU, 32, col, 2.5)
		if ping["label"] != "":
			draw_string(ThemeDB.fallback_font, ping["pos"] + Vector2(12, -8), ping["label"], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, col)


# --- Left Click / Box Selection ---

func _begin_left_action(world_pos: Vector2, additive: bool) -> void:
	_close_context_menu()
	left_drag_start = world_pos
	left_drag_end = world_pos

	# Start a direction order if dragging from an already-selected ship
	var hit_ship := _pick_ship_at(world_pos, friendlyShips) if selectingShips else null
	if hit_ship != null and hit_ship.selected and !additive:
		dir_drag_ships = selectedShips.duplicate() if !selectedShips.is_empty() else [hit_ship]
		dir_drag_origin = hit_ship.global_position
		dir_drag_current = world_pos
		input_state = InputState.DIRECTION_DRAG
		return

	input_state = InputState.BOX_SELECT


func _finish_left_action(additive: bool) -> void:
	var prev_state := input_state
	input_state = InputState.IDLE
	queue_redraw()

	if prev_state == InputState.DIRECTION_DRAG:
		_commit_direction_order()
		return

	if left_drag_start.distance_to(left_drag_end) < min_drag_distance:
		var clicked_ship := _pick_ship_at(left_drag_start, friendlyShips) if selectingShips else null
		if clicked_ship != null:
			if !additive:
				_clear_selected_ships()
				_clear_selected_planes()
			clicked_ship.selected = !clicked_ship.selected if additive else true
		elif !additive:
			_clear_selected_ships()
			_clear_selected_planes()
	else:
		if selectingShips:
			_select_ships_in_box(additive)
		if selectingPlanes:
			_select_planes_in_box(additive)


func _select_ships_in_box(additive: bool) -> void:
	var rect := Rect2(left_drag_start, left_drag_end - left_drag_start).abs()
	var ships_in_rect: Array = []

	for ship in friendlyShips:
		if rect.has_point(ship.global_position):
			ship.selected = true
			ships_in_rect.append(ship)
		elif !additive:
			ship.selected = false

	if ships_in_rect.size() > 1 and group_select_Node != null:
		var groupNode = group_select_Node.instantiate()
		groupNode.allShips = friendlyShips
		groupNode.myShips = ships_in_rect
		add_child(groupNode)


func _select_planes_in_box(additive: bool) -> void:
	var rect := Rect2(left_drag_start, left_drag_end - left_drag_start).abs()
	for friendPlane in friendlyPlanes:
		if rect.has_point(friendPlane.global_position):
			friendPlane.selected = true
		elif !additive:
			friendPlane.selected = false


# --- Right Click / Path Drag / Context Menu ---

func _begin_right_action(world_pos: Vector2) -> void:
	_close_context_menu()

	if selectedShips.is_empty():
		return

	# Priority 1: Friendly ship -> open screen-space Follow/Escort menu
	var friendly_hit := _pick_ship_at(world_pos, friendlyShips)
	if friendly_hit != null:
		_open_context_menu(friendly_hit)
		return

	# Priority 2: Enemy ship or detected contact -> attack target
	var enemy_hit := _pick_ship_at(world_pos, enemyShips)
	if enemy_hit != null:
		for s in selectedShips:
			s.attackTarget = enemy_hit
		return

	# Priority 3: Open water -> start path drag
	_start_right_drag(world_pos)


func _finish_right_action(world_pos: Vector2) -> void:
	if input_state == InputState.RADIAL_MENU:
		_close_context_menu()
		input_state = InputState.IDLE
		return

	if input_state == InputState.PATH_DRAG:
		_end_right_drag(world_pos)


func _start_right_drag(pos: Vector2) -> void:
	input_state = InputState.PATH_DRAG
	rc_drag_start = pos
	rc_path.clear()
	rc_path.append(pos)
	preview_line.visible = true
	preview_line.clear_points()
	preview_line.add_point(pos)


func _update_right_drag(pos: Vector2) -> void:
	var last: Vector2 = rc_path[rc_path.size() - 1]
	if pos.distance_to(last) >= sample_spacing:
		rc_path.append(pos)
		_update_preview()


func _end_right_drag(pos: Vector2) -> void:
	input_state = InputState.IDLE
	preview_line.visible = false

	if pos.distance_to(rc_drag_start) < min_drag_distance:
		assign_move_point(selectedShips, pos)
		_spawn_command_ping(pos, Color(0.2, 0.9, 1.0), "", 90.0)
		rc_path.clear()
		preview_line.clear_points()
		return

	if rc_path.is_empty() or rc_path[rc_path.size() - 1] != pos:
		rc_path.append(pos)

	var resampled := _build_smoothed_path(rc_path,_get_selection_turn_radius(selectedShips))
	if resampled.size() <= 1:
		assign_move_point(selectedShips, pos)
	else:
		assign_move_path(selectedShips, resampled)

	rc_path.clear()
	preview_line.clear_points()


func _update_preview() -> void:
	var turn_radius := _get_selection_turn_radius(selectedShips)
	var resampled := _build_smoothed_path(rc_path, turn_radius)
	preview_line.clear_points()
	for p in resampled:
		preview_line.add_point(p)


func _build_smoothed_path(raw_path: Array, turn_radius: float) -> Array[Vector2]:
	var cleaned := _remove_collinear(raw_path, 1.0)
	var constrained := _apply_turn_radius(cleaned, turn_radius)
	var smoothed := _chaikin_subdivide(constrained, clampi(chaikin_iters, 0, 4))
	return _resample_polyline(smoothed, path_spacing)


# --- Context Menu (Screen-Space) ---

func _open_context_menu(ship: Ship) -> void:
	if followEscortButton == null:
		return
	menu_target_ship = ship
	active_menu = followEscortButton.instantiate()
	ui_layer.add_child(active_menu)
	active_menu.position = get_viewport().get_canvas_transform() * ship.global_position
	input_state = InputState.RADIAL_MENU


func _close_context_menu() -> void:
	if is_instance_valid(active_menu):
		active_menu.queue_free()
	active_menu = null
	menu_target_ship = null


# --- Helpers ---

func _pick_ship_at(world_pos: Vector2, pool: Array) -> Ship:
	var closest: Ship = null
	var closest_dist := pick_radius
	for s in pool:
		if !is_instance_valid(s):
			continue
		if s.has_mouse:
			return s
		var d = s.global_position.distance_to(world_pos)
		if d < closest_dist:
			closest_dist = d
			closest = s
	return closest


func _cancel_active_action() -> void:
	_close_context_menu()
	if input_state == InputState.PATH_DRAG:
		rc_path.clear()
		preview_line.visible = false
		preview_line.clear_points()
	input_state = InputState.IDLE
	queue_redraw()


func _stop_selected_ships() -> void:
	for s in selectedShips:
		s.clear_orders()
		s.targetSpeed = 0.0
		s.mode = s.Mode.IDLE


func _clear_selected_ships() -> void:
	var copy := selectedShips.duplicate()
	selectedShips.clear()
	for s in copy:
		if is_instance_valid(s):
			s.selected = false
	New_Ship_Selected.emit(selectedShips)


func _clear_selected_planes() -> void:
	var copy := selectedPlanes.duplicate()
	selectedPlanes.clear()
	for p in copy:
		if is_instance_valid(p):
			p.selected = false


# --- Selection Signals ---

func _on_new_selection(ship: RigidBody2D, selected: bool) -> void:
	if selected:
		if !selectedShips.has(ship):
			selectedShips.append(ship)
	else:
		selectedShips.erase(ship)
	New_Ship_Selected.emit(selectedShips)


func on_plane_selected(plane_node, selected: bool) -> void:
	if selected:
		if !selectedPlanes.has(plane_node):
			selectedPlanes.append(plane_node)
	else:
		selectedPlanes.erase(plane_node)


func _on_planes_toggled(toggled_on: bool) -> void:
	selectingPlanes = toggled_on


func _on_ships_toggled(toggled_on: bool) -> void:
	selectingShips = toggled_on	
	
func _commit_direction_order() -> void:
	var delta_vec := dir_drag_current - dir_drag_origin
	if delta_vec.length() < min_drag_distance:
		dir_drag_ships.clear()
		return

	var dir := delta_vec.normalized()
	var desired_speed := delta_vec.length()

	for s in dir_drag_ships:
		if !is_instance_valid(s):
			continue
		s.clear_orders()
		s.targetDirection = dir
		s.targetSpeed = minf(desired_speed, float(s.maxSpeed))
		s.speedSettingMethod = s.speedMode
		s.mode = s.Mode.MOVE_DIRECTION

	_spawn_command_ping(dir_drag_current, Color(0.2, 0.9, 1.0), "COURSE", 90.0)
	dir_drag_ships.clear()
	
func _spawn_command_ping(pos: Vector2, color: Color, label: String = "", max_radius: float = 70.0) -> void:
	command_pings.append({
		"pos": pos,
		"color": color,
		"max_radius": max_radius,
		"age": 0.0,
		"duration": 0.65,
		"label": label,
	})
	queue_redraw()


func _update_command_pings(delta: float) -> void:
	if command_pings.is_empty():
		return
	var any_alive := false
	for i in range(command_pings.size() - 1, -1, -1):
		command_pings[i]["age"] += delta
		if command_pings[i]["age"] >= command_pings[i]["duration"]:
			command_pings.remove_at(i)
		else:
			any_alive = true
	if any_alive:
		queue_redraw()
