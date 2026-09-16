extends Area2D

@export var collisionPoly: CollisionPolygon2D 
@export var visiblePoly: Polygon2D 

var allShips: Array
var myShips: Array:
	set(value):
		myShips = value
		for ship in myShips:
			ship.Ship_Selected.connect(myShipSelected)

var has_mouse: bool:
	set(value):
		has_mouse = value
		for ship in myShips:
			ship.has_mouse = value

func myShipSelected(ship,selected):
	if !selected:
		queue_free()

func get_has_mouse() -> bool:
	return has_mouse

func _ready() -> void:
	_update_visibility()

func _process(delta: float) -> void:
	redefine_polygon(allShips, myShips)

# -------------------------
# Main: build near-circular polygon
# -------------------------
func redefine_polygon(all_ships: Array, my_ships: Array) -> void:
	# collect world positions
	var world_pts: Array = []
	for s in my_ships:
		if s:
			world_pts.append(s.global_position)

	# clear if none
	if world_pts.size()==0:
		visiblePoly.polygon = PackedVector2Array()
		collisionPoly.polygon = PackedVector2Array()
		_update_visibility()
		return

	# centroid and move Area2D there
	var centroid: Vector2 = _centroid(world_pts)
	global_position = centroid

	# ensure Polygon2D transform is identity
	visiblePoly.position = Vector2.ZERO
	visiblePoly.rotation_degrees = 0.0
	visiblePoly.scale = Vector2.ONE

	# convert world -> local (centered on 0,0)
	var local_pts: Array = []
	for p in world_pts:
		local_pts.append(p - centroid)

	# radial polygon that prefers circularity but always >= support
	var segments := 48
	var padding := 150.0
	var min_radius := 8.0
	var circle_blend := 0.5  # 0..1, closer to 1 => more circular
	var radial := _radial_polygon_from_points(local_pts, segments, padding, min_radius, circle_blend)

	# optionally smooth / densify a bit
	var final_poly := _resample_polygon(radial, radial.size())

	# assign to Polygon2D and CollisionPolygon2D (local coords)
	var arr := PackedVector2Array()
	for v in final_poly:
		arr.append(v)
	visiblePoly.polygon = arr
	collisionPoly.polygon = arr

	# update shader and visibility
	_update_visibility()

# -------------------------
# Helpers
# -------------------------
func _update_visibility() -> void:
	visiblePoly.visible = not collisionPoly.polygon.size()==0
	collisionPoly.disabled = collisionPoly.polygon.size()==0

func _centroid(points: Array) -> Vector2:
	var c := Vector2.ZERO
	for p in points:
		c += p
	return c / max(points.size(), 1)

# radial polygon: for each angle take support = max(p·dir), blend with avg circle radius,
# ensure radius >= support + padding so polygon always encloses points.
func _radial_polygon_from_points(points: Array, segments: int, padding: float, min_radius: float, blend: float) -> Array:
	var out: Array = []
	if points.size()==0:
		return out

	# average distance baseline
	var sumd := 0.0
	for p in points:
		sumd += p.length()
	var avgd := sumd / points.size()

	var circle_weight = clamp(blend, 0.0, 1.0)

	for i in range(segments):
		var angle := TAU * float(i) / float(segments)
		var dir := Vector2(cos(angle), sin(angle))
		var support := -INF
		for p in points:
			var proj = p.dot(dir)
			if proj > support:
				support = proj
		if support < 0.0:
			support = 0.0
		# blended baseline: move toward avgd as circle_weight -> 1
		var blended = lerp(support, avgd, circle_weight)
		# final radius must be at least support + padding and at least min_radius
		var radius = max(blended + padding, support + padding, min_radius)
		out.append(dir * radius)

	return out

# resample polygon uniformly along perimeter to keep smoothness
func _resample_polygon(poly: Array, target_count: int) -> Array:
	if poly.size()==0:
		return poly
	# compute perimeter and edges
	var edges := []
	var L := 0.0
	for i in range(poly.size()):
		var a = poly[i]
		var b = poly[(i + 1) % poly.size()]
		var l = (b - a).length()
		edges.append({"a":a, "b":b, "l":l})
		L += l
	var out := []
	for i in range(target_count):
		var t := float(i) / float(target_count)
		var dist := t * L
		var acc := 0.0
		for e in edges:
			if acc + e.l >= dist:
				var local_t = (dist - acc) / e.l
				out.append(e.a.lerp(e.b, local_t))
				break
			acc += e.l
	return out
