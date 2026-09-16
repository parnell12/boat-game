extends Resource
class_name gun_turret_res

@export var template: PackedScene
@export var guns: Array[Gun_resource]
@export var position: Vector2
@export var min_rotation: int
@export var max_rotation: int
@export var rotationChangeSpeed: float
