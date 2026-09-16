# ShipGun.gd
# Controls only elevation and firing. Meant to be a child of a Turret node that controls rotation.
class_name ShipGun
extends Area2D

var gun_name = ""
var maxElevation
@export var muzzleVelocity: float = 750.0
@export var elevationChangeSpeed = (2*PI)/180.0 # radians per second
var loadTime # seconds

@export var shellScene: PackedScene
var shellRes :shellResource

var loaded: bool = false
var timeToLoad: float = 0.0
var elevation: float = 0.0 # local pitch relative to turret
var targetElevation
var parentVelocity: Vector2 = Vector2.ZERO
var rotationComplete:bool = false
var powervalue	
var apHeuristic = 0.5

func _ready() -> void:
	print("gun exists")
	elevation = clamp(elevation, deg_to_rad(-maxElevation), deg_to_rad(maxElevation))

func _process(delta: float) -> void:
	_reload_process(delta)
	queue_redraw()
	if targetElevation != null:
		_elevate_towards(targetElevation, delta)

func _reload_process(delta: float) -> void:
	if !loaded:
		timeToLoad -= delta
		if timeToLoad <= 0.0:
			loaded = true
			timeToLoad = 0.0

func _elevate_towards(target_elev: float, delta: float) -> void:
	# smooth interpolation of elevation
	if abs(elevation - target_elev) <= elevationChangeSpeed * delta:
		elevation = target_elev
	else:
		if elevation > target_elev:
			elevation -= elevationChangeSpeed * delta
		else:
			elevation += elevationChangeSpeed * delta

	# clamp to allowed range
	elevation = clamp(elevation, deg_to_rad(-maxElevation), deg_to_rad(maxElevation))
	# fire when precisely aimed
	if loaded and abs(elevation - target_elev) < 0.0001 and rotationComplete:
		fire()

func fire() -> void:
	if not loaded:
		return
	if shellScene == null:
		push_error("Shell scene not set on ShipGun")
		return
	var shell = shellScene.instantiate()
	shell.top_level = true
	shell.position = global_position
	# use turret/global rotation for horizontal direction; elevation is local pitch
	var horizontal_dir = Vector2.RIGHT.rotated(global_rotation)
	shell.verticalVelocity = muzzleVelocity * sin(elevation)
	shell.horizontalVelocity = muzzleVelocity * cos(elevation) * horizontal_dir + parentVelocity
	get_tree().get_current_scene().add_child(shell)
	shell.drag_coeff = shellRes.drag_coeff
	loaded = false
	timeToLoad = loadTime

func _draw():
	draw_line(position, to_local( global_position+Vector2.RIGHT.rotated(global_rotation)*100), Color.LIME)
