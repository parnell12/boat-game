extends Resource
class_name ship_body_res

@export var maxSpeed: int   #m/s
@export var maxPower: int 	#W = KG,m/s
@export var hull_drag_forward: int    # m/s² per unit speed
@export var hull_drag_side:int        # m/s² per unit speed (keel resists sideways slip)
@export var rudder_effectiveness : float #scaling for rudder force
@export var align_strength :float        # proportional constant for hydrodynamic alignment
@export var angular_damping_coeff :float  # resist yaw rotation
@export var template: PackedScene
@export var length: int
@export var mass: float
var main_sprite = null
var side_sprite = null
