extends Control

#allfleetsroster
@export var fleet_roster_line_scene: PackedScene
@export var subfleet_roster_line_scene: PackedScene
@export var fleet_roster_list: Control
@onready var merge_fleets_button: Button = $VBoxContainer/Workspace/LeftSlot/AllFleets/MergeFleets

#alldetectionsroster
@export var detection_line_scene: PackedScene
@export var detection_roster_list: Control

#supplyinfopanel
@export var supply_fleet_roster_line_scene: PackedScene
@onready var supply_fleet_roster_list = $VBoxContainer/Workspace/LeftSlot/AllSupply/ScrollContainer/MarginContainer/VBoxContainer/fleetlinescontainer
@export var supply_port_roster_line_scene: PackedScene
@onready var supply_port_roster_list = $VBoxContainer/Workspace/LeftSlot/AllSupply/ScrollContainer/MarginContainer/VBoxContainer/portlinescontainer
@export var portsParent: Node
var supply_fleet_lines = []

#selectedfleetUI
@onready var selected_fleet_UI = $VBoxContainer/Workspace/RightSlot/SelectedFleet
@onready var selected_fleet_name = $VBoxContainer/Workspace/RightSlot/SelectedFleet/ScrollContainer/MarginContainer/VBoxContainer/Basic_Info_Panel/VBoxContainer/HBoxContainer/FleetName
@onready var type_roster = $VBoxContainer/Workspace/RightSlot/SelectedFleet/ScrollContainer/MarginContainer/VBoxContainer/Basic_Info_Panel/VBoxContainer/MarginContainer/ScrollContainer/Roster
@onready var ships_container = $VBoxContainer/Workspace/RightSlot/SelectedFleet/ScrollContainer/MarginContainer/VBoxContainer/Ships/ShipsContainer
@onready var order_picker = $VBoxContainer/Workspace/RightSlot/SelectedFleet/ScrollContainer/MarginContainer/VBoxContainer/Current_Order_Panel/VBoxContainer/HBoxContainer2/Order
@onready var split_off_fleet_button: Button = $VBoxContainer/Workspace/RightSlot/SelectedFleet/SplitOff
@export var selected_fleet_ship_line_scene: PackedScene
var class_selection := {}   # e.g. {"BB": 1, "CA": 2}
var prev_order
var prev_fleets = []

#selectedportUI
@onready var selected_port_UI = $VBoxContainer/Workspace/RightSlot/SelectedPort
@onready var selected_port_name = $VBoxContainer/Workspace/RightSlot/SelectedPort/MarginContainer/VBoxContainer/Panel/VBoxContainer/HBoxContainer/RichTextLabel
@onready var port_fleets_container = $VBoxContainer/Workspace/RightSlot/SelectedPort/MarginContainer/VBoxContainer/fleetsScroller/fleetsContainer

#connections
@export var player: Node
@export var fleetManager: Node
@export var highCommand: Node
@export var technology: military_industrial_complex
@export var detectionManager: Node

#intel/recon
@export var air_recon_parent: Node2D
@onready var intel_panel = $VBoxContainer/Workspace/RightSlot/Intel_Recon
@onready var recon_flight_list = $VBoxContainer/Workspace/RightSlot/Intel_Recon/ScrollContainer/MarginContainer/VBoxContainer/Aerial_recon_panel/VBoxContainer
@export var air_recon_line_template: PackedScene

#selected detection
@onready var selected_detection_UI = $VBoxContainer/Workspace/RightSlot/SelectedDetection
@onready var detection_name = $VBoxContainer/Workspace/RightSlot/SelectedDetection/ScrollContainer/MarginContainer/VBoxContainer/Basic_Info_Panel/VBoxContainer/HBoxContainer/FleetName
@onready var detected_type_roster = $VBoxContainer/Workspace/RightSlot/SelectedDetection/ScrollContainer/MarginContainer/VBoxContainer/Basic_Info_Panel/VBoxContainer/MarginContainer/ScrollContainer/Roster
@onready var detected_ships_container = $VBoxContainer/Workspace/RightSlot/SelectedDetection/ScrollContainer/MarginContainer/VBoxContainer/Ships/ShipsContainer
@onready var split_off_detection_button: Button = $VBoxContainer/Workspace/RightSlot/SelectedDetection/SplitOff
#@export var detected_fleet_ship_line_scene: PackedScene

#High Command & Tech Tree
@onready var navy_command_ui = $VBoxContainer/NavyCommand
@onready var tech_tree_ui = $VBoxContainer/TechTree

#Workspace & side panels
@onready var workspace: HBoxContainer = $VBoxContainer/Workspace
@onready var left_slot: Control = $VBoxContainer/Workspace/LeftSlot
@onready var right_slot: Control = $VBoxContainer/Workspace/RightSlot
@onready var all_fleets_panel: Control = $VBoxContainer/Workspace/LeftSlot/AllFleets
@onready var all_detection_panel: Control = $VBoxContainer/Workspace/LeftSlot/AllDetection
@onready var all_supply_panel: Control = $VBoxContainer/Workspace/LeftSlot/AllSupply

@onready var left_panels: Array[Control] = []
@onready var right_panels: Array[Control] = []

#topbar
@onready var timeText = $VBoxContainer/TopBar/VBoxContainer/MarginContainer/HBoxContainer/Time
@onready var dateText = $VBoxContainer/TopBar/VBoxContainer/MarginContainer/HBoxContainer/Date
@onready var speedButton = $VBoxContainer/TopBar/VBoxContainer/MarginContainer/HBoxContainer/SpeedButton

var speed_modes := [
	{"scale": 1.0, "label": "▶▶"},
	{"scale": 0.5, "label": "▶"},
	{"scale": 0.0, "label": "II"}
]

var current_speed := 0

@onready var tech_button: Button = $VBoxContainer/TopBar/VBoxContainer/MarginContainer/HBoxContainer/PanelContainer/HBoxContainer/Button6
@onready var fleets_button: Button = $VBoxContainer/TopBar/VBoxContainer/MarginContainer/HBoxContainer/PanelContainer/HBoxContainer/Button

func _ready() -> void:
	left_panels = [all_fleets_panel, all_detection_panel, all_supply_panel]
	right_panels = [selected_fleet_UI, selected_port_UI, selected_detection_UI, intel_panel]

	for child in portsParent.get_children():
		if child.team != player.team:
			var line = supply_port_roster_line_scene.instantiate()
			supply_port_roster_list.add_child(line)
			line.Setup(child)
	air_recon_parent.air_recon_order_created.connect(add_recon_flight_line)
	detectionManager.new_detection.connect(add_detection_roster_line)
	detectionManager.detection_expired.connect(remove_detection_roster_line)

	_sync_workspace_visibility()

func _clear_selected_fleet_bindings() -> void:
	for fleet in prev_fleets:
		if is_instance_valid(fleet) and fleet.orderRecieved.is_connected(_on_new_order):
			fleet.orderRecieved.disconnect(_on_new_order)
	prev_fleets.clear()
	class_selection.clear()
	split_off_fleet_button.visible = false

func _close_all_side_panels() -> void:
	for panel in left_panels:
		panel.visible = false
	for panel in right_panels:
		panel.visible = false
	_clear_selected_fleet_bindings()
	fleets_button.set_pressed_no_signal(false)
	_sync_workspace_visibility()

func set_tech_ui_visible(is_visible: bool) -> void:
	if is_visible:
		navy_command_ui.visible = false
		_close_all_side_panels()
	tech_tree_ui.visible = is_visible
	tech_button.set_pressed_no_signal(is_visible)

func set_high_command_ui_visible(is_visible: bool) -> void:
	if is_visible:
		set_tech_ui_visible(false)
		_close_all_side_panels()
	navy_command_ui.visible = is_visible

func toggle_high_command_ui() -> void:
	set_high_command_ui_visible(!navy_command_ui.visible)

func _close_fullscreen_panels() -> void:
	if tech_tree_ui.visible:
		tech_tree_ui.visible = false
		tech_button.set_pressed_no_signal(false)
	if navy_command_ui.visible:
		navy_command_ui.visible = false

func _set_side_panel(panel: Control, is_visible: bool, side_panels: Array[Control]) -> void:
	if is_visible:
		_close_fullscreen_panels()
		for other in side_panels:
			other.visible = (other == panel)
		panel.visible = true
	else:
		panel.visible = false
	_sync_workspace_visibility()

func _sync_workspace_visibility() -> void:
	var any_left := false
	for panel in left_panels:
		if panel.visible:
			any_left = true
			break

	var any_right := false
	for panel in right_panels:
		if panel.visible:
			any_right = true
			break

	left_slot.visible = any_left
	right_slot.visible = any_right
	workspace.visible = any_left or any_right

func _on_SpeedButton_pressed() -> void:
	current_speed = (current_speed + 1) % speed_modes.size()

	var mode = speed_modes[current_speed]

	Engine.time_scale = mode.scale
	speedButton.text = mode.label

#supply panel
func add_supply_fleet_roster_line(fleet):
	if fleet is supplyFleet and fleet.team != player.team:
		var line = supply_fleet_roster_line_scene.instantiate()
		supply_fleet_roster_list.add_child(line)
		line.Setup(fleet)
		supply_fleet_lines.append(line)

func remove_supply_fleet_roster_line(fleet):
	for line in supply_fleet_lines:
		if line.my_fleet == fleet:
			supply_fleet_lines.erase(line)
			line.queue_free()

func open_close_supply_panel():
	for line in supply_fleet_lines:
		line.Setup(line.my_fleet)
	_set_side_panel(all_supply_panel, !all_supply_panel.visible, left_panels)

#all detections panel
func add_detection_roster_line(detection, team):
	if team != player.team:
		return
	var line = detection_line_scene.instantiate()
	detection_roster_list.add_child(line)
	line.Setup(detection, detection.fleet_id)

func remove_detection_roster_line(detection):
	for child in detection_roster_list.get_children():
		if child is HBoxContainer:
			continue
		if child.detection.fleet_id == detection.fleet_id:
			child.queue_free()
			return

func toggleDetectionPanel():
	_set_side_panel(all_detection_panel, !all_detection_panel.visible, left_panels)

#all fleets panel
func add_fleet_roster_line(fleet):
	if fleet is not aiFleet and fleet is not supplyFleet:
		var line = fleet_roster_line_scene.instantiate()
		fleet_roster_list.add_child(line)
		line.Setup(fleet, fleet.name, fleet.admiral, "")

func set_all_fleets_visible(is_visible: bool) -> void:
	_set_side_panel(all_fleets_panel, is_visible, left_panels)

#selected fleet
func on_selected_fleet_change(newSelectedFleets):
	for fleet in prev_fleets:
		fleet.orderRecieved.disconnect(_on_new_order)
	prev_fleets = []
	if newSelectedFleets.size() >1:
		merge_fleets_button.show()
	else:
		merge_fleets_button.hide()
	if newSelectedFleets.size() == 0:
		_set_side_panel(selected_fleet_UI, false, right_panels)
		print("no fleets selected")
	else:
		setup_selected_fleet_UI(newSelectedFleets)
		_set_side_panel(selected_fleet_UI, true, right_panels)

func setup_selected_fleet_UI(fleets):
	if fleets.size() == 1:
		var fleet = fleets[0]
		selected_fleet_name.text = fleet.name
		update_ship_counts(type_roster, fleet.shipsIncluded)
		if fleet.current_order != null:
			order_picker.selected = fleet.current_order.type # uses the ints from the enum incase you're confused
			prev_order = fleet.current_order.type
		for i in ships_container.get_children():
			if i is Button:
				i.gui_input.disconnect(on_ship_line_gui_input)
				i.queue_free()
		for ship in fleet.shipsIncluded:
			var line = selected_fleet_ship_line_scene.instantiate()
			ships_container.add_child(line)
			line.setup(ship)
			line.connect("gui_input", Callable(self, "on_ship_line_gui_input").bind(line))

		fleet.orderRecieved.connect(_on_new_order)
		prev_fleets = [fleet]
	else:
		selected_fleet_name.text = str(fleets.size()) + " Fleets"
		var allShips = []
		prev_fleets = []
		var shared_order_type = fleets[0].current_order.type
		for i in ships_container.get_children():
			if i is Button:
				i.gui_input.disconnect(on_ship_line_gui_input)
				i.queue_free()
		for fleet in fleets:
			for ship in fleet.shipsIncluded:
				allShips.append(ship)
			if fleet.current_order.type != shared_order_type:
				shared_order_type = -1
			fleet.orderRecieved.connect(_on_new_order)
			prev_fleets.append(fleet)
		for ship in allShips:
			var line = selected_fleet_ship_line_scene.instantiate()
			ships_container.add_child(line)
			line.setup(ship)
			line.connect("gui_input", Callable(self, "on_ship_line_gui_input").bind(line))
		order_picker.selected = shared_order_type
		update_ship_counts(type_roster, allShips)

func update_ship_counts(grid: Node, ship_list: Array) -> void:
	if ship_list.is_empty():
		for child in grid.get_children():
			child.visible = false
		return

	var counts := {}
	for ship in ship_list:
		var cls := str(ship.shipClass)
		counts[cls] = counts.get(cls, 0) + 1

	# Collect line containers (HBoxContainer)
	var lines := []
	for child in grid.get_children():
		if child is HBoxContainer:
			lines.append(child)

	var class_keys := counts.keys()
	class_keys.sort()

	var i := 0
	for cls in class_keys:
		if i >= lines.size():
			break

		var line = lines[i]
		line.visible = true

		var label: RichTextLabel = line.get_node("ClassLabel")
		label.bbcode_text = "%s: %d" % [cls, counts[cls]]
		label.set_meta("shipClass", cls)
		label.set_meta("count", counts[cls])

		if not label.gui_input.is_connected(_on_class_line_input):
			label.gui_input.connect(_on_class_line_input.bind(label, line))

		_update_class_line_ui(line)

		i += 1

	for j in range(i, lines.size()):
		lines[j].visible = false

func try_order_change(order: int):
	#if control is not held do the default behaviour.
	#For repair or escort this means issue an auto order
	if !Input.is_key_pressed(KEY_CTRL):
		match order:
			2:
				for fleet in player.selectedFleets:
					player.issue_escort_order(fleet)
				return
			5:
				for fleet in player.selectedFleets:
					player.issue_repair_order(fleet)
				return
	#if either control is held or there is no option for the order
	#propose the order, then wait for an input
	var order_input_dict = {1:6, 2:5, 3:1, 4:2, 5:4, 6:3, 9:5}
	var inputType = 0
	if order_input_dict.has(order):
		inputType = order_input_dict[order]
	player.change_next_input(inputType)
	player.pendingInput = order
	player.order_cancelled.connect(on_order_cancelled)
	order_picker.get_node("PendingIndicator").visible = true

func merge_all_selected():
	player.merge_all_selected()

func on_order_cancelled():
	order_picker.selected = prev_order
	player.order_cancelled.disconnect(on_order_cancelled)
	order_picker.get_node("PendingIndicator").visible = false

func _on_new_order(order):
	order_picker.selected = order # uses the ints from the enum incase you're confused
	prev_order = order
	if player.order_cancelled.is_connected(on_order_cancelled):
		player.order_cancelled.disconnect(on_order_cancelled)
	order_picker.get_node("PendingIndicator").visible = false

func on_ship_line_gui_input(event: InputEvent, ship_line: Control):
	# --- DOUBLE CLICK: select/deselect all ships of same class ---
	if event is InputEventMouseButton and event.double_click:
		_handle_double_click(ship_line)
		_update_selected_fleet_ui()
		return

	# --- SINGLE CLICK (pressed) ---
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var shift_held := Input.is_key_pressed(KEY_SHIFT)

		if shift_held:
			_handle_shift_range_select(ship_line)
		else:
			ship_line.selected = !ship_line.selected
			print(ship_line, " selected changed to ", ship_line.selected)

		_update_selected_fleet_ui()

func _handle_shift_range_select(ship_line: Control):
	var children := ships_container.get_children()
	var clicked_index := children.find(ship_line)

	# Find nearest selected neighbour
	var nearest := -1

	# Search upward
	for i in range(clicked_index - 1, -1, -1):
		if children[i] is Button and children[i].selected:
			nearest = i
			break

	# Search downward
	if nearest == -1:
		for i in range(clicked_index + 1, children.size()):
			if children[i] is Button and children[i].selected:
				nearest = i
				break

	# If nothing selected yet → just select clicked
	if nearest == -1:
		ship_line.selected = true
		return

	# Select the whole range
	var start = min(clicked_index, nearest)
	var end = max(clicked_index, nearest)

	for i in range(start, end + 1):
		if children[i] is Button:
			children[i].selected = true

func _update_selected_fleet_ui():
	var temp_selected := []
	for i in ships_container.get_children():
		if i is Button and i.selected:
			temp_selected.append(i.ship)
	print(temp_selected)
	split_off_fleet_button.visible = temp_selected.size() > 0

func _handle_double_click(ship_line: Control):
	var shipclass = ship_line.ship.shipClass
	var children := ships_container.get_children()

	var class_buttons := []
	for c in children:
		if c is Button and c.ship.shipClass == shipclass:
			class_buttons.append(c)

	# Check if all are selected
	var all_selected := true
	for b in class_buttons:
		if b == ship_line:
			continue
		if not b.selected:
			all_selected = false
			break

	# Toggle whole class
	for b in class_buttons:
		b.selected = not all_selected

func _on_class_line_input(event: InputEvent, label: RichTextLabel, line: HBoxContainer):
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var cls = label.get_meta("shipClass")
		var total = label.get_meta("count")
		if (!class_selection.has(cls) or class_selection[cls] == 0):
			class_selection[cls] = total
		else:
			class_selection[cls] = 0
		_apply_class_selection()
		_update_class_line_ui(line)
		print("updated class line ", label, line)

func _update_class_line_ui(line: HBoxContainer):
	var label: RichTextLabel = line.get_node("ClassLabel")
	var cls = label.get_meta("shipClass")
	var total = label.get_meta("count")
	var selected = class_selection.get(cls, 0)

	var count_label: Label = line.get_node("SelectedCount")
	var up_btn: Button = line.get_node("VBoxContainer").get_node("UpButton")
	var down_btn: Button = line.get_node("VBoxContainer").get_node("DownButton")

	if selected > 0:
		count_label.visible = true
		up_btn.visible = true
		down_btn.visible = true
		count_label.text = "%d / %d" % [selected, total]

		for c in up_btn.pressed.get_connections():
			up_btn.pressed.disconnect(c.callable)
		for c in down_btn.pressed.get_connections():
			down_btn.pressed.disconnect(c.callable)

		up_btn.pressed.connect(func():
			class_selection[cls] = clamp(class_selection[cls] + 1, 0, total)
			_apply_class_selection()
			_update_class_line_ui(line)
		)

		down_btn.pressed.connect(func():
			class_selection[cls] = clamp(class_selection[cls] - 1, 0, total)
			_apply_class_selection()
			_update_class_line_ui(line)
		)
	else:
		count_label.visible = false
		up_btn.visible = false
		down_btn.visible = false

func _apply_class_selection():
	# First clear all ship selections
	for child in ships_container.get_children():
		if child is Button:
			child.selected = false

	# Apply class-based selection
	for cls in class_selection.keys():
		var needed = class_selection[cls]
		if needed <= 0:
			continue

		# Collect ships of this class
		var ships_of_class := []
		for child in ships_container.get_children():
			if child is Button and str(child.ship.shipClass) == cls:
				ships_of_class.append(child)

		# Select first N
		for i in range(min(needed, ships_of_class.size())):
			ships_of_class[i].selected = true

	# Update split-off visibility
	var any_selected := false
	for child in ships_container.get_children():
		if child is Button and child.selected:
			any_selected = true
			break
	print("applied class selection")
	split_off_fleet_button.visible = any_selected

func _on_split_off():
	var temp_selected := []
	for i in ships_container.get_children():
		if i is Button and i.selected:
			temp_selected.append(i.ship)

	if temp_selected.is_empty():
		return

	# Create the new fleet
	var new_fleet = fleetManager.createMilFleet(
		temp_selected,
		temp_selected[0].fleet.global_position
	)

	# Clear class-based selection
	class_selection.clear()

	# Deselect everything before switching selection
	player.deselect_all()

	# Select the new fleet
	new_fleet.set_selected(true)

	# Rebuild the UI for the original fleet (if still selected)
	if prev_fleets.size() == 1:
		var remaining_fleet = prev_fleets[0]
		setup_selected_fleet_UI([remaining_fleet])

	# Ensure split-off button hides
	split_off_fleet_button.visible = false

#selected port
func on_port_selected_change(newSelectedPorts):
	if newSelectedPorts.size() == 0:
		_set_side_panel(selected_port_UI, false, right_panels)
	else:
		setup_selected_port_UI(newSelectedPorts)
		_set_side_panel(selected_port_UI, true, right_panels)

func setup_selected_port_UI(ports):
	if ports.size() == 1:
		var port = ports[0]
		selected_port_name.text = port.name
		for i in port_fleets_container.get_children():
			i.queue_free()
		if port.get_node_or_null("Military Dockyard") != null:
			var mil_port = port.get_node_or_null("Military Dockyard")
			for fleet in mil_port.fleets_in_port:
				add_fleet_line_to_port(fleet)

func add_fleet_line_to_port(fleet):
	if fleet is not aiFleet and fleet is not supplyFleet:
		var line = fleet_roster_line_scene.instantiate()
		port_fleets_container.add_child(line)
		line.Setup(fleet, fleet.name, fleet.admiral, "")

#selected detected fleet
func on_selected_detection_change(newSelectedDetections):
	if newSelectedDetections.size() == 0:
		_set_side_panel(selected_detection_UI, false, right_panels)
	else:
		print("detection_change")
		setup_selected_detection_UI(newSelectedDetections)
		_set_side_panel(selected_detection_UI, true, right_panels)

func setup_selected_detection_UI(selected_detections):
	if selected_detections.size() == 1:
		detection_name.text = "enemy contact"
		update_detected_ship_counts(detected_type_roster, selected_detections)
	else:
		detection_name.text = str(selected_detections.size()) + " Fleets"
		update_detected_ship_counts(detected_type_roster, selected_detections)

func update_detected_ship_counts(roster, detections):
	var counts := {}
	for detection in detections:
		for type in detection.ship_intel.min:
			if !counts.has(type):
				counts[type] = {"min": 0, "max": 0}
			counts[type]["min"] += detection.ship_intel.min[type]
			counts[type]["max"] += detection.ship_intel.max[type]
	var labels := []

	for child in roster.get_children():
		if child is RichTextLabel:
			labels.append(child)

	# Sort class keys for deterministic ordering
	var class_keys := counts.keys()
	class_keys.sort()

	# Assign text to labels in turn, hide unused labels
	var i := 0
	for cls in class_keys:
		if i >= labels.size():
			break
		labels[i].visible = true
		labels[i].bbcode_text = "%s: %d - %d" % [cls, counts[cls].min, counts[cls].max]
		i += 1

	# Hide any remaining labels
	for j in range(i, labels.size()):
		labels[j].visible = false

#intel
func toggle_intel_ui():
	var next_visible = !intel_panel.visible
	_set_side_panel(intel_panel, next_visible, right_panels)
	air_recon_parent.visible = next_visible
	air_recon_parent.process_mode = PROCESS_MODE_INHERIT if next_visible else PROCESS_MODE_DISABLED

func _on_new_recon_flight(toggledOn):
	air_recon_parent._on_new_flight_button_pressed(toggledOn)
	air_recon_parent.process_mode = PROCESS_MODE_INHERIT if toggledOn else PROCESS_MODE_DISABLED

func add_recon_flight_line(flight_order):
	var newLine = air_recon_line_template.instantiate()
	newLine.frequency_changed.connect(_on_order_frequency_changed)
	newLine.info_pressed.connect(_on_order_info_pressed)
	newLine.cancel_requested.connect(order_cancelled)
	recon_flight_list.add_child(newLine)
	newLine.setup(flight_order)

func _on_order_frequency_changed(order, new_frequency: int) -> void:
	print("ui parent new freq")
	air_recon_parent._on_order_frequency_changed(order, new_frequency)

func _on_order_info_pressed(order):
	air_recon_parent._on_order_info_pressed(order)

func order_cancelled(order):
	air_recon_parent.order_cancelled(order)
