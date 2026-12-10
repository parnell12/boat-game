extends Node2D

enum Mode { MOVE_POINT, MOVE_PATH,MOVE_DIRECTION }

var mode: Mode = Mode.MOVE_POINT
var command_target: Vector2 = Vector2.ZERO         # used for MOVE_POINT
var command_path: Array = []   
var targetSpeed



func _physics_process(delta: float) -> void:
	if mode == Mode.MOVE_POINT:
		var direction_to_target = global_position.direction_to(command_target)
		rotation = direction_to_target.angle() - PI/2
		position += transform.y*targetSpeed*delta
	if mode == Mode.MOVE_PATH:
		if command_path.size() == 0:
			queue_free()
			return
		var direction_to_target = global_position.direction_to(command_path[0])
		rotation = direction_to_target.angle() - PI/2
		position += transform.y*targetSpeed*delta
		if (global_position-command_path[0]).length() <20:
			command_path.pop_front()
