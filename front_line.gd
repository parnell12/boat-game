extends front_base
class_name frontline

#this node has two children which are paths representing theater limits. Two of the children are theater limits which show the extent of the theater, e.g
#								_________
#______________________________/
#			___________|__________________
#___________/
#It has a main curve which is the frontline and stretches from one limit to another
#it also has a series of guidance curves which are used to guide the frontline.
#it also has two polygons which are an overlay, showing which team controls the land on either side 
#this node stores a 'progress' value from 0-1. if progress is 0.5, the frontline passes through a point 50% along both theater limit lines as well as each of the guidelines.


#the first thing this class does is place the frontline curve according to the progress value 
#then, it sets up the two polygons. Polygon 1 is setup with points from the starts of the theater limit paths, going along the theatre limit path up to thefrontline curve, then using the frontline curve to close the polygon
#Polygon2 is the same but on the other side of the frontline curve (starting at the ends of the theater limit paths)

#every 5 seconds, the node is updated.
#when it is updated the progress value is recalculated (to be implemented later, temporary version it is increased by 0.01)
#the frontline curve then moves, and the polygons are recalculated. 



# How many samples to use when sampling a path segment for polygon edges
@export_range(2, 64, 1)
var polygon_segment_samples: int = 16

# Internal references
var theater_limits: Array[Path2D] = []
var guidance_paths: Array[Path2D] = []
var frontline_path: Path2D
var polygon_a: Polygon2D
var polygon_b: Polygon2D

func _ready() -> void:
	_find_and_setup_children()
	_setup_timer()
	_update_all() # initial placement
	_collect_applicable_ports()

func _find_and_setup_children() -> void:
	# Collect Path2D children. The first two Path2D found are treated as theater limits.
	theater_limits.clear()
	guidance_paths.clear()
	for child in get_children():
		if child is Path2D:
			theater_limits.append(child)

	# Ensure we have at least two theater limits
	if theater_limits.size() < 2:
		push_error("frontline: Need at least two Path2D children to act as theater limits.")
		# still continue, but behavior will be limited

	# Any Path2D beyond the first two are guidance curves
	if theater_limits.size() > 2:
		guidance_paths = theater_limits.slice(2, theater_limits.size())
		theater_limits = theater_limits.slice(0, min(2, theater_limits.size()))
	else:
		guidance_paths = []

	# Find or create frontline Path2D
	frontline_path = $FrontlinePath if has_node("FrontlinePath") else null
	if frontline_path == null:
		frontline_path = Path2D.new()
		frontline_path.name = "FrontlinePath"
		add_child(frontline_path)
		frontline_path.owner = owner

	# Find or create polygons
	polygon_a = $PolygonA if has_node("PolygonA") else null
	if polygon_a == null:
		polygon_a = Polygon2D.new()
		polygon_a.name = "PolygonA"
		add_child(polygon_a)
		polygon_a.owner = owner

	polygon_b = $PolygonB if has_node("PolygonB") else null
	if polygon_b == null:
		polygon_b = Polygon2D.new()
		polygon_b.name = "PolygonB"
		add_child(polygon_b)
		polygon_b.owner = owner

func _apply_ports_to_progress() -> void:
	# Ensure we have ports collected (call _collect_applicable_ports() before this if needed)
	if applicable_ports == null:
		applicable_ports = []

	# Get frontline first point in world coords (fallback if missing)
	var frontline_first_world = null
	if frontline_path != null and frontline_path.curve != null and frontline_path.curve.get_point_count() > 0:
		frontline_first_world = frontline_path.to_global(frontline_path.curve.get_point_position(0))
	else:
		# If no frontline yet, don't change progress
		return

	var net_influence := 0.0
	var total_abs := 0.0

	for port in applicable_ports:
		if port == null:
			continue

		# read supply_per_tick
		var supply = port.supply_per_tick

		# team must be 0 or 1; team 0 increases progress, team 1 decreases
		var direction = 1 if port.team == 0 else -1
		# port world position
		var port_world = port.global_position

		# distance to first frontline point (simple, not precise)
		var dist = port_world.distance_to(frontline_first_world)
		if dist < 1.0:
			dist = 1.0

		# simple linear decay: supply / (1 + dist * falloff)
		var influence = direction * supply / (1.0 + dist * PORT_INFLUENCE_FALLOFF)

		net_influence += influence
		total_abs += abs(influence)

	# Convert net influence to progress change per second, scale by delta_seconds
	var progress = net_influence * PORT_SCALE_TO_PROGRESS 
	# Apply and clamp
	progress = clamp(progress, 0.0, 1.0)


func _update_all() -> void:
	
	_place_frontline()
	_update_polygons()

func _place_frontline() -> void:
	# Build frontline points: start at theater_limits[0] at progress,
	# then each guidance path at progress (in order), then theater_limits[1] at progress.
	var points: Array[Vector2] = []

	if theater_limits.size() >= 1:
		var p0 = _point_on_path_at_progress(theater_limits[0], progress)
		points.append(p0)
	# guidance paths in the order they appear in the scene tree
	for guide in guidance_paths:
		var pg = _point_on_path_at_progress(guide, progress)
		points.append(pg)
	if theater_limits.size() >= 2:
		var p1 = _point_on_path_at_progress(theater_limits[1], progress)
		points.append(p1)

	# Apply to frontline curve's Curve2D
	var curve: Curve2D = frontline_path.curve
	if curve == null:
		curve = Curve2D.new()
		frontline_path.curve = curve

	# Clear existing points and add new ones
	curve.clear_points()
	for pt in points:
		curve.add_point(pt)

	# Optionally bake the curve for interpolation usage elsewhere
	curve.bake_interval = 4.0

func _update_polygons() -> void:
	# If we don't have two theater limits, bail out
	if theater_limits.size() < 2:
		return

	var limit_a: Path2D = theater_limits[0]
	var limit_b: Path2D = theater_limits[1]
	var curve_a: Curve2D = limit_a.curve
	var curve_b: Curve2D = limit_b.curve
	if curve_a == null or curve_b == null:
		return

	# Distances along each limit corresponding to progress
	var len_a = curve_a.get_baked_length()
	var len_b = curve_b.get_baked_length()
	if len_a <= 0.0 or len_b <= 0.0:
		return
	var dist_a = len_a * clamp(progress, 0.0, 1.0)
	var dist_b = len_b * clamp(progress, 0.0, 1.0)

	# Sample A from start to its progress (returns points in limit_a local space)
	var a_side_points = _sample_curve_segment(curve_a, 0.0, dist_a, polygon_segment_samples)
	# Sample A from progress to end (for polygon B)
	var a_side_points_end = _sample_curve_segment(curve_a, dist_a, len_a, polygon_segment_samples)

	# Sample B in two ways:
	var b_side_points_start = _sample_curve_segment(curve_b, 0.0, dist_b, polygon_segment_samples)
	var b_side_points_end = _sample_curve_segment(curve_b, dist_b, len_b, polygon_segment_samples)

	# Frontline curve and baked length
	var frontline_curve: Curve2D = frontline_path.curve
	if frontline_curve == null:
		return
	var frontline_len = frontline_curve.get_baked_length()
	if frontline_len <= 0.0:
		return

	# Helper: find closest distance along a baked curve to a world-space point
	var closest = func _closest_baked_distance(curve: Curve2D, path_node: Node2D, world_point: Vector2, samples: int = 64) -> float:
		var best_d = 0.0
		var best_dist = INF
		var total = curve.get_baked_length()
		if total <= 0.0:
			return 0.0
		for i in range(samples + 1):
			var f = float(i) / float(samples)
			var d = lerp(0.0, total, f)
			var sample_pt = path_node.to_global(curve.sample_baked(d))
			var dsq = sample_pt.distance_squared_to(world_point)
			if dsq < best_dist:
				best_dist = dsq
				best_d = d
		return best_d

	# Points on limits at progress (in world space)
	var a_progress_world = limit_a.to_global(curve_a.sample_baked(dist_a))
	var b_progress_world = limit_b.to_global(curve_b.sample_baked(dist_b))

	# Find distances along frontline nearest to those progress points
	var idx_dist_a = closest.call(frontline_curve, frontline_path, a_progress_world, max(32, polygon_segment_samples * 2))
	var idx_dist_b = closest.call(frontline_curve, frontline_path, b_progress_world, max(32, polygon_segment_samples * 2))

	# Build frontline segment by sampling between those two distances (in frontline local space)
	var f_a = idx_dist_a
	var f_b = idx_dist_b
	# Ensure ordering: we want the segment from A to B in the natural direction along the frontline.
	# If f_a <= f_b sample forward, otherwise sample forward wrapping is not desired so sample backward.
	var frontline_segment_local: Array = []
	if f_a <= f_b:
		frontline_segment_local = _sample_curve_segment(frontline_curve, f_a, f_b, polygon_segment_samples)
	else:
		# If A is after B along the baked curve, sample from f_b to f_a and reverse to get A->B
		var tmp_seg = _sample_curve_segment(frontline_curve, f_b, f_a, polygon_segment_samples)
		# reverse tmp_seg to get from A to B
		for i in range(tmp_seg.size() - 1, -1, -1):
			frontline_segment_local.append(tmp_seg[i])

	# Helper to convert a point from a path's local space into a polygon node's local space
	var get_local = func _to_poly_local(poly_node: Node2D, path_node: Node2D, local_point: Vector2) -> Vector2:
		return poly_node.to_local(path_node.to_global(local_point))

	# Helper to clean near-duplicate points (in polygon-local space)
	const CLEAN_EPS := 0.5
	var clean = func _clean_local_points(arr: Array) -> Array:
		var out := []
		var last = null
		for p in arr:
			if last == null or last.distance_to(p) > CLEAN_EPS:
				out.append(p)
				last = p
		return out

	# Build polygon A (points converted into polygon_a local space)
	var poly_a_local: Array = []
	# A side: start -> progress (limit_a local -> polygon_a local)
	for pt in a_side_points:
		poly_a_local.append(get_local.call(polygon_a, limit_a, pt))
	# frontline from A to B (frontline local -> polygon_a local)
	for pt in frontline_segment_local:
		poly_a_local.append(get_local.call(polygon_a, frontline_path, pt))
	# B side: progress -> start (we sampled 0..dist_b, so reverse to go from progress back to start)
	for i in range(b_side_points_start.size() - 1, -1, -1):
		poly_a_local.append(get_local.call(polygon_a, limit_b, b_side_points_start[i]))

	# Clean and assign polygon A
	poly_a_local = clean.call(poly_a_local)
	if poly_a_local.size() >= 3:
		var packed_a := PackedVector2Array()
		for v in poly_a_local:
			packed_a.append(v)
		polygon_a.polygon = packed_a
	else:
		polygon_a.polygon = PackedVector2Array()

	# Build polygon B (points converted into polygon_b local space)
	var poly_b_local: Array = []
	# B side: end -> progress (we sampled dist_b..len_b which goes progress->end, so reverse to start at end)
	for i in range(b_side_points_end.size() - 1, -1, -1):
		poly_b_local.append(get_local.call(polygon_b, limit_b, b_side_points_end[i]))
	# frontline from B to A (reverse of frontline_segment_local)
	for i in range(frontline_segment_local.size() - 1, -1, -1):
		poly_b_local.append(get_local.call(polygon_b, frontline_path, frontline_segment_local[i]))
	# A side: progress -> end (we sampled dist_a..len_a which goes progress->end, append as-is)
	for pt in a_side_points_end:
		poly_b_local.append(get_local.call(polygon_b, limit_a, pt))

	# Clean and assign polygon B
	poly_b_local = clean.call(poly_b_local)
	if poly_b_local.size() >= 3:
		var packed_b := PackedVector2Array()
		for v in poly_b_local:
			packed_b.append(v)
		polygon_b.polygon = packed_b
	else:
		polygon_b.polygon = PackedVector2Array()

func _point_on_path_at_progress(path: Path2D, t: float) -> Vector2:
	# Returns the point on the path's curve at normalized progress t in [0,1]
	if path == null or path.curve == null:
		return Vector2.ZERO
	var curve: Curve2D = path.curve
	var length = curve.get_baked_length()
	if length <= 0.0:
		# fallback to first point if no baked length
		if curve.get_point_count() > 0:
			return curve.get_point_position(0)
		return Vector2.ZERO
	var dist = clamp(t, 0.0, 1.0) * length
	return curve.sample_baked(dist)

func _sample_curve_segment(curve: Curve2D, from_dist: float, to_dist: float, samples: int) -> Array[Vector2]:
	# Samples 'samples' points evenly between from_dist and to_dist (distances along baked length).
	# from_dist and to_dist are distances along the curve (not normalized). If from_dist > to_dist, they will be swapped.
	var pts: Array[Vector2] = []
	if curve == null:
		return pts
	var total_len = curve.get_baked_length()
	if total_len <= 0.0:
		# fallback to control points
		for i in range(curve.get_point_count()):
			pts.append(curve.get_point_position(i))
		return pts

	var a = clamp(from_dist, 0.0, total_len)
	var b = clamp(to_dist, 0.0, total_len)
	if a > b:
		var tmp = a
		a = b
		b = tmp

	if samples <= 1:
		pts.append(curve.sample_baked(a))
		pts.append(curve.sample_baked(b))
		return pts

	for i in range(samples + 1):
		var f = float(i) / float(samples)
		var d = lerp(a, b, f)
		pts.append(curve.sample_baked(d))
	return pts

# Optional: expose a manual refresh method
func refresh() -> void:
	_update_all()
	_collect_applicable_ports()

# Public: collect all merchant ports that are inside or partly inside either polygon_a or polygon_b
func _collect_applicable_ports() -> void:
	applicable_ports.clear()

	# Get polygon global vertex lists
	var poly_a_global := _polygon_global_points(polygon_a)
	var poly_b_global := _polygon_global_points(polygon_b)
	if poly_a_global.size()==0 and poly_b_global.size()==0 :
		return

	# For each candidate, test intersection with either polygon
	for port in get_tree().get_nodes_in_group("supply ports"):
		if not (port is Area2D):
			continue
		# get port collision polygon in global coords (array of Vector2). May be empty if no collision info.
		var port_poly_global := _port_collision_global(port)
		# also include the port's global position as a sample point
		var port_pos_global = port.global_position if "global_position" in port else port.get_global_transform().origin
		# If either polygon contains any port sample point OR any edges intersect, consider it applicable
		var inside := false

		# Test against polygon A
		if not poly_a_global.size()==0:
			if _port_intersects_polygon(port_pos_global, port_poly_global, poly_a_global):
				applicable_ports.append(port)
				continue

		# Test against polygon B
		if not poly_b_global.size()==0:
			if _port_intersects_polygon(port_pos_global, port_poly_global, poly_b_global):
				applicable_ports.append(port)
				continue

# --- Helpers --------------------------------------------------------------

# Return polygon node's points in global coordinates (empty array if polygon has no points)
func _polygon_global_points(poly_node: Polygon2D) -> Array:
	var out := []
	if poly_node == null:
		return out
	var pts = poly_node.polygon
	if pts == null:
		return out
	for p in pts:
		out.append(poly_node.to_global(p))
	return out

# Build a polygon (array of Vector2) representing the port's collision shape in global coords.
# Supports CollisionPolygon2D, CollisionShape2D with ConvexPolygonShape2D, RectangleShape2D, CircleShape2D (approximated).
func _port_collision_global(port: Area2D) -> Array:
	var out := []
	# Search for CollisionPolygon2D child
	for child in port.get_children():
		if child is CollisionPolygon2D:
			var local_pts = child.polygon
			for lp in local_pts:
				out.append(child.to_global(lp))
			if out.size() > 0:
				return out
	# Search for CollisionShape2D child and handle common shapes
	for child in port.get_children():
		if child is CollisionShape2D:
			var shape = child.shape
			if shape == null:
				continue
			# Convex/Concave polygon shapes
			if shape is ConvexPolygonShape2D:
				var local_pts = shape.points
				for lp in local_pts:
					out.append(child.to_global(lp))
				if out.size() > 0:
					return out
			# Rectangle: approximate by 4 corners
			if shape is RectangleShape2D:
				var ext = shape.extents
				var corners = [
					Vector2(-ext.x, -ext.y),
					Vector2(ext.x, -ext.y),
					Vector2(ext.x, ext.y),
					Vector2(-ext.x, ext.y)
				]
				for c in corners:
					out.append(child.to_global(c))
				return out
			# Circle: approximate with N points
			if shape is CircleShape2D:
				var r = shape.radius
				var steps = 12
				for i in range(steps):
					var a = TAU * float(i) / float(steps)
					var p = Vector2(cos(a), sin(a)) * r
					out.append(child.to_global(p))
				return out
	# If no collision children found, fallback to a small box around the Area2D position
	var fallback_size = 8.0
	var pos = port.global_position if "global_position" in port else port.get_global_transform().origin
	out.append(pos + Vector2(-fallback_size, -fallback_size))
	out.append(pos + Vector2(fallback_size, -fallback_size))
	out.append(pos + Vector2(fallback_size, fallback_size))
	out.append(pos + Vector2(-fallback_size, fallback_size))
	return out

# Returns true if the port (represented by its position and collision polygon global points)
# intersects or is inside the polygon (polygon_global is array of Vector2 in global coords)
func _port_intersects_polygon(port_pos_global: Vector2, port_poly_global: Array, polygon_global: Array) -> bool:
	# Quick containment test: port position inside polygon
	if polygon_global.size() >= 3:
		if Geometry2D.is_point_in_polygon(port_pos_global, polygon_global):
			return true

	# If any vertex of the port collision polygon is inside the polygon, it's partly inside
	for v in port_poly_global:
		if Geometry2D.is_point_in_polygon(v, polygon_global):
			return true

	# If any vertex of the polygon is inside the port collision polygon, it's partly inside
	if port_poly_global.size() >= 3:
		for v in polygon_global:
			if Geometry2D.is_point_in_polygon(v, port_poly_global):
				return true
	# No intersection found
	return false
