extends Node2D

var active := false
var start := Vector2.ZERO
var end := Vector2.ZERO

func _draw():
	if not active:
		return
	

	var rect = Rect2(start, end - start).abs()
	draw_rect(rect, Color(0.2, 0.6, 1.0, 0.2), true)
	draw_rect(rect, Color(0.2, 0.6, 1.0, 0.8), false)
