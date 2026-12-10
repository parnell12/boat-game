extends Control
class_name TechTreeUI

## Attach this to a Control node. Builds itself entirely in code, so the
## only thing you need in the scene is an empty Control with this script
## (give it a reasonable min size / anchor it to fill its parent).
##
## Wire up in the editor or in code:
##   tech_tree_ui.tech_manager = <your TechManager node>
##   tech_tree_ui.team = 1

@export var tech_manager: military_industrial_complex:
	get: 
		print(get_parent().get_parent().technology)
		return get_parent().get_parent().technology
@export var team: int = 1

@export var node_button_size := Vector2(150, 56)
@export var position_scale := Vector2(180, 110)   # tree_position units -> pixels
@export var canvas_margin := Vector2(100, 100)     # padding so nodes near (0,0) aren't clipped

var current_manufacturer: String = ""
var _tab_bar: TabBar
var _scroll: ScrollContainer
var _canvas: TechTreeCanvas
var _node_layer: Control
var _node_buttons: Dictionary = {}     # tech_id -> Button
var _info_label: Label

func _ready() -> void:
	await Engine.get_main_loop().process_frame
	if tech_manager == null:
		push_warning("TechTreeUI: tech_manager not assigned")
		return

	_build_layout()
	_populate_tabs()
	tech_manager.tech_unlocked.connect(_on_tech_unlocked)
	tech_manager.tech_unlock_failed.connect(_on_tech_unlock_failed)

	if not current_manufacturer.is_empty():
		_show_manufacturer(current_manufacturer)


# ---------------------------------------------------------
# Layout construction
# ---------------------------------------------------------

func _build_layout() -> void:
	# ROOT PANEL (background)
	var back_panel := Panel.new()
	back_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.6)   # white, 60% opacity
	back_panel.add_theme_stylebox_override("panel", sb)

	add_child(back_panel)

	# MAIN LAYOUT CONTAINER
	var root_vbox := VBoxContainer.new()
	root_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	back_panel.add_child(root_vbox)

	# TAB BAR
	_tab_bar = TabBar.new()
	_tab_bar.tab_close_display_policy = TabBar.CLOSE_BUTTON_SHOW_NEVER
	_tab_bar.tab_changed.connect(_on_tab_changed)
	root_vbox.add_child(_tab_bar)

	# INFO LABEL
	_info_label = Label.new()
	_info_label.text = ""
	_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	root_vbox.add_child(_info_label)

	# SCROLL AREA
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.add_child(_scroll)

	# STACK (canvas + node layer)
	var stack := Control.new()
	_scroll.add_child(stack)

	_canvas = TechTreeCanvas.new()
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.add_child(_canvas)

	_node_layer = Control.new()
	_node_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.add_child(_node_layer)


func _populate_tabs() -> void:
	_tab_bar.clear_tabs()
	var manufacturers = tech_manager.manufacturer_trees.keys()
	manufacturers.sort()
	for m in manufacturers:
		print(m)
		_tab_bar.add_tab(m)
	if manufacturers.size() > 0:
		current_manufacturer = manufacturers[0]


func _on_tab_changed(tab_index: int) -> void:
	var manufacturers = tech_manager.manufacturer_trees.keys()
	manufacturers.sort()
	if tab_index >= 0 and tab_index < manufacturers.size():
		_show_manufacturer(manufacturers[tab_index])


# ---------------------------------------------------------
# Rendering a manufacturer's tree
# ---------------------------------------------------------

func _show_manufacturer(manufacturer: String) -> void:
	current_manufacturer = manufacturer
	_clear_node_layer()

	var tree_nodes: Array = tech_manager.manufacturer_trees.get(manufacturer, [])
	var unlocked = tech_manager.unlocked_tech_ids.get(team, {})

	var typed_nodes: Array[TechNode] = []
	var screen_positions: Dictionary = {}
	var max_extent := Vector2.ZERO

	for node in tree_nodes:
		typed_nodes.append(node)
		var pos = node.tree_position * position_scale + canvas_margin
		screen_positions[node.id] = pos + node_button_size * 0.5
		max_extent = max_extent.max(pos + node_button_size)

		var button := _make_node_button(node, unlocked.has(node.id))
		button.position = pos
		button.size = node_button_size
		_node_layer.add_child(button)
		_node_buttons[node.id] = button

	_node_layer.custom_minimum_size = max_extent + canvas_margin
	_canvas.custom_minimum_size = max_extent + canvas_margin
	_canvas.nodes = typed_nodes
	_canvas.node_screen_pos = screen_positions
	_canvas.unlocked_lookup = unlocked
	_canvas.queue_redraw()


func _clear_node_layer() -> void:
	for child in _node_layer.get_children():
		child.queue_free()
	_node_buttons.clear()


func _make_node_button(node: TechNode, is_unlocked: bool) -> Button:
	var button := Button.new()
	button.text = "%s\n(%d RP)" % [node.display_name, node.cost]
	button.tooltip_text = node.description
	button.clip_text = true

	var can_afford = tech_manager.can_unlock(team, node.id)
	if is_unlocked:
		button.modulate = Color(0.4, 1.0, 1.0)
		button.disabled = true
	elif can_afford:
		button.modulate = Color(1.0, 1.0, 1.0)
		button.disabled = false
	else:
		button.modulate = Color(0.55, 0.55, 1.0)
		button.disabled = false   # keep clickable so _on_node_pressed can explain *why* it's locked

	button.pressed.connect(_on_node_pressed.bind(node))
	return button


func _on_node_pressed(node: TechNode) -> void:
	if tech_manager.unlocked_tech_ids.get(team, {}).has(node.id):
		return
	if not tech_manager.can_unlock(team, node.id):
		_info_label.text = "Can't unlock '%s' yet — check prerequisites and research points." % node.display_name
		return
	tech_manager.unlock_tech(team, node.id)


# ---------------------------------------------------------
# React to TechManager state changes
# ---------------------------------------------------------

func _on_tech_unlocked(unlocked_team: int, manufacturer: String, tech_id: String) -> void:
	if unlocked_team != team:
		return
	_info_label.text = "Unlocked: %s" % tech_id
	if manufacturer == current_manufacturer:
		_show_manufacturer(current_manufacturer)   # cheap full rebuild; fine for tech-tree-sized node counts

func _on_tech_unlock_failed(failed_team: int, tech_id: String, reason: String) -> void:
	if failed_team != team:
		return
	_info_label.text = "Unlock failed (%s): %s" % [reason, tech_id]


func _on_button_4_toggled(toggled_on: bool) -> void:
	visible = (toggled_on) # Replace with function body.
