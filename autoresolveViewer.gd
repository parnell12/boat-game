extends Control

@export var rich_text_label_path: NodePath = ^"ScrollContainer/RichTextLabel"
@export var scroll_container_path: NodePath = ^"ScrollContainer"
@export var skip_button_path: NodePath = ^"HBoxContainer/SkipButton"
@export var pause_button_path: NodePath = ^"HBoxContainer/PauseButton"
@export var canvas_path: NodePath = ^"BattleCanvas"

# Seconds spent animating each simulation tick.
@export var tick_duration: float = 0.05
# Seconds to hold hit/sunk/retreat markers on screen.
@export var marker_lifetime: float = 0.65
# Flight duration (in seconds) for travelling gun/DC/sortie shots.
@export var shot_flight_time: float = 0.28
# Multiplier applied to tick duration while shots are in the air (> 1.0 slows down).
@export var shot_slowdown_factor: float = 1.8
# If true, slows/pauses slightly on sinking or retreat events.
@export var pause_on_sinking: bool = false
@export var sinking_extra_delay: float = 0.45

signal log_finished
signal line_revealed(line_index: int, text: String)

@export var _label: RichTextLabel
@export var _scroll: ScrollContainer
@export var _canvas: Control

var _frames: Array = []
var _frame_index: int = 0
var _tick_elapsed: float = 0.0
var _current_tick_duration: float = 0.35
var _line_index: int = 0
var _markers: Array = [] # { "pos": Vector2, "color": Color, "radius": float, "age": float, "max_age": float, "label": String }
var _shots: Array = []   # { "start": Vector2, "end": Vector2, "color": Color, "radius": float, "age": float, "duration": float, "is_torp": bool, "is_miss": bool }
var _bounds: Rect2 = Rect2(-150, -150, 300, 300)

@export var show_shell_trajectories: bool = false
@export var show_aim_positions: bool = false
@export var show_impact_errors: bool = true

var _shells_fired: int = 0
var _shells_hit: int = 0
var _shells_missed: int = 0
var _impact_errors: Array = []

var _paused: bool = false
var _skipped: bool = false
var _playing: bool = false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Autoresolver.battle_resolved.connect(_on_battle_resolved)

	if _label == null and rich_text_label_path != NodePath():
		_label = get_node_or_null(rich_text_label_path)
	if _scroll == null and scroll_container_path != NodePath():
		_scroll = get_node_or_null(scroll_container_path)
	if _canvas == null and canvas_path != NodePath():
		_canvas = get_node_or_null(canvas_path)

	if _label != null:
		_label.bbcode_enabled = true
		_label.scroll_active = false
		_label.clear()

	if _canvas != null:
		_canvas.process_mode = Node.PROCESS_MODE_ALWAYS
		_canvas.draw.connect(_on_canvas_draw)

	var skip_button = get_node_or_null(skip_button_path)
	if skip_button:
		skip_button.process_mode = Node.PROCESS_MODE_ALWAYS
		skip_button.pressed.connect(_on_skip_pressed)

	var pause_button = get_node_or_null(pause_button_path)
	if pause_button:
		pause_button.process_mode = Node.PROCESS_MODE_ALWAYS
		pause_button.pressed.connect(_on_pause_pressed)

func _on_battle_resolved(battleSummary: Dictionary) -> void:
	print("battle over recieved")
	play_battle(battleSummary)

# Backward-compatible entry point if only raw log lines are passed.
func play_log(lines: Array) -> void:
	var fallback_frames: Array = []
	for i in range(lines.size()):
		fallback_frames.append({
			"tick": i,
			"ships": [],
			"torpedoes": [],
			"events": [{ "tick": i, "type": "log", "text": lines[i] }]
		})
	play_battle({ "frames": fallback_frames, "log": lines })

func play_battle(summary: Dictionary) -> void:
	get_tree().paused = true
	visible = true

	_frames = summary.get("frames", [])
	_frame_index = 0
	_tick_elapsed = 0.0
	_current_tick_duration = tick_duration
	_line_index = 0
	_markers.clear()
	_shots.clear()
	_shells_fired = 0
	_shells_hit = 0
	_shells_missed = 0
	_impact_errors.clear()
	_skipped = false
	_paused = false
	_playing = true
	if _label != null:
		_label.clear()

	_compute_bounds(_frames)

	if _frames.is_empty():
		var fallback_log: Array = summary.get("log", [])
		for raw_line in fallback_log:
			_append_log_line(str(raw_line))
		_finish_playback()
		return

	_enter_frame(0)
	if _canvas != null:
		_canvas.queue_redraw()

func _process(delta: float) -> void:
	if not _playing or _paused or _skipped:
		return

	_update_markers(delta)
	_update_shots(delta)
	_update_impact_errors(delta)
	if _frame_index < _frames.size():
		_tick_elapsed += delta
		if _tick_elapsed >= _current_tick_duration:
			_frame_index += 1
			if _frame_index < _frames.size():
				_enter_frame(_frame_index)
			else:
				_playing = false
				_finish_playback()
	elif _markers.is_empty() and _shots.is_empty():
		_finish_playback()

	if _canvas != null:
		_canvas.queue_redraw()

func _enter_frame(idx: int) -> void:
	var frame: Dictionary = _frames[idx]

	_tick_elapsed = 0.0

	var has_emphasis := false
	var shots_spawned := false

	var ship_positions := _map_ship_positions(
		frame.get("ships", [])
	)

	var events: Array = frame.get("events", [])

	for ev in events:
		var text: String = str(ev.get("text", ""))

		if text != "":
			_append_log_line(text)

		var ev_type: String = str(ev.get("type", ""))

		match ev_type:
			"gun_launch":
				_shells_fired += 1

			"gun_hit":
				_shells_hit += 1
				_record_impact_error(ev)

			"gun_miss":
				_shells_missed += 1
				_record_impact_error(ev)

		if _is_emphasis_event(ev, text):
			has_emphasis = true

		# Gun shells are now drawn from simulation snapshots.
		# Do not create artificial tracers for their impact events.
		if not ev_type in ["gun_launch", "gun_hit", "gun_miss"]:
			if _spawn_shot_for_event(ev, ship_positions):
				shots_spawned = true

		_spawn_marker_for_event(ev)

	var active_torps: Array = frame.get("torpedoes", [])
	var active_shells: Array = frame.get("shells", [])

	var has_air_action := (
		shots_spawned
		or not active_torps.is_empty()
		or not active_shells.is_empty()
		or not _shots.is_empty()
	)

	var base_dur := tick_duration * (
		maxf(1.0, shot_slowdown_factor)
		if has_air_action else 1.0
	)

	_current_tick_duration = base_dur + (
		sinking_extra_delay
		if pause_on_sinking and has_emphasis else 0.0
	)

func _map_ship_positions(ships: Array) -> Dictionary:
	var map := {}
	for s in ships:
		if s is Dictionary and s.has("id"):
			map[str(s["id"])] = s.get("position", Vector2.ZERO)
	return map

func _resolve_target_pos(ev: Dictionary, ship_positions: Dictionary) -> Vector2:
	if ev.has("aim_pos") and ev["aim_pos"] is Vector2:
		return ev["aim_pos"]
	if ev.has("pos") and ev["pos"] is Vector2:
		return ev["pos"]
	var target_id := str(ev.get("target_id", ""))
	if ship_positions.has(target_id):
		return ship_positions[target_id]
	return Vector2.ZERO

func _spawn_shot_for_event(ev: Dictionary, ship_positions: Dictionary) -> bool:
	var ev_type := str(ev.get("type", ""))
	var is_miss := ev_type.ends_with("_miss") or ev_type == "miss" or ev_type == "torp_no_target"
	match ev_type:
		"gun_hit", "dc_hit", "sortie", "gun_miss", "dc_miss", "sortie_miss", "miss":
			var src_id := str(ev.get("source_id", ""))
			if not ship_positions.has(src_id):
				return false
			var start_pos: Vector2 = ship_positions[src_id]
			var end_pos: Vector2 = _resolve_target_pos(ev, ship_positions)
			if end_pos == Vector2.ZERO and not ev.has("pos") and not ev.has("aim_pos"):
				return false

			var shot_color := Color(1.0, 0.9, 0.45, 1.0)
			if ev_type.begins_with("dc_"):
				shot_color = Color(0.45, 0.9, 1.0, 1.0)
			elif ev_type.begins_with("sortie"):
				shot_color = Color(1.0, 0.65, 0.25, 1.0)

			if is_miss:
				# Lighter, pale/desaturated colour for missed shots
				shot_color = shot_color.lightened(0.65)
				shot_color.a = 0.55

			_shots.append({
				"start": start_pos,
				"end": end_pos,
				"color": shot_color,
				"radius": 2.2 if is_miss else (3.0 if ev_type.begins_with("gun_") else 4.0),
				"age": 0.0,
				"duration": maxf(0.05, shot_flight_time),
				"is_torp": false,
				"is_miss": is_miss
			})
			return true
		"torp_launch":
			if not ev.has("launch_pos") or not ev.has("target_pos"):
				return false
			var travel_ticks := maxi(1, int(ev.get("travel_ticks", 1)))
			var flight_dur := maxf(shot_flight_time, float(travel_ticks) * tick_duration)
			_shots.append({
				"start": ev["launch_pos"],
				"end": ev["target_pos"],
				"color": Color(0.5, 0.85, 1.0, 1.0),
				"radius": 3.5,
				"age": 0.0,
				"duration": flight_dur,
				"is_torp": true,
				"is_miss": false
			})
			return true
		"torp_miss", "torp_no_target":
			var src_id := str(ev.get("source_id", ""))
			if not ship_positions.has(src_id) or not ev.has("pos"):
				return false
			var miss_torp_color := Color(0.78, 0.92, 1.0, 0.5)
			_shots.append({
				"start": ship_positions[src_id],
				"end": ev["pos"],
				"color": miss_torp_color,
				"radius": 2.5,
				"age": 0.0,
				"duration": maxf(0.05, shot_flight_time),
				"is_torp": true,
				"is_miss": true
			})
			return true
	return false

func _update_shots(delta: float) -> void:
	for i in range(_shots.size() - 1, -1, -1):
		_shots[i]["age"] += delta
		if _shots[i]["age"] >= _shots[i]["duration"]:
			_shots.remove_at(i)

func _append_log_line(raw_line: String) -> void:
	if _label == null:
		return
	var formatted := _format_line(raw_line)
	_label.append_text(formatted + "\n")
	emit_signal("line_revealed", _line_index, raw_line)
	_line_index += 1
	_scroll_to_bottom()

func _spawn_marker_for_event(ev: Dictionary) -> void:
	if not ev.has("pos"):
		return
	var ev_type: String = str(ev.get("type", ""))
	var pos: Vector2 = ev["pos"]
	match ev_type:
		"sunk":
			_markers.append({
				"pos": pos,
				"color": Color(1.0, 0.25, 0.25, 1.0),
				"radius": 14.0,
				"age": 0.0,
				"max_age": marker_lifetime * 1.4,
				"label": "SUNK"
			})
		"retreat":
			_markers.append({
				"pos": pos,
				"color": Color(1.0, 0.7, 0.1, 1.0),
				"radius": 16.0,
				"age": 0.0,
				"max_age": marker_lifetime * 1.2,
				"label": "RETREAT"
			})
		"gun_hit", "dc_hit", "torp_hit", "torp_intercept", "sortie":
			var dmg := int(ev.get("damage", 0))
			_markers.append({
				"pos": pos,
				"color": Color(1.0, 0.85, 0.35, 1.0) if ev_type != "torp_hit" else Color(1.0, 0.45, 0.2, 1.0),
				"radius": 8.0,
				"age": 0.0,
				"max_age": marker_lifetime * 0.75,
				"label": "-%d" % dmg if dmg > 0 else ""
			})
		"gun_miss", "dc_miss", "sortie_miss", "miss":
			_markers.append({
				"pos": pos,
				"color": Color(0.82, 0.88, 0.95, 0.65),
				"radius": 5.5,
				"age": 0.0,
				"max_age": marker_lifetime * 0.45,
				"label": ""
			})

func _update_markers(delta: float) -> void:
	for i in range(_markers.size() - 1, -1, -1):
		_markers[i]["age"] += delta
		if _markers[i]["age"] >= _markers[i]["max_age"]:
			_markers.remove_at(i)

func _compute_bounds(frames: Array) -> void:
	var min_x := INF
	var max_x := -INF
	var min_y := INF
	var max_y := -INF
	for frame in frames:
		for ship in frame.get("ships", []):
			var p: Vector2 = ship.get("position", Vector2.ZERO)
			min_x = minf(min_x, p.x)
			max_x = maxf(max_x, p.x)
			min_y = minf(min_y, p.y)
			max_y = maxf(max_y, p.y)
	if min_x == INF:
		_bounds = Rect2(-150, -150, 300, 300)
		return
	var pad := 40.0
	var width := maxf(80.0, (max_x - min_x) + pad * 2.0)
	var height := maxf(80.0, (max_y - min_y) + pad * 2.0)
	_bounds = Rect2(min_x - pad, min_y - pad, width, height)

func _world_to_canvas(world_pos: Vector2) -> Vector2:
	if _canvas == null or _bounds.size.x <= 0.0 or _bounds.size.y <= 0.0:
		return world_pos
	var margin := 24.0
	var avail_w := maxf(10.0, _canvas.size.x - margin * 2.0)
	var avail_h := maxf(10.0, _canvas.size.y - margin * 2.0)
	var scale_factor := minf(avail_w / _bounds.size.x, avail_h / _bounds.size.y)
	var drawn_w := _bounds.size.x * scale_factor
	var drawn_h := _bounds.size.y * scale_factor
	var offset := Vector2(
		(_canvas.size.x - drawn_w) * 0.5,
		(_canvas.size.y - drawn_h) * 0.5
	)
	return offset + (world_pos - _bounds.position) * scale_factor

func _on_canvas_draw() -> void:
	if _canvas == null or _frames.is_empty():
		return

	var idx := mini(_frame_index, _frames.size() - 1)
	var frame: Dictionary = _frames[idx]
	var t := clampf(_tick_elapsed / maxf(0.001, _current_tick_duration), 0.0, 1.0)

	# Water background
	_canvas.draw_rect(Rect2(Vector2.ZERO, _canvas.size), Color(0.07, 0.14, 0.22, 1.0))

	# Ships
	for ship in frame.get("ships", []):
		var alive: bool = bool(ship.get("alive", true))
		var retreating: bool = bool(ship.get("retreating", false))
		if not alive and not retreating:
			continue

		var prev_pos: Vector2 = ship.get("prev_position", ship.get("position", Vector2.ZERO))
		var cur_pos: Vector2 = ship.get("position", prev_pos)
		var interp_world := prev_pos.lerp(cur_pos, t) if alive else cur_pos
		var screen_pos := _world_to_canvas(interp_world)

		var team_id := int(ship.get("team_id", 0))
		var ship_color := Color(0.25, 0.75, 1.0) if team_id == 0 else Color(1.0, 0.4, 0.35)
		if retreating:
			ship_color = ship_color.darkened(0.4)

		var radius := 6.0 if str(ship.get("formation_role", "")) == "escort" else 9.0
		_canvas.draw_circle(screen_pos, radius, ship_color)

		# Heading indicator
		var heading: Vector2 = ship.get("heading", Vector2.RIGHT)
		if heading.length_squared() > 0.001:
			_canvas.draw_line(screen_pos, screen_pos + heading.normalized() * (radius + 6.0), ship_color.lightened(0.3), 2.0)

		# Compact HP bar above ship
		var max_hp := maxi(1, int(ship.get("max_hp", 100)))
		var hp := maxi(0, int(ship.get("hp", max_hp)))
		var ratio := clampf(float(hp) / float(max_hp), 0.0, 1.0)
		var bar_w := radius * 2.4
		var bar_pos := screen_pos + Vector2(-bar_w * 0.5, -radius - 8.0)
		_canvas.draw_rect(Rect2(bar_pos, Vector2(bar_w, 3.0)), Color(0.15, 0.15, 0.15, 0.85))
		_canvas.draw_rect(Rect2(bar_pos, Vector2(bar_w * ratio, 3.0)), Color(0.3, 0.9, 0.4, 0.95))

	_draw_simulated_shells(frame, t)
	# Active simulated torpedoes from frame snapshot
	for torp in frame.get("torpedoes", []):
		var launch_pos: Vector2 = torp.get("launch_pos", Vector2.ZERO)
		var target_pos: Vector2 = torp.get("target_pos", launch_pos)
		var travel_ticks := maxi(1, int(torp.get("travel_ticks", 1)))
		var remaining := int(torp.get("remaining_ticks", 0))
		var p_start := clampf(1.0 - (float(remaining + 1) / float(travel_ticks)), 0.0, 1.0)
		var p_end := clampf(1.0 - (float(remaining) / float(travel_ticks)), 0.0, 1.0)
		var world_torp := launch_pos.lerp(target_pos, lerpf(p_start, p_end, t))
		var screen_torp := _world_to_canvas(world_torp)
		_canvas.draw_circle(screen_torp, 3.0, Color(1.0, 0.95, 0.4, 1.0))

	# Travelling shots (gunfire tracers, depth charges, sorties, launched torp tracks)
	for shot in _shots:
		var dur := maxf(0.01, float(shot["duration"]))
		var prog := clampf(float(shot["age"]) / dur, 0.0, 1.0)
		var start_w: Vector2 = shot["start"]
		var end_w: Vector2 = shot["end"]
		var cur_w := start_w.lerp(end_w, prog)
		var p_start := _world_to_canvas(start_w)
		var p_cur := _world_to_canvas(cur_w)
		var col: Color = shot["color"]
		var is_miss := bool(shot.get("is_miss", false))
		if bool(shot["is_torp"]):
			# Wake line + torpedo head
			_canvas.draw_line(p_start, p_cur, Color(col.r, col.g, col.b, 0.22 if is_miss else 0.35), 1.2 if is_miss else 1.5)
			_canvas.draw_circle(p_cur, float(shot["radius"]), col)
		else:
			# Short tracer tail behind projectile head
			var tail_w := start_w.lerp(end_w, maxf(0.0, prog - 0.22))
			var p_tail := _world_to_canvas(tail_w)
			var line_w := 1.4 if is_miss else 2.0
			var head_col := col if is_miss else col.lightened(0.25)
			_canvas.draw_line(p_tail, p_cur, col, line_w)
			_canvas.draw_circle(p_cur, float(shot["radius"]), head_col)

	# Hit / sunk / retreat markers
	var font := ThemeDB.fallback_font
	for m in _markers:
		var alpha := clampf(1.0 - (float(m["age"]) / maxf(0.01, float(m["max_age"]))), 0.0, 1.0)
		var c: Color = m["color"]
		c.a = c.a * alpha
		var screen_m := _world_to_canvas(m["pos"])
		_canvas.draw_arc(screen_m, float(m["radius"]) * (1.3 - 0.3 * alpha), 0.0, TAU, 20, c, 1.5 if str(m["label"]) == "" else 2.0)
		if str(m["label"]) != "" and font != null:
			_canvas.draw_string(font, screen_m + Vector2(8, -4), str(m["label"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, c)
	_draw_impact_errors()
	_draw_gun_statistics(frame)
	_draw_scale_bar()


func _dump_remaining() -> void:
	while _frame_index < _frames.size():
		var events: Array = _frames[_frame_index].get("events", [])
		for ev in events:
			var text: String = str(ev.get("text", ""))
			if text != "":
				_append_log_line(text)
		_frame_index += 1
	_playing = false
	_shots.clear()
	_markers.clear()
	if _canvas != null:
		_canvas.queue_redraw()
	_finish_playback()

func _finish_playback() -> void:
	emit_signal("log_finished")
	get_tree().paused = false
	self.hide()

func _scroll_to_bottom() -> void:
	if _scroll == null:
		return
	await get_tree().process_frame
	_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)

func _is_emphasis_event(ev: Dictionary, line: String) -> bool:
	var ev_type := str(ev.get("type", ""))
	if ev_type == "sunk" or ev_type == "retreat":
		return true
	return "is sunk" in line or "is destroyed" in line or "retreats" in line

func _format_line(line: String) -> String:
	if "is sunk" in line or "is destroyed" in line:
		return "[color=#ff5555][b]%s[/b][/color]" % line
	elif "retreats" in line:
		return "[color=#ffaa00][b]%s[/b][/color]" % line
	elif "misses" in line or "finds no valid target" in line:
		return "[color=#888888]%s[/color]" % line
	elif "hits" in line or "damages" in line or "torpedo hits" in line or "intercepts" in line:
		return "[color=#dddddd]%s[/color]" % line
	elif "launches torpedo" in line:
		return "[color=#66aaff]%s[/color]" % line
	else:
		return line

func _on_skip_pressed() -> void:
	_skipped = true
	_playing = false
	_dump_remaining()

func _on_pause_pressed() -> void:
	_paused = not _paused

func _get_canvas_scale_factor() -> float:
	if _canvas == null or _bounds.size.x <= 0.0 or _bounds.size.y <= 0.0:
		return 1.0
	var margin := 24.0
	var avail_w := maxf(10.0, _canvas.size.x - margin * 2.0)
	var avail_h := maxf(10.0, _canvas.size.y - margin * 2.0)
	return minf(avail_w / _bounds.size.x, avail_h / _bounds.size.y)

func _pick_nice_world_scale(max_px_width: float, scale_factor: float) -> float:
	if scale_factor <= 0.0:
		return 50.0
	var max_world_units := max_px_width / scale_factor
	if max_world_units <= 0.0:
		return 10.0
	var steps := [1.0, 2.0, 5.0]
	var magnitude := pow(10.0, floor(log(max_world_units) / log(10.0)))
	var chosen := magnitude
	for mult in steps:
		var candidate = mult * magnitude
		if candidate <= max_world_units and candidate * scale_factor >= 36.0:
			chosen = candidate
	return chosen

func _draw_scale_bar() -> void:
	if _canvas == null:
		return
	var scale_factor := _get_canvas_scale_factor()
	var world_units := _pick_nice_world_scale(140.0, scale_factor)
	var bar_px := clampf(world_units * scale_factor, 24.0, 180.0)

	var left_x := 16.0
	var bottom_y := _canvas.size.y - 14.0
	var tick_h := 6.0
	var line_color := Color(0.85, 0.92, 0.98, 0.85)

	# Horizontal bar + end ticks
	_canvas.draw_line(Vector2(left_x, bottom_y), Vector2(left_x + bar_px, bottom_y), line_color, 2.0)
	_canvas.draw_line(Vector2(left_x, bottom_y - tick_h), Vector2(left_x, bottom_y + 2.0), line_color, 2.0)
	_canvas.draw_line(Vector2(left_x + bar_px, bottom_y - tick_h), Vector2(left_x + bar_px, bottom_y + 2.0), line_color, 2.0)

	# Label above the bar
	var font := ThemeDB.fallback_font
	if font != null:
		var label := "%d m" % int(round(world_units)) if world_units >= 1.0 else "%.1f m" % world_units
		_canvas.draw_string(font, Vector2(left_x, bottom_y - 9.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, line_color)

func _record_impact_error(ev: Dictionary) -> void:
	if not ev.has("aim_pos"):
		return

	if not ev.has("target_pos"):
		return

	var aim_pos: Vector2 = ev["aim_pos"]
	var target_pos: Vector2 = ev["target_pos"]

	_impact_errors.append({
		"aim_pos": aim_pos,
		"target_pos": target_pos,
		"age": 0.0,
		"max_age": 2.0,
		"hit": str(ev.get("type", "")) == "gun_hit",
		"error": float(ev.get("aim_error", 0.0))
	})

func _update_impact_errors(delta: float) -> void:
	for i in range(_impact_errors.size() - 1, -1, -1):
		_impact_errors[i]["age"] += delta

		if _impact_errors[i]["age"] >= _impact_errors[i]["max_age"]:
			_impact_errors.remove_at(i)
			
func _draw_simulated_shells(frame: Dictionary, t: float) -> void:
	if _canvas == null:
		return

	var shells: Array = frame.get("shells", [])

	for shell in shells:
		var launch_pos: Vector2 = shell.get(
			"launch_pos",
			Vector2.ZERO
		)

		var aim_pos: Vector2 = shell.get(
			"aim_pos",
			Vector2.ZERO
		)

		var progress: float = clampf(
			float(shell.get("progress", 0.0)),
			0.0,
			1.0
		)

		# Interpolate between the previous and current simulation tick.
		var previous_progress := maxf(
			0.0,
			progress - (
				DEFAULT_SHELL_PROGRESS_STEP(shell)
			)
		)

		var visual_progress := lerpf(
			previous_progress,
			progress,
			t
		)

		var current_world := launch_pos.lerp(
			aim_pos,
			visual_progress
		)

		var launch_screen := _world_to_canvas(launch_pos)
		var aim_screen := _world_to_canvas(aim_pos)
		var current_screen := _world_to_canvas(current_world)

		if show_shell_trajectories:
			_canvas.draw_line(
				launch_screen,
				aim_screen,
				Color(1.0, 0.8, 0.2, 0.15),
				1.0
			)

		if show_aim_positions:
			_canvas.draw_arc(
				aim_screen,
				5.0,
				0.0,
				TAU,
				16,
				Color(1.0, 0.5, 0.1, 0.7),
				1.5
			)

		# Projectile trail
		var tail_progress := maxf(
			0.0,
			visual_progress - 0.04
		)

		var tail_world := launch_pos.lerp(
			aim_pos,
			tail_progress
		)

		_canvas.draw_line(
			_world_to_canvas(tail_world),
			current_screen,
			Color(1.0, 0.9, 0.35, 0.85),
			2.0
		)

		_canvas.draw_circle(
			current_screen,
			3.0,
			Color(1.0, 0.95, 0.6)
		)
		
func DEFAULT_SHELL_PROGRESS_STEP(shell: Dictionary) -> float:
	var launch_time: float = float(
		shell.get("launch_time", 0.0)
	)

	var impact_time: float = float(
		shell.get("impact_time", launch_time + 1.0)
	)

	var duration: float = maxf(
		0.001,
		impact_time - launch_time
	)

	return 1.0 / duration
	
func _draw_impact_errors() -> void:
	if _canvas == null:
		return

	var font := ThemeDB.fallback_font

	for impact in _impact_errors:
		var aim_pos: Vector2 = impact["aim_pos"]
		var target_pos: Vector2 = impact["target_pos"]

		var aim_screen := _world_to_canvas(aim_pos)
		var target_screen := _world_to_canvas(target_pos)

		var alpha := 1.0 - (
			float(impact["age"]) /
			maxf(0.01, float(impact["max_age"]))
		)

		var hit: bool = impact["hit"]

		var line_color := (
			Color(0.3, 1.0, 0.4, alpha)
			if hit
			else Color(1.0, 0.25, 0.25, alpha)
		)

		# Predicted shell impact position
		_canvas.draw_arc(
			aim_screen,
			6.0,
			0.0,
			TAU,
			20,
			Color(1.0, 0.65, 0.1, alpha),
			2.0
		)

		# Actual target position
		_canvas.draw_arc(
			target_screen,
			8.0,
			0.0,
			TAU,
			20,
			Color(0.3, 1.0, 0.4, alpha),
			2.0
		)

		if show_impact_errors:
			_canvas.draw_line(
				aim_screen,
				target_screen,
				line_color,
				2.0
			)

			if font != null:
				var error: float = float(impact["error"])

				_canvas.draw_string(
					font,
					aim_screen + Vector2(10, -8),
					"%.0f m" % error,
					HORIZONTAL_ALIGNMENT_LEFT,
					-1,
					12,
					line_color
				)

func _draw_gun_statistics(frame: Dictionary) -> void:
	if _canvas == null:
		return

	var font := ThemeDB.fallback_font

	if font == null:
		return

	var active_shells: int = frame.get("shells", []).size()

	var lines := [
		"Shells fired: %d" % _shells_fired,
		"Hits: %d" % _shells_hit,
		"Misses: %d" % _shells_missed,
		"In flight: %d" % active_shells
	]

	var y := 20.0

	for line in lines:
		_canvas.draw_string(
			font,
			Vector2(15, y),
			line,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			13,
			Color.WHITE
		)

		y += 17.0
