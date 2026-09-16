extends ship_body_res
class_name submarine_body_res

@export var submerged_power: float
@export var submerged_speed: float   #m/s
@export var submerged_hull_drag_forward: int
@export var submerged_hull_drag_side: int        # m/s² per unit speed (keel resists sideways slip)
