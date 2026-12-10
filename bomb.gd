extends Area2D

var Vspeed:float
var Hvel: Vector2
var altitude: float
@export var max_launch_altitude: float
@export var weapon_type: String
@export var damage: float
@export var best_approach_altitude: float
var launched = false
@onready var sprite:Sprite2D = $Sprite2D

func _physics_process(delta: float) -> void:
	Vspeed -= 9.8*delta
	altitude -= Vspeed
	position += Hvel*delta
	
func _on_body_entered(body: Node2D) -> void:
	if altitude<30 and altitude>0:
		#trigger explosion animation
		body.hp-=damage
		queue_free()

func launch():
	var parent = get_parent()
	top_level = true
	position = parent.position
	Hvel = parent.velocity
	altitude = parent.altitude
