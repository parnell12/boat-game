extends Area2D

signal selected(marker)

# Marker properties
@export var type := 0
var is_selected := false

# Rotation arc
@export var min_rot := -45.0
@export var max_rot := 45.0
@export var extra_data := {}

# Dragging
var dragging_marker := false
var drag_offset := Vector2.ZERO

# Arc editing
var dragging_min := false
var dragging_max := false

# Visual constants
const MARKER_RADIUS := 8.0
const ARC_RADIUS := 32.0
const HANDLE_RADIUS := 8.0
var font 

func _ready():
	font = load("res://tools/RobotoMono-Regular.ttf")
	input_pickable = true
	queue_redraw()
	print("disabled:", $CollisionShape2D.disabled)
	print("monitoring:", monitoring)
	print("monitorable:", monitorable)
	print("input_pickable:", input_pickable)
	print("layer:", collision_layer)
	print("mask:", collision_mask)
	print("Global shape pos:", $CollisionShape2D.global_position)
	print("Marker global pos:", global_position)
	print("Marker viewport:", get_viewport())

# ---------------------------------------------------------
# INPUT HANDLING
# ---------------------------------------------------------
func _input_event(viewport, event, shape_idx):
	var local_pos := to_local(event.position)
	# Mouse down
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			# Check arc handles first
			print("testing")
			if _hit_min_handle(local_pos):
				print("hitmin")
				dragging_min = true
				return

			if _hit_max_handle(local_pos):
				print("hitmax")
				dragging_max = true
				return

			# Otherwise, select marker
			emit_signal("selected", self)
			is_selected = true
			queue_redraw()

			# Start dragging marker
			dragging_marker = true
			drag_offset = local_pos
			return

		else:
			# Mouse released
			dragging_marker = false
			dragging_min = false
			dragging_max = false
			return

	# Mouse motion
	if event is InputEventMouseMotion:
		if dragging_min:
			var angle = (local_pos).angle()
			var deg = wrapf(rad_to_deg(angle), -180.0, 180.0)

			min_rot = rad_to_deg(angle)
			queue_redraw()
			emit_signal("selected", self)
			return

		if dragging_max:
			var angle = (local_pos).angle()
			var deg = wrapf(rad_to_deg(angle),  -180.0, 180.0)

			max_rot = rad_to_deg(angle)
			queue_redraw()
			emit_signal("selected", self)
			return

		if dragging_marker:
			# Move marker in parent space
			var parent_pos = get_parent().to_local(event.position)
			position = parent_pos - drag_offset
			queue_redraw()
			emit_signal("selected", self)
			return

# ---------------------------------------------------------
# HIT TESTING
# ---------------------------------------------------------
func _hit_min_handle(local_pos: Vector2) -> bool:
	var angle = deg_to_rad(min_rot)
	var handle_pos = Vector2.RIGHT.rotated(angle) * ARC_RADIUS
	return local_pos.distance_to(handle_pos) <= HANDLE_RADIUS

func _hit_max_handle(local_pos: Vector2) -> bool:
	var angle = deg_to_rad(max_rot)
	var handle_pos = Vector2.RIGHT.rotated(angle) * ARC_RADIUS
	return local_pos.distance_to(handle_pos) <= HANDLE_RADIUS

# ---------------------------------------------------------
# DRAWING
# ---------------------------------------------------------
func _draw():
	# Marker circle
	var col = Color(1, 0.8, 0.2) if  is_selected else Color(0.8, 0.8, 0.8)
	draw_circle(Vector2.ZERO, MARKER_RADIUS, col)
	_draw_type_label()

	# Only draw arc for turret types
	if type == 0 or type == 2:
		var start = deg_to_rad(min_rot)
		var end = deg_to_rad(max_rot)

		# Ensure end is ahead of start for draw_arc
		if end < start:
			end += TAU

		var arc_color := Color(1, 0.3, 0.3)

		# Arc
		draw_arc(Vector2.ZERO, ARC_RADIUS, start, end, 32, arc_color, 2.0)

		# Lines from center to arc endpoints
		var start_pos := Vector2.RIGHT.rotated(start) * ARC_RADIUS
		var end_pos := Vector2.RIGHT.rotated(end) * ARC_RADIUS

		draw_line(Vector2.ZERO, start_pos, arc_color, 1.5)
		draw_line(Vector2.ZERO, end_pos, arc_color, 1.5)


		if is_selected:
			# Min handle
			var min_pos = Vector2.RIGHT.rotated(start) * ARC_RADIUS
			draw_circle(min_pos, HANDLE_RADIUS, Color(1, 0.4, 0.4))

			# Max handle
			var max_pos = Vector2.RIGHT.rotated(end) * ARC_RADIUS
			draw_circle(max_pos, HANDLE_RADIUS, Color(0.4, 1, 0.4))

func _draw_type_label():
	const TYPE_NAMES := {
	0: "T",
	1: "AA",
	2: "To",
	3: "P",
	5: "X"
	}
	var text = TYPE_NAMES[type]

	# Measure text so we can center it
	var size = font.get_string_size(text)

	# Position label slightly above the marker
	var pos := Vector2(-size.x * 0.5, -MARKER_RADIUS - 6)

	# Color depends on selection
	var col :=  Color(1, 1, 1) if is_selected else Color(0.6, 0.6, 0.6)

	draw_string(font, pos, text, 0,-1,16,col)
# ---------------------------------------------------------
# EXTERNAL API
# ---------------------------------------------------------
func set_selected(v: bool):
	is_selected = v
	queue_redraw()
