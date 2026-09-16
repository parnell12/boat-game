extends Node2D

@export var danger_value: float = 50.0
@export var polygon: PackedVector2Array
@export var falloff: float = 0.0  # 0 = uniform, >0 = radial falloff

func get_world_polygon() -> PackedVector2Array:
	var result := PackedVector2Array()
	for p in polygon:
		result.append(to_global(p))
	return result
	
func update_danger(danger_field):
	var poly = get_world_polygon()
	danger_field.add_danger_polygon(poly, danger_value)
