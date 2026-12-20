extends Camera2D

var freeCamera: bool = true
var hasMouse: bool = true

# Zoom settings
var zoom_step := 0.025
@export var min_zoom := 0.02
@export var max_zoom := 1
@export var sea : ColorRect
var seaMaterial

signal zoomed(newValue)

# Panning settings
var max_pan_speed := 3000
var edge_threshold := 10  # Pixels from edge to start panning
var easing_speed := 5  # Higher = snappier, lower = smoother


var pan_velocity := Vector2.ZERO
var target_velocity := Vector2.ZERO

func _ready():
	set_process(true)
	seaMaterial = sea.material

func _input(event):
	if hasMouse and freeCamera and event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			zoom_camera(-zoom_step)
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			zoom_camera(zoom_step)

func zoom_camera(delta):
	
	var mouse_world_pos := get_global_mouse_position()
	# Apply new zoom
	var new_zoom := zoom + Vector2(delta, delta)
	new_zoom.x = clamp(new_zoom.x, min_zoom, max_zoom)
	new_zoom.y = clamp(new_zoom.y, min_zoom, max_zoom)
	zoom = new_zoom
	# After zooming, recalculate what world position the mouse now points to
	var new_mouse_world_pos := get_global_mouse_position()

	# Adjust camera position to keep mouse world position consistent
	var correction := mouse_world_pos - new_mouse_world_pos
	position += correction
	zoomed.emit(zoom)
	var z := zoom.x

	var minor_spacing := 100.0
	var major_spacing := 500.0
	var major_fade := 0.0

	if z >= 0.5:
		# 100px minor / 500px major (fade 500px in as zoom approaches zoom_100_to_500)
		minor_spacing = 100.0
		major_spacing = 500.0
		var t := inverse_lerp(0.5 + 0.1, 0.5, z)
		major_fade = clampf(t, 0.0, 1.0)
	elif z >= 0.08:
		# 500px minor / 1000px major (crossfade from 100/500 into 500/1000)
		minor_spacing = 500.0
		major_spacing = 1000.0
		var t := inverse_lerp(0.08 + 0.1, 0.08, z)
		major_fade = clampf(t, 0.0, 1.0)
	else:
		# Far out: keep 1000px sectors dominant (optionally switch to 1000/5000 if you have one)
		minor_spacing = 1000.0
		major_spacing = 5000.0
		major_fade = 0.5

	seaMaterial.set_shader_parameter("camera_zoom", z)
	seaMaterial.set_shader_parameter("minor_grid_spacing", minor_spacing)
	seaMaterial.set_shader_parameter("major_grid_spacing", major_spacing)
	seaMaterial.set_shader_parameter("major_fade", major_fade)


func _process(delta):
	if hasMouse and freeCamera:
		var viewport_size := get_viewport_rect().size
		var mouse_pos := get_viewport().get_mouse_position()
		var target_direction := Vector2.ZERO
		if mouse_pos.x <= edge_threshold:
			target_direction.x -= 1
		elif mouse_pos.x >= viewport_size.x - edge_threshold:
			target_direction.x += 1
			
		if mouse_pos.y <= edge_threshold:
			target_direction.y -= 1
		elif mouse_pos.y >= viewport_size.y - edge_threshold:
			target_direction.y += 1
			
		# Accelerate toward target direction
		# Set target velocity
		target_velocity = target_direction.normalized() * max_pan_speed/(zoom.x*5)
		# Ease current velocity toward target
		pan_velocity = target_velocity
		pan_velocity = pan_velocity.lerp(target_velocity, easing_speed * (0.02)/(zoom.x*5))
		# Move camera
		position += pan_velocity * (delta/Engine.time_scale)
		seaMaterial.set_shader_parameter("camera_pos", global_position)
