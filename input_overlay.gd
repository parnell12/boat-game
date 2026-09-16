extends Node2D

var path_points: Array[Vector2] = []
var area_points: Array[Vector2] = []
var drag_start: Vector2
var drag_end: Vector2
var show_rect := true
var show_path := true
var show_area := true

func _draw() -> void:
	# Draw selection rectangle
	if show_rect:
		var rect := Rect2(drag_start, drag_end - drag_start).abs()
		draw_rect(rect, Color(0.2, 0.6, 1.0, 0.15), true)
		draw_rect(rect, Color(0.2, 0.6, 1.0, 0.8), false, 2.0)

	# Draw route path
	if show_path and path_points.size() > 1:
		draw_polyline(path_points, Color(1, 0.8, 0.2), 3.0)
		_draw_arrowhead(path_points)


	# Draw area polygon
	if show_area and area_points.size() > 1:
		draw_polyline(area_points + [area_points[0]], Color(0.2, 1, 0.4), 3.0)

func _draw_arrowhead(points: Array[Vector2]) -> void:
	if points.size() < 2:
		return

	var tip := points[-1]
	var prev := points[-2]

	var dir := (tip - prev).normalized()
	var perp := Vector2(-dir.y, dir.x)  # perpendicular vector

	var size := 12.0  # arrowhead length
	var width := 6.0  # arrowhead half-width

	var base := tip - dir * size
	var left := base + perp * width
	var right := base - perp * width

	draw_line(tip, left, Color(1, 0.8, 0.2), 3.0)
	draw_line(tip, right, Color(1, 0.8, 0.2), 3.0)
