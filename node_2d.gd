
extends Node2D

@export var is_live: bool = true

func _draw() -> void:
	if is_live:
		draw_circle(Vector2.ZERO, 8, Color(0, 1, 0, 0.9)) # bright green
	else:
		draw_circle(Vector2.ZERO, 8, Color(1, 0, 0, 0.4)) # faded red
	if trail.size() > 1:
		draw_polyline(trail, Color(1, 1, 0, 0.7), 2.0)

func set_live_state(live: bool) -> void:
	is_live = live
	queue_redraw()

func _draw_dashed_circle(radius: float, segments: int = 32, dash_ratio: float = 0.5) -> void:
	var angle_step = TAU / segments
	for i in range(segments):
		if i % 2 == 0: 
			var a1 = i * angle_step
			var a2 = (i + dash_ratio) * angle_step
			var p1 = Vector2(cos(a1), sin(a1)) * radius
			var p2 = Vector2(cos(a2), sin(a2)) * radius
			draw_line(p1, p2, Color(1, 0, 0, 0.6), 2.0)

var trail: Array[Vector2] = []
@export var max_trail_points: int = 20

func add_trail_point(pos: Vector2) -> void:
	trail.append(pos)
	if trail.size() > max_trail_points:
		trail.pop_front()
	queue_redraw()
