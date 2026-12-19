class_name AICaptain
extends Ship
## Ship-level AI. Receives a directive from the admiral (assign_directive), then every
## `think_interval` seconds builds a local view, asks ShipDoctrine what to do, and writes the
## answer into the Ship movement variables (mode / command_target / targetSpeed / targetDirection).
##
## Timing uses a child Timer started from NOTIFICATION_READY, so this script does not override
## _ready/_process/_physics_process and cannot shadow anything Ship already does there.

@export var think_interval: float = 0.5
@export var doctrine_params: Dictionary = {}          # per-ship overrides for ShipDoctrine.DEFAULT_PARAMS
@export var threat_group: StringName = &"torpedoes"   # group that inbound torpedoes are in
@export var debug_orders: bool = false                # draw the current decision every think

## Which local axis is the bow. Used only when the ship is (almost) stationary; once moving,
## heading comes from velocity. Change this if your hulls point along a different axis.
const HULL_FORWARD := Vector2.RIGHT

var directive: Dictionary = DoctrineSchema.directive(DoctrineSchema.ROLE_IDLE)
var memory: Dictionary = {}       # ship's persistent mind state, owned/updated by ShipDoctrine
var last_action: Dictionary = {}
var _think_timer: Timer


func can_receive_orders() -> bool:
	return true


func _notification(what: int) -> void:
	if what == NOTIFICATION_READY:
		_start_thinking()


func _start_thinking() -> void:
	# Random first delay so a fleet's ships don't all think on the same frame.
	await get_tree().create_timer(randf() * think_interval).timeout
	if not is_inside_tree():
		return
	_think_timer = Timer.new()
	_think_timer.wait_time = think_interval
	_think_timer.timeout.connect(think)
	add_child(_think_timer)
	_think_timer.start()


# =============================================================================
# Fleet layer -> ship
# =============================================================================
func assign_directive(new_directive: Dictionary) -> void:
	var role: String = new_directive.get("role", DoctrineSchema.ROLE_IDLE)
	var d := DoctrineSchema.directive(role, new_directive)
	d["issued_at"] = Time.get_ticks_msec() / 1000.0
	var role_changed: bool = d.role != directive.role
	# Re-issuing the same directive every reassessment must not reset patrol progress.
	if role_changed or d.path != directive.path:
		memory["waypoint_index"] = 0
	directive = d
	if role_changed:
		think()   # react now instead of waiting up to think_interval


# =============================================================================
# Think loop
# =============================================================================
func think() -> void:
	if hp <= 0.0 or not is_inside_tree():
		return
	var view := _build_view()
	var action := ShipDoctrine.decide(directive, view, doctrine_params)
	_apply_action(action)
	_forward_reports(action)
	last_action = action
	if debug_orders:
		_debug_action(action)


func _build_view() -> Dictionary:
	var vel := linear_velocity
	var heading := vel.normalized() if vel.length() > 2.0 else HULL_FORWARD.rotated(rotation)
	var self_state := DoctrineSchema.make_self_state({
		"pos": global_position,
		"vel": vel,
		"heading": heading,
		"speed": vel.length(),
		"max_speed": float(maxSpeed),
		"hp_frac": hp / maxHP if maxHP > 0.0 else 0.0,
		"fuel": fuel,
		"length": length,
		"ship_class": shipClass,
		"gun_range": get_gun_range(),
		"gun_arcs": _cached_gun_arcs(),
	})
	var view := DoctrineSchema.make_view(self_state, Time.get_ticks_msec() / 1000.0, memory)
	view["anchor"] = _resolve_anchor()
	view["threats"] = _gather_threats()
	view["contacts"] = _gather_contacts()
	# view["friends"] stays empty until step 4 (use admiral.query_nearby_ships once fixed)
	return view


func _resolve_anchor() -> Dictionary:
	var ref = directive.get("anchor_ref")
	if not is_instance_valid(ref):
		return {}
	var vel := Vector2.ZERO
	if "linear_velocity" in ref:
		vel = ref.linear_velocity
	elif "velocity" in ref:
		vel = ref.velocity
	var heading := vel.normalized() if vel.length() > 2.0 else HULL_FORWARD.rotated(ref.rotation)
	return {"pos": ref.global_position, "vel": vel, "speed": vel.length(), "heading": heading}


## STITCH POINT: assumes enemy torpedoes are Node2D in `threat_group`, with a `team` property
## and either `linear_velocity` or `velocity`. Adjust to match your torpedo scene.
## This sees every torpedo regardless of detection; filter by `detections` if you want ships
## to be surprised by torpedoes they have not spotted.
func _gather_threats() -> Array:
	var out := []
	var max_range: float = doctrine_params.get("threat_max_range", ShipDoctrine.DEFAULT_PARAMS.threat_max_range)
	for node in get_tree().get_nodes_in_group(threat_group):
		if not is_instance_valid(node) or not node is Node2D:
			continue
		if "team" in node and node.team == team:
			continue
		if node.global_position.distance_to(global_position) > max_range:
			continue
		var vel := Vector2.ZERO
		if "linear_velocity" in node:
			vel = node.linear_velocity
		elif "velocity" in node:
			vel = node.velocity
		out.append({"pos": node.global_position, "vel": vel, "kind": "torpedo"})
	return out


## STITCH POINT: longest range among the firing solution computers, falling back to maxRange.
func get_gun_range() -> float:
	var best := 0.0
	for c in firing_solution_computers:
		if c != null and "firing_range" in c and c.firing_range != null:
			best = maxf(best, float(c.firing_range))
	return best if best > 0.0 else float(maxRange)


## STITCH POINT: one entry per gun turret, radians relative to the bow, weighted by barrel count.
## Assumes min/max_rotation_deg are measured from the bow, as the autoresolver does. If your turrets
## measure from their own mounting direction, add the mount's rotation here.
func _gun_arcs() -> Array:
	var arcs: Array = []
	for turret in guns:
		arcs.append({
			"min": deg_to_rad(turret.min_rotation_deg),
			"max": deg_to_rad(turret.max_rotation_deg),
			"weight": float(turret.guns.size()),
		})
	return arcs


func _cached_gun_arcs() -> Array:
	if not memory.has("gun_arcs"):
		memory["gun_arcs"] = _gun_arcs()
	return memory["gun_arcs"]


## Uses the admiral's shared detections (ShipInfo: ship, positionEstimate, assumedClass).
func _gather_contacts() -> Array:
	var out := []
	for info in detections.values():
		if not is_instance_valid(info) or info.positionEstimate == null:
			continue
		out.append({"ref": info.ship, "pos": info.positionEstimate, "assumed_class": info.assumedClass})
	return out


# =============================================================================
# Action -> Ship movement variables
# =============================================================================
## STITCH POINT: KIND_HOLD sets Mode.IDLE with targetSpeed 0. If your Ship script lets IDLE
## coast instead of slowing down, switch it to MOVE_POINT on global_position.
func _apply_action(a: Dictionary) -> void:
	if a.kind == DoctrineSchema.KIND_MOVE_POINT:
		mode = Mode.MOVE_POINT
		command_target = a.target_pos
		targetSpeed = a.speed
	elif a.kind == DoctrineSchema.KIND_MOVE_DIRECTION:
		mode = Mode.MOVE_DIRECTION
		targetDirection = a.direction
		targetSpeed = a.speed
	else:
		mode = Mode.IDLE
		targetSpeed = 0.0


## Ship -> fleet layer. Reports go out only when the behaviour changes. The admiral does not
## have receive_report yet (step 4); until it does this is a no-op.
func _forward_reports(a: Dictionary) -> void:
	if not a.behaviour_changed or a.reports.is_empty():
		return
	if admiral != null and admiral.has_method("receive_report"):
		for r in a.reports:
			admiral.receive_report(self, r)


# =============================================================================
# Debug
# =============================================================================
func get_debug_text() -> String:
	if last_action.is_empty():
		return "%s: no decision yet" % directive.role.to_upper()
	return "%s > %s (%s)" % [directive.role.to_upper(), last_action.behaviour, last_action.reason]


func _debug_action(a: Dictionary) -> void:
	var pos := global_position
	if a.kind == DoctrineSchema.KIND_MOVE_POINT:
		pos = a.target_pos
	elif a.kind == DoctrineSchema.KIND_MOVE_DIRECTION:
		pos = global_position + a.direction * 500.0
	var color := Color.RED if a.behaviour == ShipDoctrine.BEH_EVADE else Color.WHITE
	debug_show_order(pos, get_debug_text(), color)


func debug_show_order(target_pos: Vector2, order_label: String, color: Color) -> void:
	var debug_draw = get_node_or_null("/root/DebugOverlay")
	if debug_draw:
		debug_draw.draw_label(target_pos, order_label, color)


# =============================================================================
# Legacy shim: lets the current admiral keep calling assign_task() until step 3.
# Accepts both key spellings the admiral and old captain used. Delete once the admiral
# emits directives directly.
# =============================================================================
func assign_task(task: Dictionary) -> void:
	var task_name: String = task.get("name", "")
	var center: Vector2 = task.get("center", task.get("center_point", global_position))
	var d: Dictionary

	match task_name:
		"move_to":
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_MOVE, {
				"anchor_pos": task.get("position", global_position),
				"speed_mode": DoctrineSchema.SPEED_FLANK})
		"move_in_direction":
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_RUN, {
				"direction": task.get("direction", Vector2.ZERO),
				"speed_mode": DoctrineSchema.SPEED_FLANK})
		"scout":
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_SCOUT, {
				"anchor_pos": task.get("investigate_pos", global_position),
				"speed_mode": DoctrineSchema.SPEED_FLANK})
		"intercept":
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_STRIKE, {
				"anchor_pos": task.get("intercept_pos", global_position),
				"speed_mode": DoctrineSchema.SPEED_FLANK})
		"torpedo_run":
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_STRIKE, {
				"anchor_pos": task.get("approach_vector", task.get("enemy_position", global_position)),
				"speed_mode": DoctrineSchema.SPEED_FLANK})
		"escort", "screen", "cover", "fall_in":
			var anchor = _task_anchor(task)
			if anchor == null:
				d = DoctrineSchema.directive(DoctrineSchema.ROLE_IDLE)
			else:
				d = DoctrineSchema.directive(DoctrineSchema.ROLE_ESCORT, {
					"anchor_ref": anchor,
					"leash": task.get("standoff_distance", escort_radius),
					"speed_mode": DoctrineSchema.SPEED_MATCH})
		"evade":
			var dir: Vector2 = task.get("direction", Vector2.ZERO)
			if dir == Vector2.ZERO:
				dir = (global_position - task.get("threat_position", global_position)).normalized()
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_RUN, {
				"direction": dir,
				"speed_mode": DoctrineSchema.SPEED_FLANK})
		"patrol_ring":
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_PATROL, {
				"path": Array(generate_ring_path(center, task.get("radius", 800.0)))})
		"guard_center", "fall_in_point":
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_HOLD, {"anchor_pos": center})
		_:
			d = DoctrineSchema.directive(DoctrineSchema.ROLE_IDLE)

	assign_directive(d)


func _task_anchor(task: Dictionary):
	for key in ["escort_target", "leader", "friendly_target"]:
		var ref = task.get(key)
		if ref != null and is_instance_valid(ref):
			return ref
	var id = task.get("target_id")
	if id != null and admiral != null and admiral.has_method("_find_friendly_by_id"):
		return admiral._find_friendly_by_id(id)
	return null


func generate_ring_path(center: Vector2, radius: float) -> PackedVector2Array:
	var path := PackedVector2Array()
	var segments := 8
	for i in range(segments):
		var angle := TAU * i / segments
		path.append(center + Vector2(cos(angle), sin(angle)) * radius)
	return path
