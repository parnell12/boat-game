extends Control

# -------------------------------------------------------------------
# ENUMS & CONSTANTS
# -------------------------------------------------------------------

enum HardpointType { TURRET, AA, TORPEDO, PLANE }

const JSON_PATH := "res://tables/ships/"   # Folder where JSON files are saved
var updating_panel = false
var is_box_selecting := false
var box_start := Vector2.ZERO
var box_end := Vector2.ZERO
var multi_selected := []   # array of HardpointMarkers
# -------------------------------------------------------------------
# NODE REFERENCES (drag these in the inspector)
# -------------------------------------------------------------------

@export var ship_viewport_container: SubViewportContainer
@export var ship_viewport: SubViewport
@export var ship_root: Node2D
@export var ship_sprite: Sprite2D
@export var hardpoint_container: Node2D
@export var selection_overlay: Node2D

@export var property_panel: VBoxContainer
@export var field_pos_x: SpinBox
@export var field_pos_y: SpinBox
@export var field_min_rot: SpinBox
@export var field_max_rot: SpinBox
@export var field_extra: LineEdit

@export var status_label: Label

# Toolbar buttons
@export var btn_add_turret: Button
@export var btn_add_aa: Button
@export var btn_add_torpedo: Button
@export var btn_add_plane: Button
@export var btn_select: Button
@export var btn_delete: Button
@export var btn_save: Button
@export var btn_load_ship: Button

# -------------------------------------------------------------------
# INTERNAL STATE
# -------------------------------------------------------------------

var current_mode := "select"   # "select", "add_turret", etc.
var selected_marker: Node2D = null
var ship_name := ""
var zoom := 1.0
var min_zoom := 0.25
var max_zoom := 4.0

var pan := Vector2.ZERO
var is_panning := false
var pan_start_mouse := Vector2.ZERO
var pan_start_offset := Vector2.ZERO


# -------------------------------------------------------------------
# READY
# -------------------------------------------------------------------

func _ready():
	_connect_signals()
	_update_status("Ready")
	print("Marker viewport:", get_viewport())	

# -------------------------------------------------------------------
# SIGNAL CONNECTIONS
# -------------------------------------------------------------------

func _connect_signals():
	btn_add_turret.pressed.connect(_on_add_turret)
	btn_add_aa.pressed.connect(_on_add_aa)
	btn_add_torpedo.pressed.connect(_on_add_torpedo)
	btn_add_plane.pressed.connect(_on_add_plane)
	btn_select.pressed.connect(_on_select_mode)
	btn_delete.pressed.connect(_on_delete_marker)
	btn_save.pressed.connect(_on_save)
	btn_load_ship.pressed.connect(_on_load_ship)

	field_pos_x.value_changed.connect(_on_property_changed)
	field_pos_y.value_changed.connect(_on_property_changed)
	field_min_rot.value_changed.connect(_on_property_changed)
	field_max_rot.value_changed.connect(_on_property_changed)
	field_extra.text_changed.connect(_on_property_changed)

# -------------------------------------------------------------------
# MODE HANDLERS
# -------------------------------------------------------------------

func _on_add_turret():
	current_mode = "add_turret"
	_update_status("Click on the ship to place a turret")

func _on_add_aa():
	current_mode = "add_aa"
	_update_status("Click on the ship to place an AA gun")

func _on_add_torpedo():
	current_mode = "add_torpedo"
	_update_status("Click on the ship to place a torpedo tube")

func _on_add_plane():
	current_mode = "add_plane"
	_update_status("Click on the ship to place a plane spawn")

func _on_select_mode():
	current_mode = "select"
	_update_status("Select or move hardpoints")

# -------------------------------------------------------------------
# LOADING A SHIP
# -------------------------------------------------------------------

func _on_load_ship():
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_RESOURCES
	fd.filters = ["*.png"]
	fd.current_path = "res://premade scenes/Ship bodies/BodyAssets/"
	add_child(fd)
	fd.popup_centered()
	fd.file_selected.connect(func(path):
		_load_ship_body(path)
	)

func _load_ship_body(path: String):
	ship_sprite.texture = load(path)
	ship_name = path.get_file().get_basename()
	_update_status("Loaded ship: %s" % ship_name)

	# Try loading existing JSON
	var json_path = JSON_PATH + ship_name + ".json"
	if FileAccess.file_exists(json_path):
		_load_hardpoints(json_path)

func _apply_zoom(factor: float, mouse_pos: Vector2):
	var old_zoom = zoom
	zoom = clamp(zoom * factor, min_zoom, max_zoom)

	# Adjust pan so zoom happens around the cursor
	var before = (mouse_pos - pan) / old_zoom
	var after = (mouse_pos - pan) / zoom
	pan += (after - before) * zoom
	_update_transform()

func _update_transform():
	ship_root.scale = Vector2(zoom, zoom)
	ship_root.position = pan

func _gui_input(event):
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var local_pos = ship_root.to_local(event.position)

		# Check if clicking a marker FIRST
		for marker in hardpoint_container.get_children():
			if marker.position.distance_to(local_pos) < 12:
				# Let the marker handle selection/drag/arc editing
				return
			
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_apply_zoom(1.1, event.position)
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_apply_zoom(0.9, event.position)
			return
	# START PANNING (middle mouse)
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		if event.pressed:
			is_panning = true
			pan_start_mouse = event.position
			pan_start_offset = pan
		else:
			is_panning = false
		return
	# CONTINUE PANNING
	if event is InputEventMouseMotion and is_panning:
		var delta = event.position - pan_start_mouse
		pan = pan_start_offset + delta
		_update_transform()
		return

	# Start box select (left mouse + drag)
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and current_mode == "select":

			is_box_selecting = true
			box_start = ship_root.to_local(event.position)
			box_end = ship_root.to_local(event.position)


			selection_overlay.active = true
			selection_overlay.start = box_start
			selection_overlay.end = box_end
			selection_overlay.queue_redraw()
			return

		if not event.pressed and is_box_selecting:
			is_box_selecting = false
			selection_overlay.active = false
			selection_overlay.queue_redraw()
			_finalize_box_select()
			return

	if event is InputEventMouseMotion and is_box_selecting:
		box_end = ship_root.to_local(event.position)
		selection_overlay.end = box_end
		selection_overlay.queue_redraw()
		return

		
	if event is InputEventMouseButton and event.pressed:
		var pos = ship_root.to_local(event.position)

		match current_mode:
			"add_turret": _create_marker(pos, HardpointType.TURRET)
			"add_aa": _create_marker(pos, HardpointType.AA)
			"add_torpedo": _create_marker(pos, HardpointType.TORPEDO)
			"add_plane": _create_marker(pos, HardpointType.PLANE)
			"select": _try_select_marker(pos)

func _create_marker(pos: Vector2, type: int):
	var marker_scene = preload("res://tools/hardpoint_marker.tscn")
	var marker := marker_scene.instantiate()
	marker.position = pos
	marker.type = type
	marker.selected.connect(_on_marker_selected)
	hardpoint_container.add_child(marker)
	_update_status("Placed %s" % str(type))

# -------------------------------------------------------------------
# SELECTION & PROPERTY PANEL
# -------------------------------------------------------------------

func _draw():
	if is_box_selecting:
		var rect = Rect2(box_start, box_end - box_start)
		draw_rect(rect, Color(0.2, 0.6, 1.0, 0.2), true)
		draw_rect(rect, Color(0.2, 0.6, 1.0, 0.8), false)

func _finalize_box_select():
	var rect = Rect2(box_start, box_end - box_start).abs()
#	 Ignore tiny drags (e.g., clicking)
	if rect.size.length() < 4:
		return
	multi_selected.clear()

	for marker in hardpoint_container.get_children():
		if rect.has_point(marker.position):
			marker.set_selected(true)
			multi_selected.append(marker)
		else:
			marker.set_selected(false)

	selected_marker = null
	_update_property_panel()
	
func _try_select_marker(pos: Vector2):
	for marker in hardpoint_container.get_children():
		if marker.position.distance_to(pos) < 12:
			_select_marker(marker)
			return

	_select_marker(null)

func _select_marker(marker):
	selected_marker = marker
	_update_property_panel()

func _update_property_panel():
	if selected_marker == null:
		property_panel.visible = false
		return
	
	updating_panel = true
	property_panel.visible = true
	field_pos_x.value = selected_marker.position.x
	field_pos_y.value = selected_marker.position.y
	field_min_rot.value = selected_marker.min_rot
	field_max_rot.value = selected_marker.max_rot
	field_extra.text = JSON.stringify(selected_marker.extra_data)
	updating_panel = false
	
func _on_property_changed(_value = null):
	if updating_panel:
		return 
	if selected_marker == null:
		return

	selected_marker.position.x = field_pos_x.value
	selected_marker.position.y = field_pos_y.value
	selected_marker.min_rot = field_min_rot.value
	selected_marker.max_rot = field_max_rot.value

	var parsed = JSON.parse_string(field_extra.text)
	if parsed and parsed.error == OK:
		selected_marker.extra_data = parsed.result

	selected_marker.queue_redraw()

# -------------------------------------------------------------------
# DELETE
# -------------------------------------------------------------------

func _on_delete_marker():
	if multi_selected.size()>0:
		for selected_marker in multi_selected:
			selected_marker.queue_free()
			selected_marker = null
		multi_selected = []
		return
	if selected_marker:
		selected_marker.queue_free()
		selected_marker = null
		_update_property_panel()
		_update_status("Deleted marker")
	

# -------------------------------------------------------------------
# SAVE / LOAD JSON
# -------------------------------------------------------------------

func _on_save():
	if ship_name == "":
		_update_status("No ship loaded")
		return

	var data = {
		"turrets": [],
		"aaguns": [],
		"torpedoes": [],
		"planes": []
	}

	for marker in hardpoint_container.get_children():
		var entry = {
			"pos": [marker.position.x, marker.position.y],
			"min_rot": marker.min_rot,
			"max_rot": marker.max_rot,
			"extra": marker.extra_data
		}

		match marker.type:
			HardpointType.TURRET: data["turrets"].append(entry)
			HardpointType.AA: data["aaguns"].append(entry)
			HardpointType.TORPEDO: data["torpedoes"].append(entry)
			HardpointType.PLANE: data["planes"].append(entry)
	var path = JSON_PATH + ship_name + ".json"
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data, "    "))

	_update_status("Saved hardpoints → %s" % path)

func _load_hardpoints(path: String):
	for c in hardpoint_container.get_children():
		c.queue_free()

	var text = FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if parsed.error != OK:
		_update_status("JSON load error")
		return

	var data = parsed.result

	for t in data["turrets"]:
		_create_loaded_marker(t, HardpointType.TURRET)
	for a in data["aaguns"]:
		_create_loaded_marker(a, HardpointType.AA)
	for tor in data["torpedoes"]:
		_create_loaded_marker(tor, HardpointType.TORPEDO)
	for p in data["planes"]:
		_create_loaded_marker(p, HardpointType.PLANE)

	_update_status("Loaded hardpoints")

func _create_loaded_marker(entry: Dictionary, type: int):
	var marker_scene = preload("res://tools/hardpoint_marker.tscn")
	var marker = marker_scene.instantiate()

	marker.position = Vector2(entry["pos"][0], entry["pos"][1])
	marker.min_rot = entry["min_rot"]
	marker.max_rot = entry["max_rot"]
	marker.extra_data = entry.get("extra", {})
	marker.type = type

	marker.selected.connect(_on_marker_selected)
	hardpoint_container.add_child(marker)

# -------------------------------------------------------------------
# UTIL
# -------------------------------------------------------------------

func _on_marker_selected(marker):
	_select_marker(marker)

func _update_status(text: String):
	status_label.text = text
