extends Ship
class_name Submarine

# Submarine-specific parameters
@export var periscope_depth: float = -20.0
@export var max_depth: float = -200.0
@export var dive_rate: float = 10.0 # meters per second
@export var submerged_drag_multiplier: float = 1.5
@export var submerged_rudder_penalty: float = 0.6
@export var is_submerged: bool = false

# Depth state
var current_depth: float = 0.0

func _ready() -> void:
	super._ready()


func _process(delta: float) -> void:
	super._process(delta)
	#TODO dive logic
	is_submerged = current_depth < -5

func _physics_process(delta: float) -> void:
	# Override hydrodynamics if submerged
	if is_submerged:
		var original_drag_forward = hull_drag_forward
		var original_drag_side = hull_drag_side
		var original_rudder = rudder_effectiveness

		hull_drag_forward *= submerged_drag_multiplier
		hull_drag_side *= submerged_drag_multiplier
		rudder_effectiveness *= submerged_rudder_penalty

		super._physics_process(delta)

		hull_drag_forward = original_drag_forward
		hull_drag_side = original_drag_side
		rudder_effectiveness = original_rudder
	else:
		super._physics_process(delta)


func set_selected(value: bool) -> void:
	selected = value
	if value:
		print("Submarine selected at depth:", current_depth)
