extends Node2D

@export var speed: float = 144 # pixels per second = 180km/h
var team: int = 1
var detection_manager: Node = null

var _path_follow: PathFollow2D = null
var _finished: bool = false
var detection_strength = 25

@export var detection_capabilities := {
	"visual": 2.0,
	"radar": 0.0,
	"sonar": 0.0,
	"aerial": 0.0
}

var mission = false

signal _mission_complete(Node2D)

func _ready() -> void:
	detection_manager = get_tree().current_scene.get_node("%DetectionManager")
	detection_manager.add_other_detector(self)
	# If the plane is already parented under a PathFollow2D, grab it
	if get_parent() is PathFollow2D:
		_path_follow = get_parent()
	else:
		push_warning("ScoutPlane must be instanced under a PathFollow2D to move along a path.")

func _process(delta: float) -> void:
	if _finished or _path_follow == null:
		return
	# Advance along the path
	_path_follow.progress += speed * delta
	
	# Check if path is complete
	if _path_follow.progress_ratio >= 1.0:
		_finished = true
		on_mission_complete()

func on_mission_complete() -> void:
	# Report back to detection manager
	detection_manager.remove_other_detector(self)
	# Optionally remove the plane from the scene
	emit_signal("_mission_complete",self)
	queue_free()

func _reset_for_new_mission() -> void:
	_finished = false
	#ensure PathFollow2D reference is updated if parented under one
	if get_parent() is PathFollow2D:
		_path_follow = get_parent()
	else:
		_path_follow = null
		
