extends Sprite2D

var target: Vector2:
	set(value):
		target = value
		has_target()
var time
@export var damage: float
@export var speed: float
var heading
var lock
var target_object
var in_pool = true

signal exploded(shell: Node2D)

func _physics_process(delta) -> void:
	if not lock:
		position += heading *speed*delta
		time -= delta
	else:
		if !target:
			queue_free()
		position += (target_object.global_position-global_position).normalized() *speed*delta
		time -= delta
		if (global_position-target_object.global_position).length() <10:
			hit_target()
			exploded.emit()
	if time <0:
		exploded.emit()

func hit_target():
	target_object.hp-=damage
	#trigger explosion

func has_target():
	if not lock:
		time = (target-position).length()/speed + randfn(0.0,1.0)/6
		heading = (target-position).normalized()
		look_at(target)
	else:
		time = (target-position).length()/speed
		look_at(target)
