# Turret.gd
# Controls turret rotation and feeds shared parameters (target, parentVelocity) to child ShipGun nodes.
class_name GunTurret
extends Node2D

@export var rotationChangeSpeed = (5*PI)/180.0 # radians per second
@export var max_rotation_deg: int
@export var min_rotation_deg: int
var parentVelocity: Vector2 = Vector2.ZERO
var muzzleVelocity
var rotationComplete:bool
var solution
var guns = []

func _ready() -> void:
	# ensure child guns know initial parentVelocity
	_sync_children()


func _process(delta: float) -> void:
	if !solution:
		return
	_rotate_towards(solution.rotation-get_parent().rotation, delta)
	_sync_children()
	queue_redraw()

func _draw():
	pass
	#draw_line(position, Vector2.RIGHT.rotated(rotation)*100, Color.LIME)

func _rotate_towards(target_rot: float, delta: float) -> void:
	# shortest-angle interpolation
	var diff = wrapf(target_rot - rotation, -PI, PI)
	var max_step = rotationChangeSpeed * delta
	if abs(diff) <= max_step:
		rotation = target_rot
		rotationComplete = true
	else:
		rotation += sign(diff) * max_step
		rotationComplete = false

func _sync_children() -> void:
	# Push common info to ShipGun children so they can compute elevation independently.
	if solution:
		for gun in guns:
			gun.targetElevation = solution.elevation
			gun.rotationComplete = rotationComplete

func can_fire_at(test_target) -> bool:
	var target_pos = test_target.positionEstimate
	var target_bearing =test_target.bearingEstimate
	var target_speed = test_target.speedEstimate

	# Prepare turret rotation limits in radians (normalized)
	var min_r = wrapf(deg_to_rad(min_rotation_deg), -PI, PI)
	var max_r = wrapf(deg_to_rad(max_rotation_deg), -PI, PI)

	var initial_range = max(0.0, (global_position - target_pos).length() - 15.0)

	# For each child gun, try to find a valid elevation that hits the predicted intercept
	for child in get_children():
		if not (child is ShipGun):
			continue

		# choose projectile velocity for this gun (gun overrides turret if set)
		var projectile_v = child.muzzleVelocity if child.muzzleVelocity > 0 else muzzleVelocity
		var parent_v = parentVelocity if parentVelocity != null else Vector2.ZERO

		# compute enemy away speed component along the vector from gun to target
		var to_target = (global_position - target_pos)
		var to_target_n = to_target.normalized() if to_target.length() > 0 else Vector2.RIGHT
		var enemy_away_speed = target_bearing.dot(to_target_n) * target_speed

		# compute projectile net speed along that line to account for platform movement
		var projectile_net_v = projectile_v - parent_v.dot(to_target_n)

		# Ask the gun to approximate the required elevation (uses same method as firing logic).
		# If child implements _approximate_elevation, call it. Otherwise compute locally.
		var required_elev: float 
		if child.has_method("_approximate_elevation"):
			required_elev = child._approximate_elevation(initial_range, projectile_net_v, enemy_away_speed)
		else:
			# Local fallback Newton-Raphson copy (kept short); returns radians
			required_elev = _local_approximate_elevation(initial_range, projectile_net_v, enemy_away_speed)
		if required_elev == null:
			continue

		# Check elevation limits of this gun (child.maxElevation is in degrees in earlier script)
		var max_elev_rad = deg_to_rad(child.maxElevation)
		if required_elev < 0.0 or required_elev > max_elev_rad:
			continue

		# Estimate flight time using simple ballistic formula used elsewhere
		var g = 9.8
		var flight_time = (2.0 * projectile_v * sin(required_elev)) / g
		if flight_time <= 0.0:
			continue

		# Predict where the target will be at impact
		var target_end_pos = target_pos + target_bearing * target_speed * flight_time

		# Required turret rotation to face predicted impact point
		var required_rot = global_position.angle_to_point(target_end_pos)
		required_rot = wrapf(required_rot, -PI, PI)

		# Check whether this required rotation is within turret's allowed arc
		if _angle_within_limits(required_rot, min_r, max_r):
			# Found a child gun that can achieve required elevation and turret can point there
			return true
	# No child gun can hit within turret rotation limits
	return false


# Helper: check whether an angle (normalized) lies inside the [min_r, max_r] arc,
# accounting for ranges that cross the -PI/PI boundary.
func _angle_within_limits(angle: float, min_r: float, max_r: float) -> bool:
	angle = wrapf(angle, -PI, PI)
	min_r = wrapf(min_r, -PI, PI)
	max_r = wrapf(max_r, -PI, PI)
	if min_r <= max_r:
		return angle >= min_r and angle <= max_r
	# wrapped range case: valid if angle >= min_r OR angle <= max_r
	return angle >= min_r or angle <= max_r


# Local fallback approximate elevation (Newton-Raphson). Returns radians or null.
func _local_approximate_elevation(initialRange: float, projectileVelocity: float, enemyAwaySpeed: float, maxIterations := 20, tolerance := 0.0001) -> float:
	if projectileVelocity <= 0.0:
		return -100
	var g = 9.8
	var theta = deg_to_rad(5.0)
	for i in range(maxIterations):
		var sin_theta = sin(theta)
		var cos_theta = cos(theta)
		var time = (2.0 * projectileVelocity * sin_theta) / g
		if time <= 0.0:
			return -100
		var projectileDist = projectileVelocity * cos_theta * time
		var targetDist = initialRange + enemyAwaySpeed * time
		var f = projectileDist - targetDist

		var d_time = (2.0 * projectileVelocity * cos_theta) / g
		var d_projectileDist = -projectileVelocity * sin_theta * time + projectileVelocity * cos_theta * d_time
		var d_targetDist = enemyAwaySpeed * d_time
		var df = d_projectileDist - d_targetDist
		if abs(df) < 1e-6:
			break
		var delta = f / df
		theta -= delta
		theta = clamp(theta, deg_to_rad(0.01), deg_to_rad(89.0))
		if abs(delta) < tolerance:
			break
	return theta
