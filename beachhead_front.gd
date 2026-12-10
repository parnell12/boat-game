# beachhead_front.gd
extends front_base
class_name beachhead_front

@export var center: Vector2
@export var max_radius: float = 60.0
@export var invading_team: int = 0
var polygon: Polygon2D

func setup(p_center: Vector2, p_team: int, p_max_radius: float = 60.0) -> void:
	center = p_center
	invading_team = p_team
	max_radius = p_max_radius
	progress = 0.02   # tiny toehold on landing

func _update_all() -> void:
	if polygon == null:
		polygon = Polygon2D.new()
		add_child(polygon)
	var radius = max_radius * progress
	var pts := PackedVector2Array()
	var steps = 24
	for i in range(steps):
		var a = TAU * float(i) / float(steps)
		pts.append(center + Vector2(cos(a), sin(a)) * radius)
	polygon.polygon = pts

func get_control_polygon(team: int) -> PackedVector2Array:
	return polygon.polygon if team == invading_team else PackedVector2Array()

func _get_influence_origin() -> Variant:
	return center

func _collect_applicable_ports() -> void:
	# same containment scan as frontline, but against `polygon` directly
	# instead of polygon_a/polygon_b
	pass
