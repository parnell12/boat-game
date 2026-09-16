extends mil_fleet
class_name aiFleet


var incomingMerges = []

func _unhandled_input(_event: InputEvent) -> void:
	pass

func draw_patrol_route() -> void:
	if patrol_points.size() < 2:
		return

	var local_points := patrol_points.map(func(p): return to_local(p))

	for i in local_points.size():
		var start = local_points[i]
		var end = local_points[(i + 1) % local_points.size()]
		draw_line(start, end, Color.GREEN, 2.0)

	for point in local_points:
		draw_circle(point, 5.0, Color.YELLOW)

func _draw():
	draw_patrol_route()
	if current_order and current_order.type == FleetOrder.OrderType.ENGAGE:
		if current_order.attackTarget:
			draw_line(Vector2(0,0), to_local(current_order.attackTarget.position),Color.HOT_PINK)
	if current_order and current_order.type == FleetOrder.OrderType.SHADOW:
		if current_order.attackTarget:
			draw_line(Vector2(0,0), to_local(current_order.attackTarget.position),Color.DARK_GREEN)

func _update_engage(delta):
	if !is_instance_valid(current_order.attackTarget):
		current_order = null
		return
	# FIX: was calling is_point_dangerous with only one argument, while
	# every call site in enemyai.txt passes a threat threshold too — this
	# mismatched either the function's real signature or silently used a
	# different (possibly default) threshold than the rest of the AI logic.
	# `controller` is set by FleetManager.createMilFleet() to the AI node,
	# which exposes acceptable_threat_level.
	var threat_threshold = controller.acceptable_threat_level if controller and "acceptable_threat_level" in controller else 0.4
	if ThreatZoneManager.is_point_dangerous(current_order.attackTarget.position, threat_threshold):
		print("danger, " ,self, " ignoring mission")
		current_order = null
	else:
		super(delta)

func set_selected(_selected):
	pass
