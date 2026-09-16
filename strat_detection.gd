#	strat_detection.gd
extends Node2D

@export var is_live: bool = true
var fade: float = 1.0
var intel_data = {}

func _draw() -> void:
	if is_live:
		draw_circle(Vector2.ZERO, 8, Color(0, 1, 0, 0.9)) # bright green
	else:
		draw_circle(Vector2.ZERO, 8, Color(1, 0, 0, 0.9*fade))
	if trail.size() > 1:
		for i in range(trail.size() - 1):
			var p1 = trail[i]
			var p2 = trail[i + 1]

			# Age factor: 0 = oldest, 1 = newest
			var age_factor = float(i) / float(trail.size() - 1)

			# Fade newer segments brighter, older segments dimmer
			var alpha = lerp(0.1, 0.8, age_factor) * fade
			var col = Color(1, 1, 0, alpha)

			draw_line(p1, p2, col, 2.0)

func set_live_state(live: bool) -> void:

	is_live = live
	queue_redraw()

func _draw_dashed_circle(radius: float, segments: int = 32, dash_ratio: float = 0.5) -> void:
	var angle_step = TAU / segments
	for i in range(segments):
		if i % 2 == 0: 
			var a1 = i * angle_step
			var a2 = a1 + angle_step * dash_ratio
			var p1 = Vector2(cos(a1), sin(a1)) * radius
			var p2 = Vector2(cos(a2), sin(a2)) * radius
			draw_line(p1, p2, Color(1, 0, 0, 0.6*fade), 2.0)

var trail_global: Array[Vector2] = []
var trail = []
@export var max_trail_points: int = 20

func add_trail_point(global_pos: Vector2) -> void:
	trail_global.append(global_pos)
	if trail_global.size() > max_trail_points:
		trail_global.pop_front()
	trail = trail_global.map(func(element): return to_local(element))
	queue_redraw()

func set_selected(selected):
	pass
