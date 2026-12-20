extends CanvasItem

@export var flagTemplate: PackedScene

var flagPositions: Array
var flags := {}            # key: ship NodePath, value: Control (flag) or null
var camera: Camera2D
var lines: Array = []      # each item: [Vector2, Vector2]
var player_team = 1

# Config
const CLUSTER_RADIUS: float = 500.0
const DEFAULT_FLAG_SIZE := Vector2(48, 24)
const PLACEMENT_INTERVAL := 0.05    # 20 Hz cadence for heavy work
const HASH_CELL_SIZE := 192.0
const EDGE_ATTEMPTS := 24
const EDGE_PADDING := 4.0
const bias_hysteresis_px := 6.0

# Pools
var flag_pool: Array[Control] = []
var group_flag_pool: Array[Control] = []

# Per-frame caches
var ship_data := {}          # NodePath -> {node, origin:Vector2, selected:bool, team:int, sprite_aabb:Rect2}
var visible_flag_rects := [] # Array of {ctrl:Control, rect:Rect2}
var ship_hash := {}          # Vector2i -> Array[NodePath] (ships' AABB bins)
var flag_hash := {}          # Vector2i -> Array[Control] (visible flags' rect bins)
var last_flag_bias := {}
# Cadence
var _accum := 0.0

func setup(ships: Array) -> void:
	camera = get_viewport().get_camera_2d()
	flagPositions = [
		Vector2( 20, -20),
		Vector2( 20,  20),
		Vector2(-20, -20),
		Vector2(-20,  20)
	]
	for ship in ships:
		flags[ship.get_path()] = null

func _process(delta: float) -> void:
	_accum += delta

	if camera == null:
		return

	# Draw only; heavy placement on cadence
	if _accum < PLACEMENT_INTERVAL:
		queue_redraw()
		return
	lines.clear()

	_accum = 0.0

	# 1) Build per-frame ship cache
	var vp_rect := PlayableArea.playable_rect
	var shownShips: Array = []
	var offScreenShips: Array = []
	var selectedShips: Array = []
	ship_data.clear()

	for ship_path in flags.keys():
		var ship_node := get_node_or_null(ship_path)

		if ship_node == null:
			if flags.has(ship_path):
					_release_flag(flags[ship_path])
			continue
		if ship_node.visible == false:
			if flags.has(ship_path):
					_release_flag(flags[ship_path])
			continue
		var origin: Vector2 = ship_node.get_global_transform_with_canvas().origin
		var sel: bool = ship_node.selected
		var team: int = ship_node.team

		# Sprite AABB in canvas space
		var sprite_aabb: Rect2 = Rect2()
		var sprite := ship_node.get_node_or_null("MainSprite") as Sprite2D
		if sprite and sprite.texture:
			var tex_size: Vector2 = sprite.texture.get_size()
			var half_s: Vector2 = tex_size * 0.5
			var local_corners = [
				Vector2(-half_s.x, -half_s.y),
				Vector2( half_s.x, -half_s.y),
				Vector2( half_s.x,  half_s.y),
				Vector2(-half_s.x,  half_s.y)
			]
			var xform: Transform2D = sprite.get_global_transform_with_canvas()
			var aabb := Rect2(xform * local_corners[0], Vector2.ZERO)
			for i in range(1,4):
				aabb = aabb.expand(xform * local_corners[i])
			sprite_aabb = aabb

		ship_data[ship_path] = {
			"node": ship_node,
			"origin": origin,
			"selected": sel,
			"team": team,
			"sprite_aabb": sprite_aabb,
		}

		if sel and team == player_team and vp_rect.has_point(origin):
			selectedShips.append(ship_path)
		elif vp_rect.has_point(origin): shownShips.append(ship_path)
		else: offScreenShips.append(ship_path)

	if selectedShips.size() == 1:
		shownShips.append(selectedShips[0])
		selectedShips = []

	# 2) Spatial hash for ships and current visible flags
	_build_ship_hash(shownShips)
	_build_flag_hash()

	# 3) Handle selected group flag
	_handle_selected_group(selectedShips)

	# 4) Cull everything at high zoom
	if camera.zoom.x > 0.5:
		_release_all_flags()
		queue_redraw()
		return

	# 5) Sort shown ships by y for stable placement
	if shownShips.size() > 1:
		shownShips.sort_custom(func(a, b):
			return ship_data[a].origin.y < ship_data[b].origin.y
		)

	# 6) Try placing individual flags
	var nonPlacedShips: Array = []
	var pending_connectors: Array = []  # { "flag": Control, "size": Vector2, "target": Vector2 }
	var pending_flag_rects: Array = []
	
	for ship_path in shownShips:
		var ship_node = ship_data[ship_path].node
		if ship_node == null:
			continue

		var existing_flag = flags[ship_path]
		# If existing is a group flag, try to break it if all members can place
		if existing_flag != null and existing_flag.has_meta("members"):
			var member_paths := existing_flag.get_meta("members") as Array
			var flag_size := _flag_size(existing_flag)

			# Tentative reservation list: entries are {"rect": Rect2, "ctrl": Control}
			var tentative_reservations := []
			var all_can_place := true

			for member_path in member_paths:
				var md = ship_data.get(member_path, null)
				if md == null:
					all_can_place = false
					break

				var member_can_place := false
				var chosen_rect := Rect2()

				# Try each bias and check against:
				#  - shownShips (ships)
				#  - pending_flag_rects (existing pending)
				#  - tentative_reservations (already reserved for other members)
				for bias in flagPositions:
					var desired_top_left := _desired_top_left(md.origin + bias, flag_size, bias)
					var panel_center := desired_top_left + flag_size * 0.5
					var candidate_rect := Rect2(desired_top_left, flag_size)

					# Build a combined pending list view: existing pending entries plus tentative ones
					# Note: pending_flag_rects may contain dicts {"rect","ctrl"} after earlier fixes;
					# we pass it through unchanged and also pass the candidate_rect as exclude_rect
					var combined_pending := pending_flag_rects.duplicate()
					# Add tentative reservations' rects to the combined pending list for collision checks
					for t in tentative_reservations:
						combined_pending.append(t.rect)

					# Exclude the existing_flag itself so the group flag doesn't self-collide
					if _panel_covers_no_nodes_hash(panel_center, flag_size, shownShips, member_path, combined_pending, existing_flag, candidate_rect):
						member_can_place = true
						chosen_rect = candidate_rect
						break

				if not member_can_place:
					all_can_place = false
					break
				else:
					# Reserve this rect tentatively (associate with a null ctrl for now)
					tentative_reservations.append({"rect": chosen_rect, "ctrl": null})

			if all_can_place:
				# Commit: release the group flag and clear mappings, then create individual flags
				_release_flag(existing_flag)
				for member_path in member_paths:
					flags[member_path] = null

				# fall-through to let the normal placement code create and position individual flags
			else:
				# Keep group flag; reposition at centroid
				var centroid := _centroid(member_paths)
				var placed := false
				for bias in flagPositions:
					var desired_top_left := _desired_top_left(centroid + bias, flag_size, bias)
					var panel_center := desired_top_left + flag_size * 0.5
					var candidate_rect := Rect2(desired_top_left, flag_size)
					if _panel_covers_no_nodes_hash(panel_center, flag_size, shownShips, null, pending_flag_rects, existing_flag,candidate_rect):
						existing_flag.position = desired_top_left
						existing_flag.visible = true
						_add_group_connector(existing_flag, flag_size, centroid)
						placed = true
						break
				if not placed:
					existing_flag.visible = false
				continue

		var flag: Control = flags[ship_path]
		if flag == null:
			flag = _get_flag(false)
			flag.setup(ship_node, ship_data[ship_path].team == 1)
			flags[ship_path] = flag
			flag.visible = false
			flag.selected = ship_data[ship_path].selected
			
			var ship_center = ship_data[ship_path].origin
			var child0 :=  flag.get_child(0) if (flag.get_child_count() > 0) else null
			if child0 and child0 is Control:
				var s = child0.size * flag.scale.x * child0.scale.x
				flag.set_meta("size_px", s)
				flag.position = ship_center - (s * 0.5)
			else:
				flag.position = ship_center
				
			_connect_flag(flag, ship_node, [])
			# store ship_path for gui handler convenience
			flag.set_meta("ship_path", ship_node.get_path())

		var flag_size := _flag_size(flag)
		var ship_canvas_origin = ship_data[ship_path].origin

		var placed := false
		for bias in flagPositions:
			var desired_top_left := _desired_top_left(ship_canvas_origin + bias, flag_size, bias)
			var panel_center := desired_top_left + flag_size * 0.5
			var candidate_rect := Rect2(desired_top_left, flag_size)
			if _panel_covers_no_nodes_hash(panel_center, flag_size, shownShips, ship_path,pending_flag_rects,existing_flag,candidate_rect):
				flag.position = desired_top_left
				flag.visible = true
				pending_connectors.append({
					"flag": flag,
					"size": flag_size,
					"target": ship_canvas_origin
				})
				pending_flag_rects.append(Rect2(desired_top_left, flag_size))
				if flag.has_meta("members"):
					flag.set_meta("members", null)
				placed = true
				break
		if not placed:
			nonPlacedShips.append(ship_path)

	# 7) Clear flags of non-placed ships (but don’t double-free shared)
	# 1) collect controls that were assigned to non-placed ships
	var non_placed_to_release := {}
	for ship in nonPlacedShips:
		var ctrl = flags.get(ship, null)
		if ctrl != null:
			non_placed_to_release[ctrl] = true
		# clear the mapping now that we've recorded the ctrl
		flags[ship] = null

	# 2) release only those controls that are not shared by any remaining mapping
	for ctrl in non_placed_to_release.keys():
		if not _flag_is_shared(ctrl):
			_release_flag(ctrl)


	# 8) If any couldn’t place individually, cluster and place group flags
	if nonPlacedShips.size() > 0:
		var clusters := _cluster_ships_hash(shownShips, true)
		var to_release := {}
		for cluster in clusters:
			for p in cluster:
				var ctrl = flags.get(p)
				if ctrl:
					to_release[ctrl] = true

		for ctrl in to_release.keys():
		# clear all ship->ctrl mappings that reference ctrl
			for k in flags.keys():
				if flags[k] == ctrl:
					flags[k] = null
			_release_flag(ctrl)
		pending_flag_rects = []
		for entry in visible_flag_rects:
			# visible_flag_rects holds { "ctrl": Control, "rect": Rect2 }
			if entry.has("rect"):
				pending_flag_rects.append(entry["rect"])
		
		for cluster in clusters:
			if cluster.size() == 0:
				continue
			var centroid := _centroid(cluster)
			var group_flag := _get_flag(true)
			group_flag.set_meta("members", cluster.duplicate())
			group_flag.setup_group(cluster.map(func(p): return ship_data[p].node), ship_data[cluster[0]].team == 1, true)
			group_flag.set_meta("centroid", centroid)
			var gf_size := _flag_size(group_flag)

			var placed := false
			for bias in flagPositions:
				var desired_top_left := _desired_top_left(centroid + bias, gf_size, bias)
				var panel_center := desired_top_left + gf_size * 0.5
				var candidate_rect := Rect2(desired_top_left, gf_size)
				if _panel_covers_no_nodes_hash(panel_center, gf_size, shownShips, null,pending_flag_rects,group_flag,candidate_rect):
					group_flag.position = desired_top_left
					group_flag.visible = true
					_add_group_connector(group_flag, gf_size, centroid)
					placed = true
					pending_flag_rects.append(Rect2(desired_top_left, gf_size))
					break
			if placed:
				var member_nodes = []
				for p in cluster:
					var n = ship_data[p].node
					member_nodes.append(n)
					flags[p] = group_flag
				_connect_flag(group_flag, null, member_nodes)
			else:
				_release_flag(group_flag)

	# 9) Off-screen clusters along edges
	if offScreenShips.size() > 0:
		_build_ship_hash(offScreenShips)  
		var clusters := _cluster_ships_hash(offScreenShips, false)
 
		var to_release := {}
		var valid_flags = []
		for cluster in clusters:
			var cluster_flag = flags.get(cluster[0], null)
			var valid_flag = true
			for p in cluster:
				var ctrl = flags.get(p, null)
				if ctrl:
					if ctrl != cluster_flag:
						to_release[cluster_flag] = null
						valid_flag = false
						if ctrl != null:
							to_release[ctrl] = null
			if valid_flag:
				valid_flags.append(cluster_flag)
		for ctrl in to_release.keys():
			# clear all mappings referencing ctrl
			for k in flags.keys():
				if flags[k] == ctrl:
					flags[k] = null
				# release
			_release_flag(ctrl)
		var offscreen_ctrls := {}
		for p in offScreenShips:
			var c = flags.get(p, null)
			if c != null:
				offscreen_ctrls[c] = true

		pending_flag_rects = []
		for entry in visible_flag_rects:
			if not offscreen_ctrls.has(entry["ctrl"]):
				pending_flag_rects.append(entry["rect"])
		clusters.sort()
		for cluster in clusters:
			if cluster.size() == 0:
				continue 
			var group_flag
			if flags[cluster[0]] == null:
				group_flag = _get_flag(true)
				group_flag.set_meta("members", cluster.duplicate())
				group_flag.setup_group(cluster.map(func(p): return ship_data[p].node), ship_data[cluster[0]].team == 1, false)
			else:
				group_flag = flags[cluster[0]]
			var centroid := _centroid(cluster)
			group_flag.set_meta("centroid", centroid)
			var gf_size := _flag_size(group_flag)

			var vp := PlayableArea.playable_rect
			var vp_min := vp.position
			var vp_max := vp.position + vp.size
			var closest := Vector2(clamp(centroid.x, vp_min.x, vp_max.x), clamp(centroid.y, vp_min.y, vp_max.y))

			var d_left = abs(centroid.x - vp_min.x)
			var d_right = abs(vp_max.x - centroid.x)
			var d_top = abs(centroid.y - vp_min.y)
			var d_bottom = abs(vp_max.y - centroid.y)

			var edge := "left"
			var min_d = d_left
			if d_right < min_d: edge = "right"; min_d = d_right
			if d_top < min_d: edge = "top"; min_d = d_top
			if d_bottom < min_d: edge = "bottom"; min_d = d_bottom

			match edge:
				"left":
					closest.x = vp_min.x
				"right":
					closest.x = vp_max.x
				"top":
					closest.y = vp_min.y
				"bottom":
					closest.y = vp_max.y

			var desired_top_left := Vector2.ZERO
			match edge:
				"left":
					desired_top_left = Vector2(vp_min.x, closest.y - gf_size.y * 0.5)
				"right":
					desired_top_left = Vector2(vp_max.x - gf_size.x, closest.y - gf_size.y * 0.5)
				"top":
					desired_top_left = Vector2(closest.x - gf_size.x * 0.5, vp_min.y)
				"bottom":
					desired_top_left = Vector2(closest.x - gf_size.x * 0.5, vp_max.y - gf_size.y)

			if edge == "left" or edge == "right":
				desired_top_left.y = clamp(desired_top_left.y, vp_min.y, vp_max.y - gf_size.y)
			else:
				desired_top_left.x = clamp(desired_top_left.x, vp_min.x, vp_max.x - gf_size.x)

			var placed := false
			var step := (gf_size.y + EDGE_PADDING) if (edge == "left" or edge == "right") else (gf_size.x + EDGE_PADDING)
			var attempt_pos := desired_top_left
			for i in range(EDGE_ATTEMPTS):
				var dir =  1 if (i % 2 == 0) else -1
				var hops := int(i / 2)
				if edge == "left" or edge == "right":
					attempt_pos.y = clamp(desired_top_left.y + dir * hops * step, vp_min.y, vp_max.y - gf_size.y)
				else:
					attempt_pos.x = clamp(desired_top_left.x + dir * hops * step, vp_min.x, vp_max.x - gf_size.x)
				var attempt_rect := Rect2(attempt_pos, gf_size)


				if not _flag_overlaps_existing_hash_with_pending(attempt_rect,pending_flag_rects, group_flag, attempt_rect):
					group_flag.position = attempt_pos
					group_flag.visible = true
					placed = true
					pending_flag_rects.append(attempt_rect)
					break

			if placed:
				if flags[cluster[0]] != group_flag:
					var member_nodes = []
					for p in cluster:
						var n = ship_data[p].node
						member_nodes.append(n)
						flags[p] = group_flag
					_connect_flag(group_flag, null, member_nodes)
			else:
				_release_flag(group_flag)

	# 10) Draw connectors for placed individual flags
	for conn in pending_connectors:
		var flag = conn["flag"]
		var size = conn["size"]
		var target = conn["target"]
		if flag != null and is_instance_valid(flag) and flag.visible:
			_add_flag_ship_line(flag, size, target)

	queue_redraw()


# ---------------- selection/interactino and camera ----------------
func _connect_flag(flag: Control, ship_node: Node = null, member_nodes: Array = []) -> void:
	# First, ensure any previous connections are removed
	_disconnect_flag(flag)
	# GUI input: bind the flag into the callable and store it so we can disconnect later
	var gui_callable := Callable(self, "_on_flag_gui_input").bind(flag)
	if not flag.is_connected("gui_input", gui_callable):
		flag.connect("gui_input", gui_callable)
	flag.set_meta("gui_callable", gui_callable)

	# Single-ship connections
	if ship_node != null:
		var enter_c := Callable(ship_node, "_on_mouse_entered")
		var exit_c := Callable(ship_node, "_on_mouse_exited")
		if not flag.is_connected("mouse_entered", enter_c):
			flag.connect("mouse_entered", enter_c)
		if not flag.is_connected("mouse_exited", exit_c):
			flag.connect("mouse_exited", exit_c)


		flag.set_meta("connected_ship_path", ship_node.get_path())
		flag.set_meta("mouse_entered_callable", enter_c)
		flag.set_meta("mouse_exited_callable", exit_c)
		return

	# Group connections: connect each member node and store arrays of callables keyed by node path
	if member_nodes.size() > 0:
		var enter_map := {}
		var exit_map := {}
		for n in member_nodes:
			if n == null:
				continue
			var p = n.get_path()
			var ec := Callable(n, "_on_mouse_entered")
			var xc := Callable(n, "_on_mouse_exited")
			if not flag.is_connected("mouse_entered", ec):
				flag.connect("mouse_entered", ec)
			if not flag.is_connected("mouse_exited", xc):
				flag.connect("mouse_exited", xc)
			enter_map[p] = ec
			exit_map[p] = xc
		flag.set_meta("member_enter_callables", enter_map)
		flag.set_meta("member_exit_callables", exit_map)
		return
		
func _disconnect_flag(flag: Control) -> void:
	if flag == null or not is_instance_valid(flag):
		return

	# Disconnect gui_input if stored
	if flag.has_meta("gui_callable"):
		var g = flag.get_meta("gui_callable")
		if g != null and flag.is_connected("gui_input", g):
			flag.disconnect("gui_input", g)
		flag.set_meta("gui_callable", null)

	if flag.has_meta("mouse_entered_callable"):
		var ec = flag.get_meta("mouse_entered_callable")
		if ec != null and flag.is_connected("mouse_entered", ec):
			flag.disconnect("mouse_entered", ec)
			
	if flag.has_meta("mouse_exited_callable"):
		var ec = flag.get_meta("mouse_exited_callable")
		if ec != null and flag.is_connected("mouse_exited", ec):
			flag.disconnect("mouse_exited", ec)
		
	# Disconnect single-ship connections if present
	if flag.has_meta("connected_ship_path"):
		var prev_path = flag.get_meta("connected_ship_path")
		if prev_path != null:
			var prev_node = get_node_or_null(prev_path)
			if prev_node:
				if flag.has_meta("mouse_entered_callable"):
					var ec = flag.get_meta("mouse_entered_callable")
					if ec != null and prev_node.is_connected("mouse_entered", ec):
						prev_node.disconnect("mouse_entered", ec)
					flag.set_meta("mouse_entered_callable", null)
				if flag.has_meta("mouse_exited_callable"):
					var xc = flag.get_meta("mouse_exited_callable")
					if xc != null and prev_node.is_connected("mouse_exited", xc):
						prev_node.disconnect("mouse_exited", xc)
					flag.set_meta("mouse_exited_callable", null)
		flag.set_meta("connected_ship_path", null)

	# Disconnect group/member connections if present
	if flag.has_meta("member_enter_callables"):
		var enter_map = flag.get_meta("member_enter_callables")
		for path in enter_map.keys():
			var node = get_node_or_null(path)
			var ec = enter_map[path]
			if node and ec != null and node.is_connected("mouse_entered", ec):
				node.disconnect("mouse_entered", ec)
		flag.set_meta("member_enter_callables", null)

	if flag.has_meta("member_exit_callables"):
		var exit_map = flag.get_meta("member_exit_callables")
		for path in exit_map.keys():
			var node = get_node_or_null(path)
			var xc = exit_map[path]
			if node and xc != null and node.is_connected("mouse_exited", xc):
				node.disconnect("mouse_exited", xc)
		flag.set_meta("member_exit_callables", null)

	# Clear any ship-specific metadata
	if flag.has_meta("ship_path"):
		flag.set_meta("ship_path", null)


func _on_flag_gui_input(event: InputEvent, flag: Control) -> void:
	if not (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed):
		return

	# Double-click: jump camera to group centroid
	if event.double_click and flag and flag.has_meta("centroid"):
		var centroid: Vector2 = flag.get_meta("centroid")
		var cam := get_viewport().get_camera_2d()
		if cam:
			var centroid_world := cam.get_canvas_transform().affine_inverse() * centroid
			cam.position = centroid_world
		get_viewport().set_input_as_handled()
		return

	# Single-click: select ship (or group of ships) represented by this flag
	var additive: bool = event.shift_pressed
	var ships_to_select: Array[Ship] = []

	if flag.has_meta("members"):
		var member_paths: Array = flag.get_meta("members")
		for p in member_paths:
			var node := get_node_or_null(p)
			if node is Ship and node.team == player_team:
				ships_to_select.append(node)
	elif flag.has_meta("ship_path"):
		var node := get_node_or_null(flag.get_meta("ship_path"))
		if node is Ship and node.team == player_team:
			ships_to_select.append(node)

	if ships_to_select.is_empty():
		return

	# Clear existing selection unless Shift is held
	if not additive:
		for path in flags.keys():
			var s := get_node_or_null(path)
			if s is Ship and s.team == player_team and s.selected and not (s in ships_to_select):
				s.selected = false

	# Toggle on Shift-click, otherwise select
	for s in ships_to_select:
		s.selected = (not s.selected) if additive else true

	# Stop the click from leaking into the admiral's empty-water box select
	get_viewport().set_input_as_handled()


func _handle_selected_group(selectedShips: Array) -> void:
	if selectedShips.size() == 0:
		return
	var selectedFlag = flags[selectedShips[0]]
	var selected_flag_valid := selectedFlag != null
	for ship in selectedShips:
		if flags[ship] != selectedFlag or flags[ship] == null:
			selected_flag_valid = false
			break
	var centroid := _centroid(selectedShips)
	if selected_flag_valid and selectedFlag:
		if not selectedFlag.selected:
			selectedFlag.selected = true
		var gf_size := _flag_size(selectedFlag)
		var off: Vector2 = selectedFlag.get_meta("sel_offset", -gf_size)
		selectedFlag.position = centroid + off
		_add_group_connector(selectedFlag, gf_size, centroid)   # lines.clear() wipes it every cycle
	else:
		var to_release := {}
		for ship in selectedShips:
			if flags[ship]: to_release[flags[ship]] = true
		var inherit_offset = null
		for ctrl in to_release.keys():
			if inherit_offset == null and ctrl.visible:
				inherit_offset = ctrl.position - centroid
		for ctrl in to_release.keys():
			for k in flags.keys():
				if flags[k] == ctrl: flags[k] = null
				_release_flag(ctrl)
		var group_flag := _get_flag(true)
		group_flag.visible = false
		group_flag.set_meta("members", selectedShips.duplicate())
		group_flag.setup_group(selectedShips.map(func(path): return ship_data[path].node), ship_data[selectedShips[0]].team == 1, true)
		group_flag.set_meta("centroid", centroid)
		var gf_size := _flag_size(group_flag)
		var off: Vector2 = inherit_offset if inherit_offset != null else -gf_size
		group_flag.set_meta("sel_offset", off)
		group_flag.position = centroid + off
		group_flag.visible = true
		var member_nodes = []
		for p in selectedShips:
			var n = ship_data[p].node
			member_nodes.append(n)
			flags[p] = group_flag
		_connect_flag(group_flag, null, member_nodes)
		_add_group_connector(group_flag, gf_size, centroid)
		for p in selectedShips:
			flags[p] = group_flag


# ---------------- spatial hashing ----------------

func _hash_key(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / HASH_CELL_SIZE)), int(floor(p.y / HASH_CELL_SIZE)))


func _insert_rect(hash: Dictionary, rect: Rect2, id) -> void:
	var min_k := _hash_key(rect.position)
	var max_k := _hash_key(rect.position + rect.size)
	for y in range(min_k.y, max_k.y + 1):
		for x in range(min_k.x, max_k.x + 1):
			var k := Vector2i(x, y)
			if not hash.has(k):
				hash[k] = []
			hash[k].append(id)


func _build_ship_hash(visible_paths: Array) -> void:
	ship_hash.clear()
	for path in visible_paths:
		var sd = ship_data.get(path, null)
		if sd == null:
			continue
		var aabb: Rect2 = sd.sprite_aabb
		# If no sprite AABB, insert a small rect at origin to block overlap on the ship center
		var rect :=  aabb if (aabb.size != Vector2.ZERO) else Rect2(sd.origin - Vector2(2, 2), Vector2(4, 4))
		_insert_rect(ship_hash, rect, path)


func _build_flag_hash() -> void:
	flag_hash.clear()
	visible_flag_rects.clear()
	for ctrl in flags.values():
		if ctrl and is_instance_valid(ctrl) and ctrl.visible:
			var size := _flag_size(ctrl)
			var rect := Rect2(ctrl.get_global_position(), size)
			visible_flag_rects.append({"ctrl": ctrl, "rect": rect})
			_insert_rect(flag_hash, rect, ctrl)


func _nearby_ship_paths(rect: Rect2) -> Array:
	var ids := []
	var min_k := _hash_key(rect.position)
	var max_k := _hash_key(rect.position + rect.size)
	for y in range(min_k.y, max_k.y + 1):
		for x in range(min_k.x, max_k.x + 1):
			var k := Vector2i(x, y)
			if ship_hash.has(k):
				ids.append_array(ship_hash[k])
	return ids


func _nearby_flags(rect: Rect2) -> Array:
	var ids := []
	var min_k := _hash_key(rect.position)
	var max_k := _hash_key(rect.position + rect.size)
	for y in range(min_k.y, max_k.y + 1):
		for x in range(min_k.x, max_k.x + 1):
			var k := Vector2i(x, y)
			if flag_hash.has(k):
				ids.append_array(flag_hash[k])
	return ids


# ---------------- clustering via hash ----------------

func _cluster_ships_hash(ship_paths: Array, onScreen: bool) -> Array:
	var remaining := ship_paths.duplicate()
	var clusters := []
	var radius := CLUSTER_RADIUS + (0 if onScreen else 200)
	var radius2 := radius * radius

	while remaining.size() > 0:
		var seed = remaining.pop_front()
		var sd = ship_data.get(seed, null)
		if sd == null:
			continue
		var seed_pos: Vector2 = sd.origin
		var cluster := [seed]

		# Build a search rect around the seed for candidate neighbors
		var search_rect := Rect2(seed_pos - Vector2(radius, radius), Vector2(radius * 2.0, radius * 2.0))
		var candidates := _nearby_ship_paths(search_rect)

		# Remove the seed itself from candidates if present
		var filtered := []
		for p in candidates:
			if p != seed:
				filtered.append(p)

		# Scan remaining and add close ones
		var i := 0
		while i < remaining.size():
			var p = remaining[i]
			# Only consider if hashed nearby to reduce checks
			if filtered.has(p):
				var pd = ship_data.get(p, null)
				if pd != null and pd.origin.distance_squared_to(seed_pos) <= radius2:
					cluster.append(p)
					remaining.remove_at(i)
					continue
			i += 1

		clusters.append(cluster)
	return clusters


# ---------------- overlap checks using hash ----------------
func _panel_covers_no_nodes_hash(panel_center: Vector2, panel_size: Vector2, area_node_paths: Array, current_ship, pending_rects: Array = [], exclude_control: Control = null, exclude_rect = Rect2()) -> bool:
	var panel_rect := Rect2(panel_center - panel_size * 0.5, panel_size)
	#print(exclude_control, "being excluded from check" )
	# 1) Ships nearby via spatial hash (unchanged) ...
	var near_paths := _nearby_ship_paths(panel_rect)
	for path in near_paths:
		if path == current_ship:
			continue
		if not area_node_paths.has(path):
			continue
		var sd = ship_data.get(path, null)
		if sd == null:
			continue
		if panel_rect.has_point(sd.origin):
			return false
		var aabb: Rect2 = sd.sprite_aabb
		if aabb.size != Vector2.ZERO and panel_rect.intersects(aabb):
			return false

	# 2) Visible flags nearby: skip exclude_control
	var near_flags := _nearby_flags(panel_rect)
	for ctrl in near_flags:
		if ctrl == null or not (ctrl is Control) or not is_instance_valid(ctrl):
			continue
		if exclude_control != null and ctrl == exclude_control:
			continue
		var flag_size := _flag_size(ctrl)
		var flag_rect := Rect2(ctrl.get_global_position(), flag_size)
		if panel_rect.intersects(flag_rect):
			return false

	# 3) Pending rects: skip exclude_rect
	for r in pending_rects:
		if exclude_rect != null and r.position == exclude_rect.position and r.size == exclude_rect.size:
			continue
		if panel_rect.intersects(r):
			return false

	return true
# ---------------- pooling ----------------

func _get_flag(is_group: bool) -> Control:
	var pool := group_flag_pool if is_group else flag_pool
	if pool.size() > 0:
		var f = pool.pop_back()
		f.visible = false
		return f
	var f := flagTemplate.instantiate()
	f.set_meta("pool_is_group", is_group)
	add_child(f)
	return f

func _release_flag(flag: Control) -> void:
	if flag == null or not is_instance_valid(flag):
		return
	if flag in flag_pool or flag in group_flag_pool:
		return                                  # already pooled
	for k in flags.keys():                      # no stale mappings
		if flags[k] == flag:
			flags[k] = null
	_disconnect_flag(flag)
	flag.visible = false
	flag.set_meta("members", null)              # null removes the meta
	flag.remove_meta("size_px") if flag.has_meta("size_px") else null
	var is_group: bool = flag.get_meta("pool_is_group", false)
	(group_flag_pool if is_group else flag_pool).append(flag)


func _release_all_flags() -> void:
	for ship_path in flags.keys():
		var ctrl = flags[ship_path]
		if ctrl != null:
			var is_group = ctrl.has_meta("members")
			_release_flag(ctrl)
		flags[ship_path] = null


func _flag_is_shared(ctrl: Control) -> bool:
	for other in flags.keys():
		if flags[other] == ctrl:
			return true
	return false


# ---------------- geometry helpers ----------------

func _get_flag_corners(flag: Control, flag_size: Vector2) -> Array:
	var tl = flag.get_global_position()
	var tr = tl + Vector2(flag_size.x, 0)
	var br = tl + flag_size
	var bl = tl + Vector2(0, flag_size.y)
	return [tl, tr, br, bl]


func _add_group_connector(flag: Control, flag_size: Vector2, target_point: Vector2, inset: float = 2.0) -> void:
	if flag == null or not is_instance_valid(flag):
		return
	var corners = _get_flag_corners(flag, flag_size)
	corners[3].y -= flag_size.y * 0.5
	corners[2].y -= flag_size.y * 0.5
	var nearest = corners[0]
	var min_d = target_point.distance_to(nearest)
	for c in corners:
		var d = target_point.distance_to(c)
		if d < min_d:
			min_d = d
			nearest = c
	var dir = target_point - nearest
	if dir.length() > 0.0:
		dir = dir.normalized()
	var start = nearest + dir * inset
	lines.append([start, target_point])


func _add_flag_ship_line(flag: Control, flag_size: Vector2, ship_center: Vector2) -> void:
	if flag == null or not is_instance_valid(flag):
		return
	var corners = _get_flag_corners(flag, flag_size)
	corners[3].y -= flag_size.y * 0.5
	corners[2].y -= flag_size.y * 0.5
	var nearest = corners[0]
	var min_d := ship_center.distance_to(nearest)
	for c in corners:
		var d = ship_center.distance_to(c)
		if d < min_d:
			min_d = d
			nearest = c
	var dir = (ship_center - nearest).normalized()
	var inset = 2.0
	var start = nearest + dir * inset
	lines.append([start, ship_center])


func _draw() -> void:
	for seg in lines:
		draw_line(seg[0], seg[1], Color.RED, 2.0)


# ---------------- small utilities ----------------

func _flag_size(ctrl: Control) -> Vector2:
	if ctrl == null or not is_instance_valid(ctrl):
		return DEFAULT_FLAG_SIZE
	# Cache size in meta to avoid repeated child lookups and scale multiplications
	if ctrl.has_meta("size_px"):
		return ctrl.get_meta("size_px")
	if ctrl.get_child_count() > 0:
		var c := ctrl.get_child(0)
		if c and c is Control:
			var s =c.size * ctrl.scale.x * c.scale.x
			ctrl.set_meta("size_px", s)
			return s
	return DEFAULT_FLAG_SIZE


func _desired_top_left(center: Vector2, flag_size: Vector2, bias: Vector2) -> Vector2:
	var sx = sign(bias.x)
	var sy = sign(bias.y)
	if sx < 0 and sy < 0:
		return center - flag_size
	elif sx < 0 and sy > 0:
		return center - Vector2(flag_size.x, 0)
	elif sx > 0 and sy < 0:
		return center - Vector2(0, flag_size.y)
	return center

func _centroid(paths: Array) -> Vector2:
	if paths.size() == 0:
		return Vector2.ZERO
	var sum := Vector2.ZERO
	var count := 0
	for p in paths:
		var sd = ship_data.get(p, null)
		if sd != null:
			sum += sd.origin
			count += 1
	return  (sum / count) if count > 0  else Vector2.ZERO

func _flag_overlaps_existing_hash_with_pending(rect: Rect2, pending_rects: Array, exclude_control: Control = null, exclude_rect: Rect2 = Rect2()) -> bool:
	# Check nearby visible flags via hash and also pending rects
	var near := _nearby_flags(rect)
	for ctrl in near:
		if ctrl == null or not is_instance_valid(ctrl) or not ctrl.visible:
			continue
		if exclude_control != null and ctrl == exclude_control:
			continue
		var f_size := _flag_size(ctrl)
		var f_rect := Rect2(ctrl.get_global_position(), f_size)
		if rect.intersects(f_rect):
			return true
	for r in pending_rects:
		if exclude_rect != null and r.position == exclude_rect.position and r.size == exclude_rect.size:
			continue
		if rect.intersects(r):
			return true
	return false
	
func _candidate_top_lefts(flag: Control, origin: Vector2, flag_size: Vector2) -> Array:
	var out := []
	if flag.visible and flag.position.distance_to(origin) < flag_size.length() + 40.0:
		out.append(flag.position)               # hysteresis: stay put if still valid
	for bias in flagPositions:
		out.append(_desired_top_left(origin + bias, flag_size, bias))
	return out
