extends Ship
class_name AICaptain
func can_receive_orders():
	return true

func assign_task(task: Dictionary):
	if task.name == "move_to":
		mode = Mode.MOVE_POINT
		command_target = task.position
		targetSpeed = maxSpeed
	if task.name == "move_in_direction":
		mode = Mode.MOVE_DIRECTION
		targetDirection = task.direction
		targetSpeed = maxSpeed
		
	if task.name == "scout":
		mode = Mode.MOVE_POINT
		command_target = task.investigate_pos
		targetSpeed = maxSpeed   # scouts move fast 

	if task.name == "escort":
		mode = Mode.ESCORT
		escort_target = task.escort_target  # ship to follow
		targetSpeed = min(maxSpeed, task.escort_target.currentSpeed)

	elif task.name == "screen":
		# Circle around a center point using MOVE_PATH
		mode = Mode.MOVE_PATH
		command_path = generate_ring_path(task.center_point, task.radius)
		targetSpeed = maxSpeed

	elif task.name == "evade":
		# Move in opposite direction of threat
		mode = Mode.MOVE_DIRECTION
		targetDirection = (global_position - task.threat_position).normalized()
		targetSpeed = maxSpeed

	elif task.name == "cover":
		# Stay near friendly target, escort-like
		mode = Mode.FOLLOW
		command_target = task.friendly_target
		targetSpeed = maxSpeed

	elif task.name == "torpedo_run":
		# Charge enemy position
		mode = Mode.MOVE_POINT
		command_target = task.enemy_position
		targetSpeed = maxSpeed
		attackTarget = task.enemy

	elif task.name == "intercept":
		# Predict enemy position and move there
		mode = Mode.MOVE_POINT
		command_target = task.intercept_pos
		targetSpeed = maxSpeed
		attackTarget = task.target

	elif task.name == "fall_in":
		# Follow formation leader
		mode = Mode.FOLLOW
		follow_target = task.leader
		targetSpeed = task.leader.linear_velocity.length()

	elif task.name == "patrol_ring":
		# Orbit around a point
		mode = Mode.MOVE_PATH
		command_path = generate_ring_path(task.center_point, task.radius)
		targetSpeed = maxSpeed

	elif task.name == "guard_center":
		# Station keeping at center
		mode = Mode.MOVE_POINT
		command_target = task.center_point
		targetSpeed = maxSpeed

func generate_ring_path(center: Vector2, radius: float) -> PackedVector2Array:
	# Simple circular patrol path
	var path = PackedVector2Array()
	var segments = 8
	for i in range(segments):
		var angle = TAU * i / segments
		var pos = center + Vector2(cos(angle), sin(angle)) * radius
		path.append(pos)
	return path

func debug_show_order(target_pos: Vector2, order_label: String, color: Color) -> void:
	#print(self, " ", target_pos, " ", label)
	var debug_draw = get_node_or_null("/root/DebugOverlay")
	if debug_draw:
		debug_draw.draw_label(target_pos, order_label, color)
