extends Node2D
class_name TorpedoTube

# Designer-tweakable parameters
@export var reload_time: float = 8.0
@export var torpedo_scene: PackedScene
@export var launch_speed: float = 40.0
@export var max_range: float = 3000.0
@export var tube_name: String = "Tube A"

# Rotation constraints
@export var forward_vector: Vector2 = Vector2.UP
@export_range(0.0, 180.0) var max_firing_angle_deg: float = 30.0

# Internal state
var is_loaded: bool = true
var target: ShipInfo = null 

func _ready():
	forward_vector = forward_vector.normalized()

func can_hit(test_target: ShipInfo) -> bool:
	if (test_target.positionEstimate-global_position).length()>2750 or !is_loaded:
		return false
	var target_velocity = test_target.speedEstimate *test_target.bearingEstimate
	var direction = compute_lead_direction(test_target.positionEstimate, target_velocity, launch_speed)
	return is_within_firing_arc(direction)

# Heuristic: Is target within firing arc?
func is_within_firing_arc(direction: Vector2) -> bool:
	var angle_to_forward = rad_to_deg(forward_vector.angle_to(direction.normalized()))
	return angle_to_forward <= max_firing_angle_deg

# Attempt to fire at target
func fire_torpedo():
	if not is_loaded:
		return
	if target == null:
		return

	var target_velocity = target.speedEstimate *target.bearingEstimate
	var direction = compute_lead_direction(target.positionEstimate, target_velocity, launch_speed)
	if not is_within_firing_arc(direction):
		return
	_spawn_torpedo(direction)

# Manual fire in a given direction
func fire_direction(direction: Vector2):
	if not is_loaded:
		return
	if not is_within_firing_arc(direction):
		return

	_spawn_torpedo(direction)

# Internal: spawn torpedo
func _spawn_torpedo(direction: Vector2):
	var torpedo = torpedo_scene.instantiate()
	torpedo.global_position = global_position
	torpedo.rotation = direction.angle()
	get_tree().current_scene.add_child(torpedo)
	torpedo.tubeLaunch(direction,launch_speed)
	is_loaded = false
	#_start_reload()

# Reload logic
func _start_reload():
	await get_tree().create_timer(reload_time).timeout
	is_loaded = true
	print(tube_name, "reloaded")

# Optional: assign target externally
func set_target(new_target: ShipInfo):
	target = new_target
	

func compute_lead_direction(target_pos: Vector2, target_vel: Vector2, torpedo_speed: float) -> Vector2:
	var to_target = target_pos - global_position
	var a = target_vel.length_squared() - torpedo_speed * torpedo_speed
	var b = 2.0 * to_target.dot(target_vel)
	var c = to_target.length_squared()

	var discriminant = b * b - 4.0 * a * c
	if discriminant < 0.0 or abs(a) < 0.001:
		# No valid intercept or target too slow—fallback to direct aim
		return to_target.normalized()

	var t = (-b - sqrt(discriminant)) / (2.0 * a)
	if t < 0.0:
		t = (-b + sqrt(discriminant)) / (2.0 * a)
	if t < 0.0:
		# Intercept time is negative—fallback
		return to_target.normalized()

	var intercept_point = target_pos + target_vel * t
	return (intercept_point - global_position).normalized()
