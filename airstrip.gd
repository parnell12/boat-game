extends Node2D

@export var ScoutPlane: PackedScene
@export var timeBetweenSorties: float = 10.0 # seconds
@export var Paths: Array[Path2D] = [] # multiple paths in order
@export var ControllingTeam: int = 0
@export var detectionManager: Node
@export var radius := 500.0
@export var color := Color(1, 0, 0, 0.2)
@export var max_patrol_range: float = 750.0  # px ( 300 miles ~> 250px)
var scheduled_patrols := []
var nextScoutPlane
var pending_constant_retries := []
var _timeAccumulator: float = 0.0
var _currentPathIndex: int = 0
@export var numPlanes: int = 3          # reserved for player-ordered patrols (ONCE/CONSTANT/DAILY)
@export var numAutoSortiePlanes: int = 2 # reserved for sendLocalPlane() auto-sorties

var _planesRemaining: int = 0        # patrol pool
var _autoPlanesRemaining: int = 0    # auto-sortie pool

@export var day_length_seconds: float = 60.0
 
signal patrol_order_finished(PatrolOrder)

func _ready() -> void:
	add_to_group("airstrips")
	# Initialize plane counts
	_planesRemaining = numPlanes
	_autoPlanesRemaining = numAutoSortiePlanes
	#spawn navigation minue
	var region := NavigationRegion2D.new()
	region.navigation_polygon = make_circle_polygon(500)
	region.navigation_layers = 1
	region.travel_cost = 5.0   # Higher = avoided unless necessary
	add_child(region)
	ThreatZoneManager.add_zone(global_position, radius, 0.3)
	_prespawn_plane()

func _prespawn_plane():
	nextScoutPlane = ScoutPlane.instantiate()
	return nextScoutPlane

func _process(delta: float) -> void:
	if _autoPlanesRemaining > 0:
		_timeAccumulator += delta
		if _timeAccumulator >= timeBetweenSorties:
			_timeAccumulator = 0.0
			sendLocalPlane()

	for s in scheduled_patrols:
		s.timer += delta
		if s.timer >= s.interval:
			if _planesRemaining <= 0:
				continue
			s.timer = 0.0
			# in _process, scheduled_patrols loop:
			var out_and_back = global_position.distance_to(s.order.zone_center) * 2.0
			var pts = build_random_loiter_path(global_position, s.order.zone_center, s.order.loiter_radius, max_patrol_range - out_and_back)
			_spawn_patrol_plane(s.order, pts)

	for i in range(pending_constant_retries.size() - 1, -1, -1):
		var o = pending_constant_retries[i]
		if o.is_cancelled:
			pending_constant_retries.remove_at(i)
			patrol_order_finished.emit(o)
			continue
		if _planesRemaining > 0:
			pending_constant_retries.remove_at(i)
			var pts = build_random_loiter_path(global_position, o.zone_center, o.loiter_radius, o.loiter_time, nextScoutPlane.speed)
			_spawn_patrol_plane(o, pts)

func sendLocalPlane() -> void:
	if _autoPlanesRemaining <= 0:
		return
	if Paths.is_empty():
		push_warning("Airstrip has no Paths assigned!")
		return

	var path: Path2D = Paths[_currentPathIndex]
	_currentPathIndex = (_currentPathIndex + 1) % Paths.size()

	var scout_plane = ScoutPlane.instantiate()
	scout_plane.position = path.position
	scout_plane.team = ControllingTeam

	var path_follow = PathFollow2D.new()
	path.add_child(path_follow)
	path_follow.add_child(scout_plane)
	scout_plane.position = Vector2.ZERO
	scout_plane.connect("_mission_complete", Callable(self, "_on_auto_plane_exited"))
	_autoPlanesRemaining -= 1
	
func _draw():
	draw_circle(Vector2.ZERO, radius, color)
	draw_circle(Vector2.ZERO, radius, Color(1,0,0,0.5), 3.0)

func make_circle_polygon(circle_radius: float, segments := 32) -> NavigationPolygon:
	var poly := NavigationPolygon.new()
	var pts := PackedVector2Array()
	for i in segments:
		var ang = TAU * i / segments
		pts.append(Vector2(cos(ang), sin(ang)) * circle_radius)
	poly.add_outline(pts)
	poly.make_polygons_from_outlines()
	return poly
	
func request_patrol(order) -> bool:
	var out_and_back = global_position.distance_to(order.zone_center) * 2.0
	var loiter_budget = max_patrol_range - out_and_back
	if loiter_budget <= 0.0:
		_notify_player("Zone out of range")
		return false

	var candidate_points = build_random_loiter_path(global_position, order.zone_center, order.loiter_radius, loiter_budget)
	match order.frequency:
		PatrolOrder.Frequency.ONCE, PatrolOrder.Frequency.CONSTANT:
			_spawn_patrol_plane(order, candidate_points)
		PatrolOrder.Frequency.DAILY:
			scheduled_patrols.append({"order": order, "timer": 0.0, "interval": day_length_seconds})
	return true

func cancel_patrol(order) -> void:
	print("cancel called, order.frequency = ", order.frequency, " scheduled_patrols.size() = ", scheduled_patrols.size())
	order.is_cancelled = true
	for i in range(scheduled_patrols.size() - 1, -1, -1):
		print(order ," " , scheduled_patrols[i].order)
		if scheduled_patrols[i].order == order:
			scheduled_patrols.remove_at(i)
			return

func build_random_loiter_path(
		start: Vector2,
		center: Vector2,
		loiter_radius: float,
		loiter_distance: float,   # <-- was loiter_time; now a straight-line budget in px
		turn_variance: float = 0.6,
		step_distance: float = 80.0
	) -> Array:

	var pts: Array = []
	pts.append(start)
	pts.append(center)

	var pos := center + Vector2(loiter_radius, 0)
	pts.append(pos)

	var accumulated := 0.0
	var dir := (pos - center).normalized().rotated(PI/2)

	while accumulated < loiter_distance:
		var random_turn := randf_range(-PI * turn_variance, PI * turn_variance)
		var desired_dir := dir.rotated(random_turn)

		var radial_vec := (pos - center)
		var dist := radial_vec.length()
		var radial_error := dist - loiter_radius
		var radial_correction := -radial_vec.normalized() * (radial_error * 0.05)

		desired_dir = (desired_dir + radial_correction).normalized()

		var next_pos := pos + desired_dir * step_distance
		pts.append(next_pos)

		accumulated += step_distance
		pos = next_pos
		dir = desired_dir

	pts.append(start)
	return pts
# Sum straight-line distances between consecutive points
func _sum_point_list_length(points: Array) -> float:
	var total = 0.0
	for i in range(points.size() - 1):
		total += points[i].distance_to(points[i + 1])
	return total

# Instantiate Path2D + PathFollow2D + ScoutPlane and wire them up
func _spawn_patrol_plane(order, point_list: Array) -> void:
	if _planesRemaining <= 0:
		_notify_player("No planes available")
		return

	# Create Path2D and Curve2D
	var path_node := Path2D.new()
	var curve := Curve2D.new()
	for i in range(point_list.size()):
		curve.add_point(to_local(point_list[i]))
	path_node.curve = curve
	add_child(path_node)  # keep path in scene so PathFollow2D can reference it

	# Create PathFollow2D
	var pf := PathFollow2D.new()
	path_node.add_child(pf)
	pf.loop = false
	pf.progress_ratio = 0.0

	# Instance the scout plane scene (use your exported PackedScene)
	var scout_plane = nextScoutPlane
	_prespawn_plane()
	# set properties expected by your plane
	scout_plane.detection_manager = detectionManager
	scout_plane.team = ControllingTeam
	# reset internal flags if needed (in case you reuse a pooled plane)
	if scout_plane.has_method("_reset_for_new_mission"):
		scout_plane._reset_for_new_mission()
	else:
		# best-effort: ensure _finished is false if accessible
		if scout_plane.has_variable("_finished"):
			scout_plane._finished = false

	print("plane sent")
	# Parent plane under PathFollow2D
	pf.add_child(scout_plane)
	scout_plane.position = Vector2.ZERO
	scout_plane.mission = true

	# Optionally set PathFollow2D starting progress so plane starts at path beginning
	pf.progress = 0.0

	# Decrement plane pool and optionally track active sortie
	_planesRemaining -= 1

	# Clean up path node after plane finishes (plane currently queue_frees itself)
	# We'll connect to plane's "tree_exited" to remove the path when plane leaves
	scout_plane.connect("_mission_complete", Callable(self, "_on_plane_exited").bind(order))
	

# Called when a plane leaves the scene; remove the temporary path and restore plane count
func _on_auto_plane_exited(plane_node: Node) -> void:
	if is_instance_valid(plane_node.get_parent()):
		plane_node.get_parent().queue_free()
	_autoPlanesRemaining = clamp(_autoPlanesRemaining + 1, 0, numAutoSortiePlanes)

func _on_plane_exited(plane_node: Node, order = null) -> void:
	if is_instance_valid(plane_node.get_parent()):
		plane_node.get_parent().queue_free()
	_planesRemaining = clamp(_planesRemaining + 1, 0, numPlanes)

	if order == null:
		return

	match order.frequency:
		PatrolOrder.Frequency.ONCE:
			patrol_order_finished.emit(order)
		PatrolOrder.Frequency.CONSTANT:
			if order.is_cancelled:
				patrol_order_finished.emit(order)
				return
			# in _on_plane_exited, CONSTANT branch:
			var out_and_back = global_position.distance_to(order.zone_center) * 2.0
			var pts = build_random_loiter_path(global_position, order.zone_center, order.loiter_radius, max_patrol_range - out_and_back)
			if _planesRemaining <= 0:
				pending_constant_retries.append(order)
			else:
				_spawn_patrol_plane(order, pts)
		PatrolOrder.Frequency.DAILY:
			pass
# Simple player notification hook
func _notify_player(text: String) -> void:
	# wire this to your UI notification system
	print(text)
