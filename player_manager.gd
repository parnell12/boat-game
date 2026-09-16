extends battle_admiral

signal New_Ship_Selected(RigidBody2D)
var selectedShips = []
var selectedPlanes= []
var clickableEnemies = [] #list of enemy ships on screen but also enemy contacts (i.e.

# Config for giving a path
var sample_spacing: float = 32.0        # px between raw samples while dragging
var chaikin_iters: int = 3             # smoothing iterations (0 = no smoothing)
var path_spacing: float = 24.0         # px desired spacing between output waypoints
var min_drag_distance: float = 8.0     # ignore tiny drags
var min_turn_radius: float = 100.0     # adjust to taste

#controls 
@export var group_select_Node:PackedScene
@export var followEscortButton: PackedScene
var right_dragging := false
var rc_drag_start := Vector2.ZERO
var rc_path: Array = []
@onready var preview_line: Line2D = $LinePreview
var selectingShips: bool = true:
	set(value):
		selectingShips = value
		if !value:
			selectedShips = []
var selectingPlanes:bool = true:
	set(value):
		selectingPlanes = value
		if !value:
			selectedPlanes = []
			
var left_drag_start : Vector2
var left_drag_end : Vector2
var left_dragging : bool = false

var camera
# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	#super()
	preview_line.visible = false
	preview_line.clear_points()

func setup(ships):
	super(ships)
	for ship in BattleManager.ships:
		if ship.team == team:
			friendlyShips.append(ship)
		else:
			enemyShips.append(ship)
		ship.rightClicked.connect(shipRightClicked)
	for ship in friendlyShips:
		ship.Ship_Selected.connect(_on_new_selection)
	print("looking for camera")
	camera = get_viewport().get_camera_2d()

func on_plane_destroyed(p):
	print("player called")
	if p in selectedPlanes:
		selectedPlanes.erase(p)
	super(p)
	
func _on_new_ship_spotted(ship, spottingShip:Ship, detectionType):
	if ship.team == team:
		return
	super(ship, spottingShip, detectionType)
	if!detectedShips[ship].visible:
		detectedShips[ship].visible = true

func _on_spotted_ship_left(ship, spottingShip:Ship, detectionType):
	if ship.team == team:
		return
	super(ship, spottingShip, detectionType)
		
func shipRightClicked(ship):
	if ship.team == team:
		var button = followEscortButton.instantiate()
		ship.add_child(button)
		button.position = get_viewport().get_canvas_transform()*(ship.global_position)
		#open up a menu centred on the ship for as long the right mouse is held
		#when the mouse is released, check which 
	else:
		for selectedShip in selectedShips:
			selectedShip.attackTarget = ship

func _unhandled_input(event):
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				_start_right_drag(get_global_mouse_position())
			else:
				_end_right_drag(get_global_mouse_position())
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				for ship in friendlyShips:
					if ship.has_mouse:
						print(ship, " clicked")
						return
				left_drag_start = camera.get_global_mouse_position()
				left_drag_end = left_drag_start
				left_dragging = true
			else:
				left_dragging = false
				if left_drag_start.is_equal_approx(left_drag_end):
					while selectedShips.size()>0:
						selectedShips[0].selected = false
					while selectedPlanes.size()>0:
						selectedPlanes[0].selected = false
				else:
					_select_ships_in_box()
					_select_planes_in_box()

	if event is InputEventMouseMotion and left_dragging:
		left_drag_end = camera.get_global_mouse_position()
		queue_redraw()

func _draw():
	if left_dragging:
		var rect = Rect2(left_drag_start, left_drag_end - left_drag_start)
		draw_rect(rect, Color(0, 0.5, 1, 0.3), true) # filled
		draw_rect(rect, Color(0, 0.5, 1, 1), false) # outline

func _select_ships_in_box():
	var rect = Rect2(left_drag_start, left_drag_end - left_drag_start).abs() 
	var ships_in_rect = []
	for ship in friendlyShips: # add your ships to a group
		var pos = ship.global_position
		if rect.has_point(pos):
			ship.selected = true
			ships_in_rect.append(ship)
		else:
			if !Input.is_action_pressed("Shift"):
				ship.selected = false
	if(ships_in_rect.size()>1):
		var groupNode = group_select_Node.instantiate()
		groupNode.allShips = friendlyShips
		groupNode.myShips = ships_in_rect
		add_child(groupNode)
		print("new group")
		
			
func _select_planes_in_box():
	var rect = Rect2(left_drag_start, left_drag_end - left_drag_start).abs() 
	for friendPlane in friendlyPlanes:
		var pos = friendPlane.global_position
		if rect.has_point(pos):
			friendPlane.selected = true
		else:
			if !Input.is_action_pressed("Shift"):
				friendPlane.selected = false
					
func _start_right_drag(pos: Vector2) -> void:
	right_dragging = true
	rc_drag_start = pos
	rc_path.clear()
	rc_path.append(pos)
	preview_line.visible = true
	preview_line.clear_points()
	preview_line.add_point(pos)

func _update_right_drag(pos: Vector2) -> void:
	var last = rc_path[rc_path.size() - 1]
	if pos.distance_to(last) >= sample_spacing:
		rc_path.append(pos)
		_update_preview()

func _end_right_drag(pos: Vector2) -> void:
	right_dragging = false
	preview_line.visible = false
	# treat small drags as point command
	if pos.distance_to(rc_drag_start) < min_drag_distance:
		# click instead of drag: assign as point command
		handle_right_click(pos)
		rc_path.clear()
		return

	# finalize with end point appended (if not already)
	if rc_path.size() ==0 or rc_path[rc_path.size() - 1] != pos:
		rc_path.append(pos)

	# Smooth and resample path
	var cleaned = _remove_collinear(rc_path, 1.0)
	var smoothed = _chaikin_subdivide(cleaned, chaikin_iters)
	var resampled = _resample_polyline(smoothed, path_spacing)
	# final safety: ensure we have at least 2 points
	if resampled.size() == 1:
		# fallback to assigning a single point
		assign_move_point(selectedShips, resampled[0])
	else:
		assign_move_path(selectedShips, resampled)

	rc_path.clear()
	preview_line.clear_points()

func handle_right_click(position):
	assign_move_point(selectedShips, position)

func _update_preview() -> void:
	# show smoothed preview while dragging for responsiveness
	var cleaned = _remove_collinear(rc_path, 1.0)
	var constrained = _apply_turn_radius(cleaned)
	var smoothed = _chaikin_subdivide(constrained, clamp(chaikin_iters, 0, 4))
	var resampled = _resample_polyline(smoothed, path_spacing)
	_set_preview_points(resampled)

func _set_preview_points(points: Array) -> void:
	preview_line.clear_points()
	for p in points:
		preview_line.add_point(p)
# Removes near-collinear points to reduce noise
func _remove_collinear(points: Array, angle_threshold_deg: float = 1.0) -> Array:
	if points.size() <= 2:
		return points.duplicate()
	var out := [points[0]]
	for i in range(1, points.size() - 1):
		var a = out[out.size() - 1]
		var b = points[i]
		var c = points[i + 1]
		var ab = (b - a).normalized()
		var bc = (c - b).normalized()
		var angle = abs(rad_to_deg(acos(clamp(ab.dot(bc), -1.0, 1.0))))
		if angle > angle_threshold_deg:
			out.append(b)
	out.append(points[points.size() - 1])
	return out

# Chaikin subdivision: simple corner-cutting smoothing
func _chaikin_subdivide(points: Array, iterations: int) -> Array:
	var pts = points.duplicate()
	for it in range(iterations):
		if pts.size() < 2:
			break
		var next_pts := []
		next_pts.append(pts[0]) # keep endpoints (optional; you can remove to get closed smoother)
		for i in range(pts.size() - 1):
			var p0 = pts[i]
			var p1 = pts[i + 1]
			var q = p0.lerp(p1, 0.25)
			var r = p0.lerp(p1, 0.75)
			next_pts.append(q)
			next_pts.append(r)
		next_pts.append(pts[pts.size() - 1])
		pts = next_pts
	return pts

# Resample polyline to regular spacing (returns list of Vector2)
func _resample_polyline(points: Array, spacing: float) -> Array:
	var out := []
	if points.size()==0:
		return out
	if points.size() == 1:
		out.append(points[0])
		return out

	# compute cumulative lengths
	var seg_lengths := []
	var total_len := 0.0
	for i in range(points.size() - 1):
		var l = points[i].distance_to(points[i + 1])
		seg_lengths.append(l)
		total_len += l
	if total_len <= 0.0:
		out.append(points[0])
		return out

	var num_samples = int(max(1, floor(total_len / spacing)))
	var cur_seg := 0

	out.append(points[0])
	for s in range(1, num_samples):
		var target_d = float(s) * spacing
		# advance to segment containing target_d
		var acc = 0.0
		cur_seg = 0
		while cur_seg < seg_lengths.size() and acc + seg_lengths[cur_seg] < target_d:
			acc += seg_lengths[cur_seg]
			cur_seg += 1
		if cur_seg >= seg_lengths.size():
			out.append(points[points.size() - 1])
			continue
		var seg_t = (target_d - acc) / seg_lengths[cur_seg]
		var p = points[cur_seg].lerp(points[cur_seg + 1], seg_t)
		out.append(p)
	out.append(points[points.size() - 1])
	return out

func _apply_turn_radius(path: Array) -> Array:
	var constrained = []
	constrained.append(path[0])
	for i in range(1, path.size() - 1):
		var prev = path[i - 1]
		var curr = path[i]
		var next = path[i + 1]

		var v1 = (curr - prev).normalized()
		var v2 = (next - curr).normalized()
		var angle = v1.angle_to(v2)

		# If angle is too sharp, insert an arc
		if abs(angle) > deg_to_rad(10):  # threshold for smoothing
			var arc_points = _arc_between(prev, curr, next, min_turn_radius)
			for p in arc_points:
				constrained.append(p)
		else:
			constrained.append(curr)

	constrained.append(path[path.size() - 1])
	return constrained

func _arc_between(p1: Vector2, p2: Vector2, p3: Vector2, radius: float) -> Array:
	var arc_points = []
	# Direction vectors
	var v1 = (p2 - p1).normalized()
	var v2 = (p3 - p2).normalized()

	# Bisector for arc center
	var bisector = (v1 + v2).normalized()
	if bisector == Vector2.ZERO:
		return [p2]  # straight line fallback

	# Find arc center offset
	var offset = bisector.rotated(PI/2) * radius
	var center = p2 + offset

	# Compute arc angles
	var start_angle = (p2 - center).angle()
	var end_angle = (p3 - center).angle()

	# Sweep arc
	var steps = 10
	for i in range(steps + 1):
		var t = float(i) / steps
		var theta = lerp_angle(start_angle, end_angle, t)
		arc_points.append(center + Vector2(cos(theta), sin(theta)) * radius)

	return arc_points

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	super(delta)
	if right_dragging:
		_update_right_drag(get_global_mouse_position())
	queue_redraw()


func _on_new_selection(ship :RigidBody2D, selected: bool):
	#ship has activated itself
	#emit a signal to tell anyone who wants to know that a new ship is selected
	print(ship, selected)
	if selected:
		selectedShips.append(ship)
	else:
		selectedShips.erase(ship)
	New_Ship_Selected.emit(selectedShips)
		
func on_plane_selected(plane_node, selected):
	if selected:
		selectedPlanes.append(plane_node)
	else:
		selectedPlanes.erase(plane_node)
		
func _on_planes_toggled(toggled_on: bool) -> void:
	selectingPlanes = toggled_on
	if !toggled_on:
		while selectedPlanes.size()>0:
			selectedPlanes[0].selected = false

func _on_ships_toggled(toggled_on: bool) -> void:
	selectingShips = toggled_on
	if !toggled_on:
		while selectedShips.size()>0:
			selectedShips[0].selected = false
