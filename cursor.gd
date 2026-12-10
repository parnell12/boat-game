extends Node2D
var candidate = null

var pull_radius := 15.0
var pull_strength := 3.0
var snap_radius := 10.0

func set_candidate(t):
	candidate = t

func _process(delta):
	var mouse_pos = get_viewport().get_mouse_position()
	if candidate:
			# Convert world → screen
			var screen_pos = get_viewport().get_canvas_transform() * candidate.global_position
			var dist = mouse_pos.distance_to(screen_pos)

			if dist <= snap_radius:
			# Snap directly to the target
				position = screen_pos
				Input.warp_mouse(position)
			else:
			# Outside snap range → follow mouse normally
				position = mouse_pos
	else:
		position = mouse_pos
