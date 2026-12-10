extends Node

# --- CONFIG ---             # Path to the plane Area2D script
var orbit_node: Node2D
var orbit_center := Vector2.ZERO            # World position to orbit around
var orbit_radius := 300.0                   # Desired orbit radius (px)
var orbit_speed := 100.0                    # Desired speed (px/s)
var orbit_altitude := 50.0                  # Desired altitude (m)      
# --- STATE ---
var orbit_direction := 1                    # 1 = CCW, -1 = CW
@onready var thisPlane = get_parent().get_parent()
var orbit_mode = "node"

func _ready() -> void:
	# Example: set orbit center to some target's position
	orbit_node = thisPlane.base
	pass

func _physics_process(delta: float) -> void:
	if orbit_node != null and orbit_mode == "node":
		orbit_center = orbit_node.global_position
	_circle_orbit(delta)

func set_new_point(position):
	orbit_mode = "point"
	orbit_center = position


func _circle_orbit(delta: float) -> void:
	# Vector from plane to orbit center
	var to_center = orbit_center - thisPlane.position
	var dist = to_center.length()

	# Desired tangent direction for orbit
	var tangent_dir = to_center.rotated(orbit_direction * PI/2).normalized()
	# Adjust tangent to correct radius error
	var radius_error = dist - orbit_radius
	var correction_strength = 0.02  # How aggressively to correct radius
	var correction_dir = to_center.normalized() * (radius_error * correction_strength)
	# Final desired direction is tangent + correction
	var desired_dir = (tangent_dir + correction_dir).normalized()
	var desired_heading = desired_dir.angle()

	# Feed inputs to plane
	thisPlane.target_speed = orbit_speed
	thisPlane.target_altitude = orbit_altitude
	thisPlane.target_direction = desired_heading

func _handle_low_time(delta: float, remaining_time: float) -> void:
	var to_center = (orbit_center - thisPlane.position).normalized()
	thisPlane.target_direction = to_center.angle()
	thisPlane.target_speed = orbit_speed
	thisPlane.target_altitude = orbit_altitude
