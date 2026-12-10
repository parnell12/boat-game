extends Node

var zones: Array = []   # each zone: {pos: Vector2, radius: float, weight: float}

func add_zone(pos: Vector2, radius: float, weight := 1.0):
	zones.append({"pos": pos, "radius": radius, "weight": weight})

func remove_zone(zone):
	zones.erase(zone)

func danger_at_point(p: Vector2) -> float:
	var total := 0.0
	for z in zones:
		var dist = p.distance_to(z.pos)
		if dist < z.radius:
			# linear falloff (optional)
			total += z.weight
	return total

func is_point_dangerous(p: Vector2, threshold := 0.1) -> bool:
	return danger_at_point(p) > threshold
